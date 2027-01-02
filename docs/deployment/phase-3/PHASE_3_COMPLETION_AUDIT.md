# LearnMate AI — Phase 3 Completion Audit & Remaining Roadmap

> **Audit Mode:** Read-Only Repository, Schema & Deployment Inspection (No application code, SQL migrations, Supabase config, or secrets modified)
>
> **Branch Audited:** `feature/flutter-supabase-foundation` (HEAD `0755a7f`)
>
> **Backend Target:** `https://learnmate-ai-backend-three.vercel.app`
>
> **Supabase Project:** `learnmate-ai-app` (South Asia / Mumbai, Free Tier)

---

## 1. Executive Summary

Steps **3.1 through 3.4** of the Flutter + Supabase cloud integration are **complete**, automated-tested, and live-verified on the Android emulator for core single-user authentication, private `user-pdfs` Storage uploads, storage-path AI/RAG execution, and document deletion.

However, the Flutter client is **not yet ready for multi-device use or public APK release** on `main` because:

1. **Cloud study data sync is not implemented yet for 9 of the 11 Supabase PostgreSQL tables** (`profiles`, `bookmarks`, `study_notes`, `chat_messages`, `quizzes`, `quiz_attempts`, `flashcards`, `study_activities`, `study_tasks`) — plus `public.documents` is pushed on upload/delete but never pulled (`SELECT` + Storage download) into `LibraryScreen`. That directly matches live verification showing those cloud tables empty while local Study History/Notes work offline/per-device.
2. **Release & configuration security hardening from the original roadmap remains open:**
   - `ProfileScreen` / `ProfileStorageService` exposes and honors an unvalidated `"Backend Server URL"` override even in release mode, bypassing compile-time `--dart-define=BACKEND_BASE_URL` HTTPS enforcement.
   - `mobile/android/app/src/main/AndroidManifest.xml` keeps `android:usesCleartextTraffic="true"` globally instead of restricting HTTP cleartext to debug manifests.
   - `mobile/android/app/build.gradle.kts` retains placeholder `applicationId = "com.example.mobile"` and signs `release` builds with debug keys.
3. **Offline cleanup queues flush lazily rather than on session/app startup**, and **multi-user / token-expiry / 429 live emulator tests** still rely on unit mocks rather than live emulator verification.

---

## 2. Original Roadmap vs. Actual Phase Execution

The initial architecture audit ([DEPLOYMENT_PHASE_ROADMAP.md](../DEPLOYMENT_PHASE_ROADMAP.md) & [DEPLOYMENT_ARCHITECTURE.md](../DEPLOYMENT_ARCHITECTURE.md)) grouped all mobile work under **"Phase 4: Flutter Auth, Storage Upload & Cloud Sync Migration"**, which was subsequently executed on `feature/flutter-supabase-foundation` as **Phase 3 (Steps 3.1–3.4+)**:

| Planned Mobile Deliverable (Original Roadmap) | Actual Branch Step & Commit | Current Status |
|---|---|---|
| Add `supabase_flutter`, `--dart-define` URL/key config, non-blocking init (`main.dart`) | Step **3.1** (`e3b813c`) | **DONE** |
| Auth service, Signup/Login UI, session restoration, logout, account isolation | Step **3.2** (`e6d25c5`) | **DONE** (Email/Password only; Google OAuth PKCE deferred) |
| Protected AI & RAG requests (`Authorization: Bearer <jwt>`, refresh + `401`/`429` handling, zero cloud `X-User-Id`) | Step **3.3** (`d96e506`) | **DONE** |
| Direct private `user-pdfs` upload, `public.documents` upsert, `storage_path` AI calls, PDF + Storage + RAG deletion | Step **3.4** (`33596b4`) | **DONE** |
| Chat loading `RenderFlex` overflow & final flashcard completion fixes discovered in live testing | Bugfixes (`e6e3f73`, `0755a7f`) | **DONE** |
| Cloud CRUD sync for `profiles`, `documents` pull/download, `bookmarks`, `study_notes`, `chat_messages`, `quizzes`, `quiz_attempts`, `flashcards`, `study_activities`, `study_tasks` | Planned **Step 3.5** | **NOT IMPLEMENTED** |
| Release security hardening (`Backend Server URL` `kDebugMode` gate, `AndroidManifest` cleartext restriction, `applicationId`, release signing, startup queue flush) | Planned **Step 3.6** | **NOT IMPLEMENTED** |
| Multi-user switching, live `401`/`429`, offline/reinstall sync & release APK live E2E before merging to `main` | Planned **Step 3.7** | **NOT IMPLEMENTED** |

