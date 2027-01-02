# LearnMate AI — Step 3.5 Field Mapping & Schema Verification

Verified directly against [`001_initial_learnmate_schema.sql`](../001_initial_learnmate_schema.sql), [`002_phase2_rate_limiting.sql`](../002_phase2_rate_limiting.sql), and Flutter models under `mobile/lib/models/` & `mobile/lib/services/`.

---

## Complete Supabase Table Inventory (12 Tables Total)

| # | Table | Sync Role | RLS Policy | Migration Needed? |
|---|---|---|---|---|
| 1 | `public.profiles` | Bidirectional sync | `auth.uid() = id` | No |
| 2 | `public.documents` | Bidirectional sync + Storage PDF pull/download | `auth.uid() = user_id` | No |
| 3 | `public.document_chunks` | Backend FastAPI (`PgVectorStore`) | `auth.uid() = user_id` | No |
| 4 | `public.bookmarks` | Bidirectional sync (FK `user_id, document_id`) | `auth.uid() = user_id` | No |
| 5 | `public.study_notes` | Bidirectional sync (FK `user_id, document_id`) | `auth.uid() = user_id` | No |
| 6 | `public.chat_messages` | Bidirectional sync (FK `user_id, document_id`) | `auth.uid() = user_id` | No |
| 7 | `public.quizzes` | Bidirectional sync (FK `user_id, document_id`) | `auth.uid() = user_id` | No |
| 8 | `public.quiz_attempts` | Bidirectional sync (FK `user_id, document_id`) | `auth.uid() = user_id` | No |
| 9 | `public.flashcards` | Bidirectional sync (FK `user_id, document_id`) | `auth.uid() = user_id` | No |
| 10 | `public.study_activities` | Bidirectional sync (FK `user_id, document_id`) | `auth.uid() = user_id` | No |
| 11 | `public.study_tasks` | Bidirectional sync (`document_id` nullable, no FK) | `auth.uid() = user_id` | No |
| 12 | `public.api_rate_limits` | Backend quota RPC (`consume_rate_limit`) only — read-only `SELECT` for `authenticated` | `auth.uid() = user_id` | No |

---

## Exact Column-to-Model Mappings

### 1. `public.profiles` <-> `UserProfile` (`profile_storage_service.dart`)
- **PK:** `id` (`UUID`, `auth.uid()`)
- **Fields:**
  - `id` <- authenticated `auth.uid()` (never client-supplied authorization)
  - `display_name` <-> `UserProfile.displayName` (`TEXT`, default `'LearnMate Student'`)
  - `email` <-> `UserProfile.email` (`TEXT?`)
  - `daily_goal_minutes` <-> `UserProfile.dailyGoalMinutes` (`INTEGER`, `CHECK (5..600)`)
  - `updated_at` <-> local `profile_updated_at` timestamp (`TIMESTAMPTZ`, auto-updated by `trg_profiles_updated_at`)
  - *(Excluded from cloud sync: `UserProfile.backendUrl` stays local-only)*
- **Conflict Resolution:** Last-Write-Wins via `updated_at` (push pending local edits first; otherwise apply newer timestamp).

### 2. `public.documents` <-> `SavedDocument` (`document_storage_service.dart`)
- **PK:** `(user_id, id)` (`id ~ '^[A-Za-z0-9_-]{1,128}$'`)
- **Constraints:** `chk_documents_storage_path`: `storage_path LIKE (user_id::TEXT || '/%') AND storage_path NOT LIKE '%..%'`
- **Fields:**
  - `id` <-> `SavedDocument.id` (`TEXT`)
  - `user_id` <- authenticated `auth.uid()`
  - `title` <-> `SavedDocument.name` (`TEXT`)
  - `storage_path` <-> `SavedDocument.storagePath` (`TEXT`, canonical `<user_id>/<document_id>.pdf`)
  - `file_size_bytes` <-> `SavedDocument.size` (`BIGINT >= 0`)
  - `updated_at` <-> `SavedDocument.updatedAt` (`TIMESTAMPTZ`, auto-updated by `trg_documents_updated_at`)
  - *(Local-only runtime cache field: `SavedDocument.path` under `appDocsDir/${LocalStorageScope.scopedDocumentsFolder()}/$id.pdf`)*
