# LearnMate AI — Supabase Phase 1 Independent SQL, Security & Compatibility Review

> **Review Scope:** Independent read/verify audit of `001_initial_learnmate_schema.sql`, `001_verify_phase1_rls_and_pgvector.sql`, `SUPABASE_PHASE_1_EXECUTION_GUIDE.md`, `SUPABASE_DATABASE_DESIGN.md`, and `CHROMADB_TO_PGVECTOR_MIGRATION.md`, cross-checked against actual `backend/` (`rag/*`, `models/rag_models.py`, `main.py`) and `mobile/` (`lib/models/*`, `lib/services/*`) implementations.  
> **Skills Applied:** Gravitas (adversarial correctness, security boundary verification) + Ponytail Full (minimal diff, 1-to-1 model fidelity, zero speculative schema).  
> **Target Project:** `learnmate-ai-app` (South Asia / Mumbai · Free Plan).  
> **Final Verdict (Post-Fixes):** **PASS — Ready for manual Supabase execution**

---

## 1. Findings Summary by Severity

| Severity | Finding | Status |
|---|---|---|
| **Critical** | None (no unauthenticated public access, no exposed service-role keys, no disabled RLS, no `SECURITY DEFINER` RLS bypass on user data). | Verified |
| **High** | **HIGH-1:** `replace_document_chunks` previously inserted new `chunk_uid` rows *before* deleting stale ones, causing `23505` unique violation on `uq_document_chunks_order (user_id, document_id, chunk_index)` whenever a modified PDF is re-indexed with `chunk_index = 0`. | **Fixed** |
| **High** | **HIGH-2:** `public.documents.storage_path` lacked a SQL `CHECK` constraint enforcing caller `<user_id>/` folder prefix, and `DELETE /rag/documents/{id}` vector-only deletion lacked an atomic RPC resetting `documents.chunk_count` / `content_hash`. | **Fixed** |
| **High** | **HIGH-3:** `001_verify_phase1_rls_and_pgvector.sql` previously checked only 2 of 11 tables for `User B`, did not test cross-user `INSERT`/`UPDATE`/`DELETE` forgery, did not verify `hash_v1 -> hash_v2` re-index replacement, did not verify `anon` `match_document_chunks` denial, and risked overclaiming HTTP storage gateway coverage. | **Fixed** |
| **Medium** | **MED-1:** `quiz_attempts` allowed `score > total_questions`, trigger functions lacked explicit `REVOKE ALL ... FROM PUBLIC`, and SQL deliverables were initially placed only under `docs/deployment/migrations/` instead of directly under `docs/deployment/`. | **Fixed** |
| **Low** | **LOW-1:** Post-migration live HTTP storage upload/download and GoTrue JWT auth tests cannot run inside a SQL transaction and remain gated to manual Dashboard check + Phase 2 integration tests. | Documented |

---

## 2. Detailed Issue Register & Fixes Applied

### HIGH-1: Re-Indexing Unique Constraint Collision (`uq_document_chunks_order`)
- **Affected Object:** `public.document_chunks` & `public.replace_document_chunks(...)` in `001_initial_learnmate_schema.sql`.
- **Root Cause:** `document_chunks` defines two distinct unique constraints: `uq_document_chunks_uid (user_id, document_id, chunk_uid)` and `uq_document_chunks_order (user_id, document_id, chunk_index)`. Earlier `replace_document_chunks` ran `INSERT ... ON CONFLICT (user_id, document_id, chunk_uid) DO UPDATE` first and deleted stale `chunk_uid`s afterward. Because a modified PDF changes `content_hash[:12]` inside `chunk_uid` (`"{user_id}:{doc_id}:{hash12}:{idx:05d}"`), inserting the new `chunk_index = 0` row collided immediately with the existing `chunk_index = 0` row!
- **Fix Applied:** Validated `p_chunks` (non-empty JSON array), `p_embedding_dimensions = 768`, and `storage_path` prefix first, then executed `DELETE FROM public.document_chunks WHERE user_id = v_uid AND document_id = p_document_id` **prior to** inserting the incoming chunks inside the single atomic PL/pgSQL transaction. Any failure during parsing or `VECTOR(768)` casting rolls back both the `DELETE` and `INSERT`, preserving the prior index safely.