---

## 3. Verification Status Legend & Detailed Audit Matrix

Every finding below separates:
- **Implemented & Automated-Tested:** Verified in codebase + passing `flutter test` (`80` Flutter tests) / `unittest` (`81` backend tests) using deterministic mocks (`MockClient`, `_FakeAuthGateway`, `_InMemoryStorageGateway`, `httpx.MockTransport`). **Mocked tests do not prove live Supabase/Vercel integration.**
- **Live-Tested by User:** Reported passing by the user against `learnmate-ai-app` and `https://learnmate-ai-backend-three.vercel.app` on the Android emulator.
- **Not Yet Implemented / Not Yet Live-Verified:** Missing code or untested live edge cases.

### A. Completed Phase 3 Features (Steps 3.1–3.4 + Fixes)

| Capability | Evidence (Files, Classes & Symbols) | Automated Tests | Live-Tested |
|---|---|---|---|
| Env config & key validation (`sb_publishable_`, HTTPS, secret rejection) | `mobile/lib/core/config/app_config.dart` (`AppConfig`), `mobile/lib/core/constants/api_constants.dart` (`ApiConstants.configureFromAppConfig`) | `supabase_foundation_test.dart` | Yes |
| Single-run safe Supabase init & offline fallback | `mobile/lib/services/supabase_service.dart` (`SupabaseService.initialize`), `mobile/lib/main.dart` | `supabase_foundation_test.dart` | Yes |
| Email/password auth, session restore, password reset, expiry logout | `mobile/lib/services/auth_service.dart` (`AuthService`, `SupabaseAuthGateway`), `mobile/lib/screens/auth/auth_screen.dart` (`AuthScreen`), `mobile/lib/widgets/auth_session_gate.dart` (`AuthSessionGate`), `mobile/lib/screens/profile/profile_screen.dart` (`_confirmAndSignOut`) | `auth_step32_test.dart` | Login & session tested live; password reset & expiry untested live |
| Per-user local `SharedPreferences` & PDF directory isolation | `mobile/lib/services/local_storage_scope.dart` (`LocalStorageScope`), consumed by all 7 storage services & pending queues | `auth_step32_test.dart`, `storage_upload_step34_test.dart` | Multi-account switching on emulator not yet live-verified |
| JWT-authenticated API client, `401` single refresh retry, `429 Retry-After` | `mobile/lib/services/authenticated_api_client.dart` (`AuthenticatedApiClient`, `buildHeaders`, `postForm`, `sendMultipart`, `extractErrorMessage`) | `api_auth_step33_test.dart` | Bearer auth live; `401` retry & `429` untested live |
| All 9 FastAPI AI & RAG endpoints protected & `storage_path` enabled | `ai_summary_service.dart`, `ai_chat_service.dart`, `ai_quiz_service.dart`, `ai_flashcards_service.dart`; backend `backend/main.py`, `backend/auth.py`, `backend/storage_service.py` | `api_auth_step33_test.dart`, `storage_upload_step34_test.dart`, `test_auth_cors.py`, `test_storage_integration.py` (81 backend tests) | Live verified: Study Companion, RAG Chat, Quiz, Flashcards |
| Direct `user-pdfs` upload (`<user_id>/<document_id>.pdf`), validation, metadata upsert + rollback, path reuse | `mobile/lib/services/pdf_storage_service.dart` (`PdfStorageService`, `SupabaseSdkStorageGateway`), `mobile/lib/services/document_storage_service.dart` (`SavedDocument`, `savePdf`, `ensureCloudStoragePath`, `sendPdfAiRequest`) | `storage_upload_step34_test.dart` | Live verified: upload, `public.documents` insert, AI reuse |
| Document deletion cleanup (local + `user-pdfs` + `public.documents` + `/rag/documents/{id}`) | `DocumentStorageService.deleteDocument`, `PdfStorageService.deleteDocumentRemoteWithQueue`, `AiChatService.deleteIndexedDocument`, backend `delete_document_chunks` | `storage_upload_step34_test.dart`, `chat_pdf_test.dart` | Live verified: Library delete cleared `user-pdfs`, `public.documents`, `document_chunks`, and local Study History |
| Chat thinking bubble responsive wrapping | `mobile/lib/screens/chat_pdf/chat_pdf_screen.dart` (`_buildThinkingBubble` wrapped in `Flexible`) | `chat_pdf_test.dart` (`320x568`, `360x780 @1.5x`, `412x915`) | Ready for emulator re-check |
| Flashcards final-card `Finish`, completion summary & history logging | `mobile/lib/screens/flashcards_pdf/flashcards_pdf_screen.dart` (`_isLastCard`, `_completeSession`, `_buildResultsView`) | `flashcards_pdf_test.dart` (`1` & `10` cards, partial mastery, double-tap guard) | Live verified |

