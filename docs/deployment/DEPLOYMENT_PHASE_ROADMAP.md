# LearnMate AI — Phased Production Deployment Roadmap

> **Gate Rule:** Phase 0 is **AUDIT ONLY**. Do not begin Phase 1 code modifications until explicitly approved by the project owner.  
> **Strategy (Ponytail + Gravitas):** Preserve every working local feature and UI screen; swap only infrastructure boundaries (`VectorStore`, Auth dependency, Storage upload transport, Cloud sync layer) incrementally with regression verification after every phase.

---

## Summary Implementation Order

| Phase | Goal | Key Deliverables & Gate |
|---|---|---|
| **Phase 1** | **Supabase Provisioning & Schema** | Create Supabase project (Free Tier), enable `pgvector`, deploy 11 SQL tables + RLS policies + `match_document_chunks` & `replace_document_chunks` RPCs + private `user-pdfs` bucket; test RLS via SQL/REST before touching app code. |
| **Phase 2** | **Backend Auth, Storage Ingestion & CORS/Rate Limits** | Add JWKS JWT verification (`Depends(get_current_user)`) covering **all** AI & RAG endpoints; close `_resolve_user_id` unauthenticated `"local_default"` hole; enforce `ALLOWED_ORIGINS`; add `storage_path` Supabase Storage PDF fetch (`>4.5 MB` Vercel bypass); add per-user rate caps. |
| **Phase 3** | **`PgVectorStore` Adapter & Vercel Packaging** | Implement `PgVectorStore(VectorStore)` via `httpx` PostgREST; split lean Vercel `requirements.txt` (removing `chromadb` so bundle drops from 554.97 MB to ~150 MB); add `backend/vercel.json` (Python 3.12, Fluid `maxDuration: 300`); verify calibration parity & deploy Vercel Preview. |
| **Phase 4** | **Flutter Auth, Storage Upload & Cloud Sync Migration** | Add `supabase_flutter` PKCE auth flow, production `ApiConstants` HTTPS URL, direct `user-pdfs` bucket upload + `storage_path` API calls, cloud metadata/study sync over existing `SharedPreferences` cache, Android `applicationId` & release signing hardening. |
| **Phase 5** | **End-to-End Verification & Launch** | Run full backend (`Python 3.12`), Flutter (`analyze` + `test`), Android emulator/device E2E against Vercel Preview -> Promote to Production -> Final tag & rollback drill. |

---

## Complete Flutter Migration File Inventory (Phase 4 Preview)

> **UI Guarantee:** Zero visual redesign. Existing Warm Scholar Light screens keep exact layout, typography, cards, and navigation.

### Existing Flutter Files Requiring Targeted Changes
| File | Required Change | Preserved Behavior |
|---|---|---|
| `mobile/pubspec.yaml` | Add `supabase_flutter` (only new package needed). | All existing PDF, HTTP, URL launcher dependencies untouched. |
| `mobile/android/app/build.gradle.kts` | Set unique `applicationId` (replace `"com.example.mobile"`), configure release keystore signing env/properties. | `minSdk`/`compileSdk`/JVM 17 kept. |
| `mobile/android/app/src/main/AndroidManifest.xml` | Add PKCE auth `<intent-filter>` (`scheme://<package>`, `host=login-callback`); set `usesCleartextTraffic="false"` in main/release manifest (move HTTP flag to `src/debug/`). | Launcher & YouTube `https` `<queries>` preserved. |
| `mobile/lib/core/constants/api_constants.dart` | Support `--dart-define=API_BASE_URL=...` pointing to production `https://<vercel-app>.vercel.app` (keeping `10.0.2.2:8000` only as debug default), plus auth header helper & `401`/`429`/`503` friendly messages. | `connectionException()` preserved. |
| `mobile/lib/main.dart` | Call `Supabase.initialize(authFlowType: AuthFlowType.pkce)` cleanly with timeout fallback; route unauthenticated users to lightweight sign-in screen before `MainNavigation` (after `SplashScreen`). | Non-blocking startup & `SplashScreen` animation preserved. |
| `mobile/lib/services/ai_chat_service.dart` | Send `Authorization: Bearer <access_token>` (removing `X-User-Id` outside explicit dev testing); pass `storage_path` on `/rag/documents/index` when uploaded to Supabase Storage. | Auto-index on `404`/`422`, offline delete queue, `RagSourceReference` parsing preserved. |
| `mobile/lib/services/ai_summary_service.dart` | Send Bearer JWT + `storage_path` (with small-file multipart fallback if local dev). | `/summarize-pdf` and `/study-companion` contracts & topic parsing preserved. |
| `mobile/lib/services/ai_quiz_service.dart` | Send Bearer JWT + `storage_path` (fallback multipart). | Dynamic `1–50` validation, partial-count warning, dedup preserved. |
| `mobile/lib/services/ai_flashcards_service.dart` | Send Bearer JWT + `storage_path` (fallback multipart). | Dynamic `1–50` validation, dedup preserved. |
| `mobile/lib/services/document_storage_service.dart` | Keep local file copy for `pdfx`/`syncfusion_flutter_pdf`; upload to `user-pdfs` Storage bucket, upsert/fetch `public.documents` & `public.bookmarks`, delete Storage + Postgres + RAG cleanly on `deleteDocument()`. | Microsecond ID backward compatibility (`id` as `TEXT` / UUID for new docs) & offline cache preserved. |
| `mobile/lib/services/study_notes_storage_service.dart` | Mirror writes/reads with `public.study_notes`. | Legacy note JSON compatibility & local fallback preserved. |
| `mobile/lib/services/chat_storage_service.dart` | Mirror writes/reads with `public.chat_messages`. | Per-document isolation preserved. |
| `mobile/lib/services/quiz_storage_service.dart` | Mirror writes/reads with `public.quizzes` & `public.quiz_attempts`. | Score & attempt history preserved. |
| `mobile/lib/services/flashcards_storage_service.dart` | Mirror writes/reads with `public.flashcards` (including `is_mastered`). | Mastery toggle UX preserved. |
| `mobile/lib/services/study_history_service.dart` | Mirror writes/reads with `public.study_activities`. | Day streak & activity feed preserved. |
| `mobile/lib/services/study_planner_storage_service.dart` | Mirror writes/reads with `public.study_tasks`. | Task sorting & completion preserved. |
| `mobile/lib/services/profile_storage_service.dart` | Sync `displayName`, `email`, `dailyGoalMinutes` with `public.profiles`; keep `backendUrl` override strictly debug-only. | Instant startup load preserved. |
| `mobile/lib/screens/profile/profile_screen.dart` | Add Sign Out / Account status row; hide/gate raw `Backend Server URL` editor behind `kDebugMode` in release APKs. | Warm Scholar Light card styling preserved. |
| `mobile/lib/screens/library/library_screen.dart` | Trigger Supabase sync pull/push cleanly on upload/delete/refresh (`> 4 MB` upload progress state). | Multi-PDF picker & Library layout preserved. |