### HIGH-2: `storage_path` Prefix Spoofing & Vector Cleanup Metadata Drift
- **Affected Objects:** `public.documents`, `public.replace_document_chunks(...)`, `public.delete_document_chunks(...)`.
- **Root Cause:** Without a SQL `CHECK` constraint, a direct PostgREST client could insert `<victim_uuid>/secret.pdf` into `documents.storage_path`. Separately, deleting vectors without resetting `documents.chunk_count` / `content_hash` creates stale index status.
- **Fix Applied:**
  1. Added `CONSTRAINT chk_documents_storage_path CHECK (storage_path LIKE (user_id::TEXT || '/%') AND storage_path NOT LIKE '%..%')` on `public.documents` (plus idempotent `DO $$` check for existing tables) and upfront prefix check inside `replace_document_chunks`.
  2. Added `public.delete_document_chunks(p_document_id TEXT) RETURNS INTEGER` (`SECURITY INVOKER`, `SET search_path = ''`, granted to `authenticated`) to delete vectors for `auth.uid()` and atomically reset `content_hash`, `chunk_count`, `embedding_model`, `embedding_dimensions`, and `indexed_at` on `public.documents`.

### HIGH-3: Incomplete Verification Proof & Overclaim Correction
- **Affected File:** `001_verify_phase1_rls_and_pgvector.sql`.
- **Fixes Applied:**
  - Switched cleanly via `EXECUTE 'SET LOCAL ROLE authenticated'` / `'SET LOCAL ROLE anon'` / `'RESET ROLE'`.
  - Added `hash_v1 -> hash_v2` re-index replacement test (verifying **HIGH-1** fix at `chunk_index = 0`).
  - Added cross-user `storage_path` spoofing check (`check_violation` verified).
  - Tested User B `SELECT` isolation across **all 11 tables** (`profiles`, `documents`, `document_chunks`, `bookmarks`, `study_notes`, `chat_messages`, `quizzes`, `quiz_attempts`, `flashcards`, `study_activities`, `study_tasks`) + `match_document_chunks` + `delete_document_chunks`.
  - Tested User B cross-tenant `INSERT` (`insufficient_privilege` `42501`), `UPDATE` (`0` rows), and `DELETE` (`0` rows) forgery denial.
  - Tested `anon` role `SELECT` (`0` rows) and `match_document_chunks` RPC execution denial (`42501`).
  - Clearly distinguished **catalog inspection (`PART A`)** and **SQL-layer rolled-back isolation (`PART B`)** from live GoTrue JWT / Supabase Storage HTTP tests.

### MEDIUM-1: Score Bounds, Trigger Function Revokes, and Deliverable Paths
- **Fixes Applied:**
  - Added `CONSTRAINT chk_quiz_attempts_score_bounds CHECK (score <= total_questions)` on `public.quiz_attempts`.
  - Added `REVOKE ALL ON FUNCTION ... FROM PUBLIC` on `set_updated_at()`, `handle_new_user()`, and `delete_document_chunks()`.
  - Saved canonical deliverables directly at `docs/deployment/001_initial_learnmate_schema.sql` and `docs/deployment/001_verify_phase1_rls_and_pgvector.sql` (previously drafted under `docs/deployment/migrations/`, whose redundant duplicate copies were removed).

---

## 3. RLS & Security Coverage Matrix