- **Restore & Conflict Resolution:** Push/delete via `PdfStorageService` first; pull cloud rows, detect missing/empty local PDF files, download from `user-pdfs`, validate non-empty `<= 20 MB` + `%PDF-`, and write atomically. Skip download when valid cached file already exists locally.

### 3. `public.bookmarks` <-> `DocumentStorageService` bookmarks (`List<int>`)
- **PK:** `(user_id, document_id, page_number)`
- **FK:** `(user_id, document_id)` -> `public.documents(user_id, id) ON DELETE CASCADE`
- **Fields:**
  - `user_id` <- authenticated `auth.uid()`
  - `document_id` <-> scoped key `bookmarks_<documentId>` (`TEXT`)
  - `page_number` <-> `int` page (`>= 1`)
  - `created_at` (`TIMESTAMPTZ`)
- **Conflict Resolution:** Pending add/remove outbox flushes first (`upsert` / `delete` per `(user_id, document_id, page_number)`), then cloud set becomes authoritative for that document.

### 4. `public.study_notes` <-> `StudyNote` (`models/study_note.dart`)
- **PK:** `(user_id, document_id)`
- **FK:** `(user_id, document_id)` -> `public.documents(user_id, id) ON DELETE CASCADE`
- **Fields:**
  - `id` <-> `StudyNote.id` (`TEXT`)
  - `user_id` <-> `StudyNote.userId` (`UUID`, always overridden with authenticated `auth.uid()` on push)
  - `document_id` <-> `StudyNote.documentId` (`TEXT`)
  - `title` <-> `StudyNote.title` (`TEXT`)
  - `content_markdown` <-> `StudyNote.contentMarkdown` (`TEXT`)
  - `structured_summary` (`JSONB?`) <-> `StudyNote.structuredSummary?.toJson()` / `fromJson`
  - `topics` (`JSONB`) <-> `StudyNote.topics.map((t) => t.toJson()).toList()`
  - `created_at` <-> `StudyNote.createdAt`
  - `updated_at` <-> `StudyNote.updatedAt` (auto-updated by `trg_study_notes_updated_at`)
- **Conflict Resolution:** Push outbox first; compare `updatedAt` timestamps and keep whichever record is newer.

### 5. `public.chat_messages` <-> `ChatMessage` (`models/chat_message.dart`)
- **PK:** `(user_id, id)`
- **FK:** `(user_id, document_id)` -> `public.documents(user_id, id) ON DELETE CASCADE`
- **Fields:**
  - `id` <-> `ChatMessage.id` (`TEXT`)
  - `user_id` <- authenticated `auth.uid()`
  - `document_id` <-> `ChatMessage.documentId` (`TEXT`)
  - `role` <-> `ChatMessage.role` (`'user'` | `'assistant'`)
  - `text` <-> `ChatMessage.text` (`TEXT`)
  - `grounded` <-> `ChatMessage.grounded` (`BOOLEAN`)
  - `sources` (`JSONB`) <-> `ChatMessage.sources.map((s) => s.toJson()).toList()`
  - `created_at` <-> `ChatMessage.createdAt`
- **Conflict Resolution:** Ordered outbox (handles `upsert` and `clearChatForDocument` doc-level deletes) flushes first; pull merges by message `id` ordered by `created_at` ascending (respecting doc clears).

### 6. `public.quizzes` <-> `List<QuizQuestion>` (`models/quiz_question.dart`, `QuizStorageService`)
- **PK:** `(user_id, document_id)`
- **FK:** `(user_id, document_id)` -> `public.documents(user_id, id) ON DELETE CASCADE`
- **Fields:**
  - `user_id` <- authenticated `auth.uid()`
  - `document_id` <-> key `quiz_questions_<documentId>`
  - `questions` (`JSONB`) <-> `questions.map((q) => q.toJson()).toList()`
  - `updated_at` <-> local `quiz_updated_at_<documentId>` (auto-updated by `trg_quizzes_updated_at`)
- **Conflict Resolution:** LWW on `updated_at` after outbox flush.