### New Flutter Files Needed in Phase 4
- `mobile/lib/services/auth_service.dart` — thin wrapper around `Supabase.instance.client.auth` (Email/Password, Google OAuth PKCE, session JWT getter, sign-out cleanup).
- `mobile/lib/screens/auth/auth_screen.dart` — minimal email/password + Google sign-in screen styled with `AppTheme`.

### Flutter Files Explicitly Kept Unchanged
- `mobile/lib/core/app_theme.dart`, `mobile/lib/widgets/lm_components.dart`, `mobile/lib/widgets/main_navigation.dart`, `mobile/lib/widgets/action_card.dart`, `mobile/lib/widgets/activity_card.dart`, `mobile/lib/screens/home/home_screen.dart`, `mobile/lib/screens/pdf_preview/pdf_preview_screen.dart`, `mobile/lib/screens/chat_pdf/chat_pdf_screen.dart`, `mobile/lib/screens/quiz_pdf/quiz_pdf_screen.dart`, `mobile/lib/screens/flashcards_pdf/flashcards_pdf_screen.dart`, `mobile/lib/screens/ai_study_companion/ai_study_companion_screen.dart`, `mobile/lib/screens/history/history_screen.dart`, `mobile/lib/screens/analytics/learning_analytics_screen.dart`, `mobile/lib/screens/planner/study_planner_screen.dart`, `mobile/lib/screens/splash/splash_screen.dart`.

---

## Unresolved Technical Questions (To Confirm Before Phase 1)

1. **Android Application ID & OAuth:** What permanent reverse-domain `applicationId` (e.g., `com.codebyruman.learnmateai`) should replace `com.example.mobile`, and do you want **Google OAuth** at initial launch or **Email + Password** first (simpler, zero GCP OAuth consent screen needed for personal testing)?
2. **Gemini Privacy & Quota Mode:** For personal ₹0/month use, keeping AI Studio Free Tier unbilled avoids surprise charges, but Google notes free-tier prompts may be used for model improvement; confirm whether personal study PDFs are acceptable under AI Studio Free Terms before sharing with external beta testers.
3. **7-Day Supabase Inactivity Pause:** During personal study breaks longer than 7 days, Supabase Free auto-pauses the DB until restored in the Supabase Dashboard; confirm if manual restore is acceptable for ₹0/month vs eventual paid upgrade (`$25/mo` Pro) when going public.
4. **`MAX_COMPANION_CHUNKS` Free-Tier Tuning:** Reducing `MAX_COMPANION_CHUNKS` from `8` to `4` (or batching larger digests) cuts `/study-companion` from up to 15 Gemini calls to ~6–8, avoiding Gemini Free `5–15 RPM` rate-limit errors on textbook PDFs; confirm approval for that tuning in Phase 2.