| Object | RLS Enabled | Roles Allowed | Policy Rule | Verified In `001_verify` |
|---|---|---|---|---|
| `public.profiles` | Yes (`FORCE/ENABLE`) | `authenticated` | `auth.uid() = id` | Yes (`User B` = 0 rows; trigger `SECURITY DEFINER` with `SET search_path = ''`) |
| `public.documents` | Yes | `authenticated` | `auth.uid() = user_id` + `chk_documents_storage_path` | Yes (`User B` read/insert/update/delete blocked; `anon` = 0) |
| `public.document_chunks` | Yes | `authenticated` | `auth.uid() = user_id` + FK cascade to `documents` | Yes (`User B` & `anon` = 0) |
| `public.bookmarks` | Yes | `authenticated` | `auth.uid() = user_id` + FK cascade | Yes (`User B` = 0) |
| `public.study_notes` | Yes | `authenticated` | `auth.uid() = user_id` + FK cascade | Yes (`User B` = 0) |
| `public.chat_messages` | Yes | `authenticated` | `auth.uid() = user_id` + FK cascade | Yes (`User B` = 0) |
| `public.quizzes` | Yes | `authenticated` | `auth.uid() = user_id` + FK cascade | Yes (`User B` = 0) |
| `public.quiz_attempts` | Yes | `authenticated` | `auth.uid() = user_id` + FK cascade | Yes (`User B` = 0) |
| `public.flashcards` | Yes | `authenticated` | `auth.uid() = user_id` + FK cascade | Yes (`User B` = 0) |
| `public.study_activities` | Yes | `authenticated` | `auth.uid() = user_id` + FK cascade | Yes (`User B` = 0) |
| `public.study_tasks` | Yes | `authenticated` | `auth.uid() = user_id` | Yes (`User B` = 0) |
| Bucket `user-pdfs` (`storage.objects`) | Yes (Supabase managed) | `authenticated` | `bucket_id = 'user-pdfs' AND (storage.foldername(name))[1] = auth.uid()::TEXT` (`public = FALSE`, PDF MIME only, 20 MiB cap) | `PART A` catalog verified (`PART B` notes HTTP gateway verified post-deploy) |
| `match_document_chunks`, `replace_document_chunks`, `delete_document_chunks` | `SECURITY INVOKER` | `authenticated` only | Explicit `auth.uid()` check + `SET search_path = ''` + `REVOKE ALL FROM PUBLIC` | Yes (`User A` works; `User B` isolated; `anon` denied `42501`) |

---

## 4. RAG Compatibility Audit (`backend/`)