---

## 4. Supabase 11-Table Synchronization Audit

From `docs/deployment/001_initial_learnmate_schema.sql`:

| Table | Flutter Push (Write) | Flutter Pull (Read / Hydrate) | Delete Sync | Current Owner Store in Flutter |
|---|---|---|---|---|
| `public.documents` | **Yes** (`PdfStorageService.upsertDocumentMetadata` + backend `replace_document_chunks`) | **MISSING** | **Yes** (`PdfStorageService.deleteDocumentMetadata`) | `DocumentStorageService` (lists local `SharedPreferences` + requires local `File.existsSync()`) |
| `public.document_chunks` | Via FastAPI (`PgVectorStore`) | Via FastAPI `/rag/ask` | **Yes** (`DELETE /rag/documents/{id}` + `ON DELETE CASCADE`) | Backend `PgVectorStore` |
| `public.profiles` | **MISSING** (trigger creates initial row on signup only) | **MISSING** | `ON DELETE CASCADE` from `auth.users` | `ProfileStorageService` (local `SharedPreferences` only) |
| `public.bookmarks` | **MISSING** | **MISSING** | Local only (`SharedPreferences` + DB cascade if synced) | `DocumentStorageService.getBookmarks` / `toggleBookmark` |
| `public.study_notes` | **MISSING** | **MISSING** | Local only | `StudyNotesStorageService` |
| `public.chat_messages` | **MISSING** | **MISSING** | Local only | `ChatStorageService` |
| `public.quizzes` | **MISSING** | **MISSING** | Local only | `QuizStorageService` (`getSavedQuiz` / `saveQuiz`) |
| `public.quiz_attempts` | **MISSING** | **MISSING** | Local only | `QuizStorageService` (`getAttempts` / `addAttempt`) |
| `public.flashcards` | **MISSING** | **MISSING** | Local only | `FlashcardsStorageService` |
| `public.study_activities` | **MISSING** | **MISSING** | Local only | `StudyHistoryService` |
| `public.study_tasks` | **MISSING** | **MISSING** | Local only | `StudyPlannerStorageService` |

**Impact:** All study notes, PDF chat transcripts, quizzes, quiz scores, flashcards mastery, bookmarks, study history, planner tasks, and profile edits live **only on the current Android device** inside `SharedPreferences` (`u_<uid>_...`). Uninstalling the app, clearing storage, or signing in on a second device loses access to all uploaded cloud PDFs (`public.documents`) and all generated study records even though `user-pdfs` and `public.documents` / `public.document_chunks` already exist in Supabase.

---

## 5. Critical Security, Reliability & Integration Findings

### Security Findings

