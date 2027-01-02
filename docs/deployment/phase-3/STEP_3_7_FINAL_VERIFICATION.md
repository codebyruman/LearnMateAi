# Phase 3 — Step 3.7: Final Multi-User, Offline Resilience & Release Verification

**Branch:** `feature/flutter-supabase-foundation`  
**Target Supabase Project:** `learnmate-ai-app` (South Asia / Mumbai)  
**Target Backend URL:** `https://learnmate-ai-backend-three.vercel.app`

---

## 1. Phase 3 Implementation Coverage (Steps 3.1–3.7)

| Step | Scope | Status |
|---|---|---|
| **3.1** | Supabase SDK, `AppConfig` `--dart-define` validation, non-blocking startup init | Complete (`e3b813c`) |
| **3.2** | Email/password signup/login, session persistence & expiry handling, `LocalStorageScope` per-user isolation | Complete (`e6d25c5`) |
| **3.3** | `AuthenticatedApiClient` (`Bearer` JWT, single `401` refresh retry, `429 Retry-After`, zero cloud `X-User-Id`) | Complete (`d96e506`) |
| **3.4** | Direct `user-pdfs` uploads (`<uid>/<doc_id>.pdf`), `public.documents` upsert/rollback, `storage_path` AI dispatch, deletion cleanup | Complete (`33596b4`, `e6e3f73`, `0755a7f`) |
| **3.5** | Bidirectional `CloudSyncService` across all 10 study tables, durable outbox, atomic missing-PDF download, lifecycle & UI status | Complete (`9095923`) |
| **3.6** | Debug-only `Backend Server URL`, release HTTPS lock, `usesCleartextTraffic="false"`, `com.codebyruman.learnmateai`, fail-fast release signing | Complete (`555cf1b`) |
| **3.5/3.4 Fix** | Preserve original PDF filenames (`ddai_report.pdf`) across RAG indexing, `public.documents.title`, Storage metadata, and multi-device restore | Complete (`e643f23`) |
| **3.7** | Mid-flight account-switch sync guard, multi-user offline resilience regression suite, live OpenAPI & release verification checklist | Complete (current commit) |

---

## 2. Genuine Issues Identified During Step 3.7 Audit

1. **Mid-flight account switching coalescing race (`CloudSyncService.syncNow`):**
   - **Defect:** When User A had an active `_syncInFlight` operation and the user switched to User B before it finished, `_onAuthChanged()` called `syncIfNeeded()` (`force: false`), which coalesced onto User A's `_syncInFlight` future and returned User A's aborted state instead of starting User B's sync.
   - **Fix:** Added `_syncInFlightUserId` tracking in [cloud_sync_service.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/services/cloud_sync_service.dart). When the active user changes mid-sync, `syncNow` awaits completion/abort of the prior user's future and starts a fresh sync for the newly authenticated user.
2. **Deployed Vercel Backend Divergence Check (`origin/main` vs `feature/flutter-supabase-foundation`):**
   - Read-only inspection of `https://learnmate-ai-backend-three.vercel.app/openapi.json` confirmed production currently serves `main` (`summarize-pdf` accepts `file,storage_path` without `document_id`, and `rag/documents/index` accepts `file,storage_path,document_id,force_reindex` without `filename`).
   - **Impact:** Before running live multi-device or RAG filename tests against the cloud URL, the updated backend changes (`backend/main.py`, `backend/rag/pgvector_store.py`, `backend/rag/retrieval_service.py`) must be deployed to a Vercel Preview branch (or merged into `main` after Phase 3 approval).

---

## 3. Manual Live Verification Checklist

### A. Already Live-Verified (on Emulator in Earlier Steps)
- Email/password authentication and session restoration (`AuthScreen`, `AuthSessionGate`).
- Direct PDF upload to private `user-pdfs` bucket (`<user_id>/<document_id>.pdf`) and `public.documents` insert.
- Authenticated AI generation (`Study Companion`, `Quiz`, `Flashcards`) and `RAG Chat` using `storage_path`.
- Library document deletion cleaning `user-pdfs`, `public.documents`, `document_chunks`, and local Study History.
- Flashcard session final-card `Finish` completion & results summary.

### B. Remaining Emulator Tests
- Deploy latest `feature/flutter-supabase-foundation` backend to Vercel Preview and test against it with:
  ```powershell
  flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=sb_publishable_... --dart-define=BACKEND_BASE_URL=<preview-or-prod-url>
  ```
- Verify original filename (`ddai_report.pdf`) persists after running `Ask Your PDF` RAG indexing + `Cloud Sync` pull + clearing/restoring emulator app data.
- Verify Study Notes, Bookmarks, Quizzes, Quiz Attempts, Flashcard mastery, History, Profile goal, and Planner tasks restore cleanly after `pm clear` / reinstall.
- Build and verify signed release APK (`flutter build apk --release --dart-define=...`) with external `android/key.properties` and confirm `Backend Server URL` is hidden and HTTP traffic is blocked.

### C. Remaining Physical-Device Tests *(Deferred by User — Pending Final Release Gate)*
- Cold launch splash video, PDF picker, PDF viewer zoom/search, and Google/YouTube external link launching on physical Android hardware.
- Network transitions between Wi-Fi and cellular data while syncing and downloading cloud PDFs.

### D. Second Supabase Account Tests
- Sign in as **User A** -> create/upload a PDF (`ddai_report.pdf`), bookmark, study note, chat Q&A, quiz attempt, flashcard mastery, and planner task -> sign out.
- Sign in as **User B** -> confirm User B sees empty/own workspace only (`0` documents, bookmarks, notes, tasks, or history from User A).
- Attempt direct backend request using User B's JWT with User A's `storage_path` -> confirm HTTP `403` / RLS rejection.

### E. Offline & Network Interruption Tests
- Sign in as User A -> toggle Airplane Mode -> add a Planner task, toggle a bookmark, and delete a previously uploaded PDF -> confirm local UI updates cleanly with friendly offline status.
- Kill and relaunch app while offline -> reconnect network -> trigger `Cloud Sync` or pull-to-refresh -> confirm queued additions and `pending_storage_deletes` / `pending_rag_deletes` flush once with zero duplicate rows.
