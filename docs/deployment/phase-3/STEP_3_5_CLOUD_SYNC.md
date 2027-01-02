# LearnMate AI — Phase 3, Step 3.5: Cloud Study Data Sync & Document Restore

## Overview

Step 3.5 implements bidirectional, offline-first cloud synchronization across all 10 user-owned Supabase PostgreSQL study tables (`profiles`, `documents`, `bookmarks`, `study_notes`, `chat_messages`, `quizzes`, `quiz_attempts`, `flashcards`, `study_activities`, `study_tasks`) plus private `user-pdfs` Storage document restoration and atomic PDF downloads.

---

## Synchronization Architecture

- **Coordinator:** `CloudSyncService` ([mobile/lib/services/cloud_sync_service.dart](../../../mobile/lib/services/cloud_sync_service.dart))
- **Abstraction:** `CloudSyncGateway` / `SupabaseCloudSyncGateway` backed strictly by the authenticated caller's Supabase session JWT (`SupabaseService.clientOrNull`). Zero service-role keys are used anywhere in Flutter.
- **Persistence Strategy:** Local-first `SharedPreferences` scoped per user (`LocalStorageScope.scopedKey('u_<uid>_...')`) paired with a durable outbox (`pending_cloud_sync_ops`) flushed in foreign-key dependency order before pulling remote updates.
- **Singleflight & Cooldown:** Concurrent calls coalesce onto one active `_syncInFlight` future. Passive startup/resume triggers skip redundant full-table pulls within a 5-minute cooldown (`_syncCooldown`) unless pending outbox operations exist or `force: true` (Pull-to-Refresh / Retry / Profile `Cloud Sync`) is invoked.
- **Account Isolation Guard:** Every sync phase checks `LocalStorageScope.activeUserId == expectedUserId` and aborts cleanly if account switch or sign-out happens mid-flight.

---

## Table Mappings & Conflict Resolution

For full column-to-model tables see [STEP_3_5_FIELD_MAPPING.md](STEP_3_5_FIELD_MAPPING.md).

| Table | Conflict Resolution | Delete Synchronization | Notes |
|---|---|---|---|
| `public.profiles` | LWW (`updated_at`) | User-owned cascade | Excludes local-only `backendUrl` |
| `public.documents` | Cloud pull + owned path validation | Storage object + `documents` + `/rag/documents/{id}` | Triggers atomic missing-PDF download |
| `public.bookmarks` | Outbox flush -> authoritative set per doc | `(user_id, document_id, page_number)` delete op | FK -> `documents` |
| `public.study_notes` | LWW (`updated_at` comparison) | `delete_by_doc` op | Preserves `structuredSummary` & `topics` JSONB |
| `public.chat_messages` | Outbox flush -> ordered merge by `created_at` | `delete_by_doc` on Clear Chat | Preserves `RagSourceReference` JSONB |
| `public.quizzes` | LWW (`updated_at` comparison) | `delete_by_doc` op | Stores `quiz_updated_at_<docId>` locally |
| `public.quiz_attempts` | Append-only idempotent `upsert` (`(user_id, id)`) | `delete_by_doc` op | Clamps bounds (`score <= total_questions`) |
| `public.flashcards` | Outbox `replace_doc` flush -> ordered pull | `delete_by_doc` op | Preserves `is_mastered` progress |
| `public.study_activities` | Outbox flush -> deduplicated desc merge | `delete_by_doc` & `clear_all` | Validated against `activity_type` enum |
| `public.study_tasks` | Outbox upsert/delete flush -> due-date sort | Single-task delete op | `document_id` optional (no FK) |

> **Schema / Migration Verdict:** No SQL migration was required (`public.documents` + `001_initial_learnmate_schema.sql` RLS policies, PKs, and `updated_at` triggers already satisfy all requirements cleanly).

---

## Document Restore & Atomic PDF Download

1. `CloudSyncService._pullAndMergeDocuments` pulls `public.documents` rows for the signed-in user and validates `PdfStorageService.isOwnedStoragePath(storagePath, userId: userId, expectedDocumentId: docId)` so foreign paths can never be downloaded.
2. Existing non-empty local files under `learnmate_pdfs/<user_id>/<doc_id>.pdf` are reused directly with **zero duplicate downloads**.
3. Missing or empty local PDFs are downloaded via `user-pdfs` (`StorageFileApi.download`), validated (non-empty, `<= 20 MB`, `%PDF-` magic header), written to `<path>.part`, and atomically renamed to `<path>`. Failed/corrupted downloads delete `<path>.part` cleanly.
4. Restored document metadata still renders in `LibraryScreen` if a download was interrupted; opening a document or launching any AI tool calls `DocumentStorageService.ensureLocalPdfAvailable(doc)` to retry cleanly.

---

## Lifecycle & UI Integration

- **`AuthSessionGate`:** Binds `CloudSyncService.instance.bindAuthLifecycle()` so session restoration and login automatically flush pending RAG/Storage deletions + outbox mutations and hydrate cloud data without blocking UI rendering.
- **`MainNavigation`:** Observes `AppLifecycleState.resumed` to run passive cooldown-gated `syncIfStale()`.
- **`LibraryScreen`:** Adds `RefreshIndicator` pull-to-refresh, compact sync status strip with `Retry` action, and automatic on-demand download when opening cloud-restored PDFs.
- **`ProfileScreen`:** Displays `Cloud Sync` / `Retry Cloud Sync` with live status, last successful sync timestamp (only on `CloudSyncStatus.synced`, never on `partialError`), and manual sync trigger.

---

## Verification Summary

### Automated Tests (Mocked `CloudSyncGateway`, `_InMemoryCloudGateway`, `_FakeAuthGateway`, `MockClient`)
- `flutter analyze --no-pub --suppress-analytics`: verified clean (`No issues found!`).
- `flutter test --no-pub --timeout 30s --suppress-analytics`: verified all suites pass including `mobile/test/cloud_sync_step35_test.dart` covering all 10 tables, bidirectional push/pull, timestamps/LWW, duplicates, partial failures, offline queueing, concurrent coalescing, cooldown, Account A/B isolation, session expiry, PDF download validation/recovery, queue flushing, and `ProfileScreen` sync UI states.

> *Mocked unit/widget tests do not prove live Supabase/Vercel execution.*

### Remaining Manual Live-Verification Steps
1. Run app with `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=sb_publishable_... --dart-define=BACKEND_BASE_URL=https://learnmate-ai-backend-three.vercel.app`.
2. Sign in as User A, create a PDF, bookmark, study note, chat message, quiz + attempt, flashcard mastery, and planner task; verify rows populate inside Supabase Dashboard across all corresponding `public.*` tables.
3. Clear emulator app data (or install on a second emulator), sign back in as User A, and confirm Library restores the PDF (re-downloading automatically from `user-pdfs`) along with all bookmarks, notes, chats, quizzes, flashcards, history, tasks, and profile goal.
4. Enable airplane mode, add a task + delete a PDF, reconnect network, pull-to-refresh or restart, and confirm offline additions/deletions synchronize cleanly with zero errors.
5. Sign out, sign in as User B, and verify User B sees empty Library/History/Planner/Profile and cannot view or download User A's records.