| Severity | Finding & Location | Risk | Recommended Remediation |
|---|---|---|---|
| **HIGH** | **`Backend Server URL` dialog un-gated and bypasses HTTPS checks** — `mobile/lib/screens/profile/profile_screen.dart:288-293, 635-751` and `mobile/lib/services/profile_storage_service.dart:80-114` | In release/cloud builds, opening Profile -> `Backend Server URL` lets any user overwrite `ApiConstants.baseUrl` with an `http://` URL (`saveProfile` assigns `ApiConstants.baseUrl = updated.backendUrl` unconditionally, and `Reset` sets `http://10.0.2.2:8000`). Next API call either fails HTTPS policy or redirects Bearer traffic. | Hide/disable the `Backend Server URL` tile when `!kDebugMode` or when a valid compile-time `BACKEND_BASE_URL` override is active, and ignore saved HTTP URLs in `ProfileStorageService` when `kReleaseMode` or cloud mode is active. |
| **HIGH** | **`android:usesCleartextTraffic="true"` enabled in main/release manifest** — `mobile/android/app/src/main/AndroidManifest.xml:7` | Release APKs allow cleartext HTTP connections at the Android OS network-security layer instead of enforcing TLS-only transport. | Set `android:usesCleartextTraffic="false"` in `main/AndroidManifest.xml` and keep `android:usesCleartextTraffic="true"` solely in `mobile/android/app/src/debug/AndroidManifest.xml` (merging via manifest merger). |
| **HIGH** | **Placeholder Android `applicationId` & debug release signing** — `mobile/android/app/build.gradle.kts:8, 19, 29-33` | Uses default `com.example.mobile` package ID (`MainActivity.kt` under `com/example/mobile`) and signs `release` builds with debug keys (`signingConfigs.getByName("debug")`). Blocks Play Store / production APK distribution and deep-link domain binding. | Replace `com.example.mobile` with permanent reverse-domain ID (e.g., `com.codebyruman.learnmateai`) and configure release keystore properties (`key.properties`, gitignored) before building distributable release APKs. |
| **LOW** | **Google OAuth / PKCE deep link `<intent-filter>` not yet added** — `AndroidManifest.xml`, `AuthService`, `AuthScreen` | Intentional deferral (Email/Password auth active); documented here so roadmap expectation is clear if social login is desired later. | Add Google OAuth + PKCE deep-link scheme only when explicitly prioritized after release package ID is finalized. |

### Reliability & Sync Findings

| Severity | Finding & Location | Impact | Recommended Remediation |
|---|---|---|---|
| **MEDIUM** | **Offline deletion retry queues flush only on Chat/Index calls** — `AiChatService` (`pending_rag_deletes`) & `PdfStorageService` (`pending_storage_deletes`) | If a user deletes a PDF offline and restarts the app or stays on `HomeScreen` / `LibraryScreen`, queued remote Storage/RAG deletions stay pending until the user later opens Chat on *another* PDF. | Trigger `AiChatService.flushPendingDeletions()` + `PdfStorageService.instance.flushPendingStorageDeletions()` automatically when `AuthService` emits `AuthGateStatus.authenticated` (and on `LibraryScreen.loadDocuments()`). |
| **MEDIUM** | **Missing cloud PDF pull & on-demand download** — `DocumentStorageService.getSavedDocuments()` (`document_storage_service.dart:335`) | `getSavedDocuments()` filters out records where `File(document.path).existsSync()` is false and never queries `public.documents`. Documents uploaded from another install never appear in Library, and missing local cache files vanish silently. | Sync `public.documents` on Library load / sign-in; represent cloud-backed docs cleanly even before local file download, and download from `user-pdfs` (`storage.from('user-pdfs').download(storagePath)`) when opening Reader/Notes/etc. if local cached file is absent. |
| **MEDIUM** | **User switching / login startup order for `ProfileStorageService`** — `mobile/lib/main.dart:20-21` | `main()` invokes `_hydrateProfileSafely()` before sign-in if the user starts unauthenticated, and `ProfileStorageService` never syncs `public.profiles` (`display_name`, `daily_goal_minutes`). Newly registered users see `"LearnMate Student"` / default email fallback instead of their DB `public.profiles` row until manually edited locally. | Pull/upsert `public.profiles` on `AuthGateStatus.authenticated` and re-hydrate `ProfileStorageService` upon user change. |
| **MEDIUM** | **Coarse upload failure behavior on `savePdf` & upload progress UX** — `document_storage_service.dart:127-143`, `pdf_storage_service.dart:262` | During `LibraryScreen.uploadDocument()`, large uploads (up to 20 MB) show only a spinner (`isUploading = true`) with no cancellation button or stage message (`onStage` is implemented on `PdfStorageService.uploadDocument` but not wired to `LibraryScreen` UI). | Pass `onStage` / `StorageRetryController` to `LibraryScreen` upload indicator so students see stage status and can cancel stuck retries cleanly. |
| **LOW** | **Offline unscoped data isolation on first cloud sign-in** — `LocalStorageScope` | Pre-existing local PDFs saved while offline/unauthenticated use unscoped keys and do not auto-merge into a newly signed-in Supabase account. | Intentional isolation from Step 3.2 (prevents cross-user leakage). Add an explicit user-prompted "Import offline library" only if needed later. |
| **LOW** | **Timestamp-based document IDs (`microsecondsSinceEpoch`)** — `document_storage_service.dart:118` | Compliant with `^[A-Za-z0-9_-]{1,128}$` and fine on single device, though multi-device simultaneous imports share a tiny collision window compared to UUIDv4. | Optional future switch to UUIDv4 (`id` remains `TEXT` in `public.documents`). |