### 7. `public.quiz_attempts` <-> `QuizAttempt` (`models/quiz_question.dart`, `QuizStorageService`)
- **PK:** `(user_id, id)`
- **FK:** `(user_id, document_id)` -> `public.documents(user_id, id) ON DELETE CASCADE`
- **Constraints:** `difficulty IN ('easy', 'medium', 'hard')`, `score >= 0`, `total_questions >= 1`, `score <= total_questions`
- **Fields:**
  - `id` <-> `QuizAttempt.id`
  - `user_id` <- authenticated `auth.uid()`
  - `document_id` <-> `QuizAttempt.documentId`
  - `difficulty` <-> normalized `QuizAttempt.difficulty`
  - `score` <-> `QuizAttempt.score`
  - `total_questions` <-> `QuizAttempt.totalQuestions`
  - `completed_at` <-> `QuizAttempt.completedAt`
- **Conflict Resolution:** Append-only upsert on `(user_id, id)`; sorted descending by `completed_at`.

### 8. `public.flashcards` <-> `Flashcard` (`models/flashcard.dart`, `FlashcardsStorageService`)
- **PK:** `(user_id, document_id, id)`
- **FK:** `(user_id, document_id)` -> `public.documents(user_id, id) ON DELETE CASCADE`
- **Fields:**
  - `id` <-> `Flashcard.id`
  - `user_id` <- authenticated `auth.uid()`
  - `document_id` <-> `Flashcard.documentId`
  - `front` <-> `Flashcard.front`
  - `back` <-> `Flashcard.back`
  - `is_mastered` <-> `Flashcard.isMastered`
  - `created_at` <-> `Flashcard.createdAt`
- **Conflict Resolution:** Outbox flushes deck replace/mastery upserts/deletes first; pulled rows grouped by `document_id` ordered by `created_at` / card ID.

### 9. `public.study_activities` <-> `StudyActivity` (`models/study_activity.dart`, `StudyHistoryService`)
- **PK:** `(user_id, id)`
- **FK:** `(user_id, document_id)` -> `public.documents(user_id, id) ON DELETE CASCADE`
- **Constraints:** `activity_type IN ('read', 'summary', 'chat', 'quiz', 'flashcards')`
- **Fields:**
  - `id` <-> `StudyActivity.id`
  - `user_id` <- authenticated `auth.uid()`
  - `document_id` <-> `StudyActivity.documentId`
  - `document_title` <-> `StudyActivity.documentTitle`
  - `activity_type` <-> `StudyActivity.activityType`
  - `detail` <-> `StudyActivity.detail`
  - `created_at` <-> `StudyActivity.createdAt`
- **Conflict Resolution:** Outbox flushes pending inserts + `deleteActivitiesForDocument` + `clearHistory` first; pull deduplicates by `id`, sorts newest-first, and caps display/local cache cleanly.

### 10. `public.study_tasks` <-> `StudyTask` (`models/study_task.dart`, `StudyPlannerStorageService`)
- **PK:** `(user_id, id)`
- **Constraints:** `document_id IS NULL OR document_id ~ '^[A-Za-z0-9_-]{1,128}$'` (no FK constraint)
- **Fields:**
  - `id` <-> `StudyTask.id`
  - `user_id` <- authenticated `auth.uid()`
  - `document_id` <-> `StudyTask.documentId`
  - `document_title` <-> `StudyTask.documentTitle`
  - `title` <-> `StudyTask.title`
  - `due_date` <-> `StudyTask.dueDate`
  - `is_completed` <-> `StudyTask.isCompleted`
  - `created_at` <-> `StudyTask.createdAt`
- **Conflict Resolution:** Outbox flushes pending inserts/toggles/deletes first; pull merges active remote state and preserves sorting (incomplete first, then `dueDate` ascending).

---

## Schema Assessment

Every syncable table in [`001_initial_learnmate_schema.sql`](../001_initial_learnmate_schema.sql) already has deterministic composite primary keys, `auth.uid()` RLS isolation (`FOR ALL TO authenticated`), cascade deletes via `public.documents`, and `updated_at` triggers on mutable blob tables (`profiles`, `documents`, `study_notes`, `quizzes`). Combined with a persistent per-user outbox (`pending_cloud_sync_ops`) flushed prior to pull, **no SQL schema migration is required** for Step 3.5.