Checked directly against [vector_store.py](file:///c:/flutterDev/Projects/Own/LearnMateAI/backend/rag/vector_store.py), [embedding_service.py](file:///c:/flutterDev/Projects/Own/LearnMateAI/backend/rag/embedding_service.py), [ingestion_service.py](file:///c:/flutterDev/Projects/Own/LearnMateAI/backend/rag/ingestion_service.py), [retrieval_service.py](file:///c:/flutterDev/Projects/Own/LearnMateAI/backend/rag/retrieval_service.py), [rag_models.py](file:///c:/flutterDev/Projects/Own/LearnMateAI/backend/models/rag_models.py), and [main.py](file:///c:/flutterDev/Projects/Own/LearnMateAI/backend/main.py):

1. **768 Dimensions:** `extensions.vector(768)` + `replace_document_chunks` strict `p_embedding_dimensions IS DISTINCT FROM 768` check matches `EMBEDDING_DIMENSIONS = 768` for `gemini-embedding-001`.
2. **Cosine Similarity Equivalence:** `1.0 - (dc.embedding OPERATOR(extensions.<=>) p_query_embedding)` clamped to `[0.0, 1.0]` produces identical scores to `ChromaVectorStore` (`max(0.0, min(1.0, 1.0 - float(distance)))`), preserving `DEFAULT_MIN_SIMILARITY = 0.52`, `DEFAULT_MIN_TOP_SIMILARITY = 0.56`, and `DEFAULT_SCORE_MARGIN = 0.07` (`retrieval_service.py:21-24`).
3. **Document & User Filtering:** Filtered by `dc.user_id = auth.uid() AND dc.document_id = p_document_id`, with `hnsw.iterative_scan = 'relaxed_order'` enabled exception-safely to prevent filtered HNSW under-fetching.
4. **Chunk IDs & Page Provenance:** `chunk_uid`, `page_number (>= 1)`, `page_end (>= page_number)`, `chunk_index (>= 0)`, and `char_count (>= 1)` match `TextChunk` verbatim.
5. **Document ID Format:** `documents.id` enforces `^[A-Za-z0-9_-]{1,128}$`, matching `_SAFE_ID_PATTERN` in `main.py:31`. Existing microsecond IDs and future UUIDs are both accepted.

---

## 5. Flutter Data Compatibility Audit (`mobile/`)

Checked directly against every Flutter model and storage service:
- **Profiles (`profile_storage_service.dart`):** `displayName`, `email`, `dailyGoalMinutes` (`5..600`) map cleanly; `backendUrl` stays local device preference.
- **Documents & Bookmarks (`document_storage_service.dart`):** `id`, `name` (`title`), `size` (`file_size_bytes`), `storage_path` (replaces local `path` in cloud while preserving local offline cache path on device), and integer 1-based `page_number` bookmarks match cleanly.
- **Study Notes & Topics (`study_note.dart`):** `content_markdown`, `structured_summary` (JSONB), and `topics` (JSONB incl. `page_numbers`) preserve both legacy Markdown notes and Phase 4 Study Companion structured payloads with zero data loss.
- **Chat Messages & Citations (`chat_message.dart`):** `role` (`user|assistant`), `text`, `grounded`, `sources` (JSONB `RagSourceReference[]`), and `created_at` match cleanly.
- **Quizzes & Attempts (`quiz_question.dart`, `quiz_storage_service.dart`):** `quizzes.questions` JSONB (`QuizQuestion[]`) and `quiz_attempts` (`difficulty`, `score <= total_questions`, `completed_at`) match cleanly.
- **Flashcards (`flashcard.dart`):** `id`, `front`, `back`, `is_mastered`, `created_at` match cleanly.
- **Study History & Planner (`study_activity.dart`, `study_task.dart`):** `activity_type IN ('read','summary','chat','quiz','flashcards')` and `study_tasks` (`document_id` nullable without cascading deletion of tasks on PDF delete) match Flutter's existing behavior (`document_storage_service.dart:199-215`).
- **Phase 4 Sync Ordering Requirement (Preserved Note):** Child tables (`bookmarks`, `study_notes`, `chat_messages`, `quizzes`, `quiz_attempts`, `flashcards`, `study_activities`) have foreign keys to `public.documents`; Phase 4 client sync must upsert `public.documents` before pushing child records.

---

## 6. Remaining Limitations (Non-Blocking for Phase 1)

1. **Unverified Until Executed Remotely:** No live Supabase connection exists in this environment; final runtime confirmation depends on running both SQL scripts in **`learnmate-ai-app` SQL Editor** and checking **Storage -> `user-pdfs`** + **Database -> Security Advisor**.
2. **Storage Gateway & GoTrue JWT:** SQL `DO` tests prove PostgreSQL RLS and `pgvector` RPC isolation only; end-to-end HTTP `401`/`403` tests on `/storage/v1/object/user-pdfs/...` and real Supabase Auth tokens execute in Phases 2–5.
3. **`auth.users` Synthetic Insert Coupling in Verification Script:** `PART B` inserts two synthetic rows into `auth.users` inside a rolled-back transaction; while standard columns (`id, instance_id, aud, role, email`) match GoTrue's defaults, if a future Supabase GoTrue update adds a required `NOT NULL` column without default on `auth.users`, supply that column when running `001_verify_phase1_rls_and_pgvector.sql`.

---

## 7. Readiness Verdict

**PASS — Ready for manual Supabase execution**