---

## 6. Recommended Remaining Steps

### Recommended Next Step — **Step 3.5: Cloud Study Data Sync, Document Pull & Security Hardening**
*(Alternatively split into 3.5 = Cloud Study Data Sync + Queue Flush, and 3.6 = Android Release & URL Security Hardening if you prefer smaller PRs. Grouping Study Data Sync vs Security Hardening is outlined cleanly below.)*

Because user-pdfs upload + backend RAG + pgvector are already working live, the highest-value functional gap is completing cloud synchronization for the remaining Supabase tables + hardening configuration security before public/multi-device testing:

#### Option A (Recommended Order):
1. **Step 3.5 — Cloud Profile, Document Pull & Study Data Sync + Startup Queue Flush**
   - Create a lightweight `CloudSyncService` (reusing `SupabaseService.clientOrNull`, user-scoped via `AuthService`, no service-role keys, zero SQL schema changes — reuses all existing tables and RLS in `001_initial_learnmate_schema.sql`).
   - Implement **pull + local cache merge** (local-first read for snappy UI, background/explicit cloud sync) for:
     - `public.profiles` (`display_name`, `email`, `daily_goal_minutes`) -> `ProfileStorageService`
     - `public.documents` (`id`, `title`, `storage_path`, `file_size_bytes`, `updated_at`) + on-demand download from `user-pdfs` to `LocalStorageScope.scopedDocumentsFolder()` -> `DocumentStorageService`
     - `public.bookmarks` -> `DocumentStorageService` (`toggleBookmark` / `getBookmarks`)
     - `public.study_notes` -> `StudyNotesStorageService`
     - `public.chat_messages` -> `ChatStorageService`
     - `public.quizzes` & `public.quiz_attempts` -> `QuizStorageService`
     - `public.flashcards` -> `FlashcardsStorageService`
     - `public.study_activities` -> `StudyHistoryService`
     - `public.study_tasks` -> `StudyPlannerStorageService`
   - Ensure document deletion (`deleteDocument`) cleans up associated cloud records cleanly (backed by `ON DELETE CASCADE` on `public.documents` + Storage removal) and offline write/delete queues handle airplane-mode recovery cleanly.
   - Trigger `AiChatService.flushPendingDeletions()` + `PdfStorageService.flushPendingStorageDeletions()` on `AuthGateStatus.authenticated` & `LibraryScreen` load.
   - Wire `onStage` progress feedback into `LibraryScreen` PDF upload UX.

2. **Step 3.6 — Android Release & Backend URL Security Hardening**
   - Gate `Backend Server URL` editor behind `kDebugMode && !AppConfig.fromEnvironment().hasValidBackendOverride` in `ProfileScreen` & `ProfileStorageService`; block non-HTTPS overrides in release builds.
   - Move `android:usesCleartextTraffic="true"` from `main/AndroidManifest.xml` into `src/debug/AndroidManifest.xml` and set `android:usesCleartextTraffic="false"` in `main/AndroidManifest.xml`.
   - Replace `applicationId = "com.example.mobile"` and update `MainActivity.kt` package + add release keystore configuration (`key.properties` gitignored) so `flutter build apk --release` does not use debug keys.

3. **Step 3.7 — Live Multi-User, Resilience & Release E2E Verification + `main` Merge Gate**
   - Execute full live emulator/device verification checklist (below) against `learnmate-ai-app` + `https://learnmate-ai-backend-three.vercel.app`.
   - Verify release APK build (`flutter build apk --release` with `--dart-define` flags) and merge `feature/flutter-supabase-foundation` -> `main`.

> **Note:** If you plan to distribute an APK to external testers *before* implementing full cross-device sync, prioritize **Security Hardening (Step 3.6 items)** first as Step 3.5!

---

## 7. Acceptance Criteria & Testing Requirements for Remaining Steps

### Step 3.5 (Cloud Study Data Sync + Startup Flush)
- **Acceptance Criteria:**
  - Signing into User A on a fresh emulator/device (or clearing app storage and signing back in) restores Profile, Library `documents` (downloading PDF bytes from private `user-pdfs` cleanly on open/use), `bookmarks`, `study_notes`, `chat_messages`, `quizzes`, `quiz_attempts`, `flashcards` (`is_mastered`), `study_activities`, and `study_tasks`.
  - Editing notes, toggling bookmarks, completing quizzes/flashcards, creating planner tasks, and logging study history persist both locally and to Supabase Postgres under RLS (`auth.uid() = user_id`).
  - Deleting a document in Library removes all cloud & local child records cleanly (`0` orphan rows/chunks/files).
  - Offline pending deletions flush automatically after reconnecting or app restart under the owning account.
  - Zero regression to offline unconfigured local mode (`http://10.0.2.2:8000`).
- **Required Automated Tests:**
  - Unit tests with mocked Supabase PostgREST gateway verifying push, pull, merge/conflict resolution, empty/reinstall hydration, per-account `LocalStorageScope` isolation, offline write/delete fallback, and startup queue flush on auth restore.

### Step 3.6 (Android & Profile Security Hardening)
- **Acceptance Criteria:**
  - Release build configuration cannot override `BACKEND_BASE_URL` to cleartext `http://` or view/edit debug server settings in `ProfileScreen`.
  - `main/AndroidManifest.xml` enforces `android:usesCleartextTraffic="false"`; local `10.0.2.2:8000` debug runs continue working via `src/debug/AndroidManifest.xml`.
  - Permanent `applicationId` configured and release signing verified via non-committed `key.properties` / env vars.
- **Required Automated Tests + Build Check:**
  - Widget tests verifying `Backend Server URL` gating (`debug` vs `release` / compile-time override behavior) + `AppConfig` / `ProfileStorageService` HTTPS enforcement.
  - `flutter build apk --release --dart-define=...` verification.

### Live Verification Still Needed (Step 3.7 Checklist)
- [ ] **Account Switching & Cross-User Isolation:** Sign in as User A -> upload PDF + create notes/history -> Sign Out -> Sign in as User B -> confirm User B sees empty Library/History/Profile and receives HTTP `403` if probing User A's `storage_path`.
- [ ] **Session Expiry / `401` Recovery Live Test:** Simulate expired access token -> run RAG query / Study Companion -> verify seamless refresh or clean redirect to `AuthScreen`.
- [ ] **Rate Limit (`429`) Live Test:** Exceed bucket limit on Vercel/Supabase -> verify friendly wait message (`Retry-After`) in Flutter UI without crash or loop.
- [ ] **Offline Delete & Reconnect Flush:** Enable airplane mode -> delete PDF -> reconnect -> restart / open Library -> verify `user-pdfs` object, `public.documents`, and `document_chunks` flush remotely.
- [ ] **Large PDF (`> 4.5 MB` up to `20 MB`) End-to-End Test:** Upload e.g. `8–15 MB` textbook PDF on Android emulator -> confirm Study Companion, Quiz, Flashcards, and RAG index succeed without Vercel `413` errors.
- [ ] **Multi-Device / Reinstall Sync Live Test (after Step 3.5):** Wipe app data -> sign back in -> confirm Library documents and all study records restore from Supabase.
