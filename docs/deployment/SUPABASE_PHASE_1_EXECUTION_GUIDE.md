# LearnMate AI — Supabase Phase 1 Execution & Verification Guide

> **Supabase Project:** `learnmate-ai-app` (`South Asia (Mumbai)` · Free Plan)  
> **Connection Check Result:** No Supabase MCP server or local `supabase` CLI session is authorized in this environment. Per Phase 1 instructions, **no SQL was executed remotely**, and the reviewed canonical migration + verification scripts live under `docs/deployment/`.

---

## 1. Canonical Phase 1 Deliverables (`docs/deployment/`)

1. [001_initial_learnmate_schema.sql](file:///c:/flutterDev/Projects/Own/LearnMateAI/docs/deployment/001_initial_learnmate_schema.sql) — Idempotent schema, `vector` + `pgcrypto` extensions, triggers, 11 RLS-protected tables, HNSW + composite indexes, `match_document_chunks` / `replace_document_chunks` / `delete_document_chunks` RPCs, and private `user-pdfs` Storage bucket + policies. *(Identical copy mirrored at `docs/deployment/migrations/001_initial_learnmate_schema.sql`.)*
2. [001_verify_phase1_rls_and_pgvector.sql](file:///c:/flutterDev/Projects/Own/LearnMateAI/docs/deployment/001_verify_phase1_rls_and_pgvector.sql) — Read-only catalog checks (`PART A`) + rolled-back (`BEGIN ... ROLLBACK`) SQL-layer multi-user RLS, re-index, `storage_path` constraint, `pgvector` RPC, and `anon` isolation checks (`PART B`). *(Identical copy mirrored at `docs/deployment/migrations/001_verify_phase1_rls_and_pgvector.sql`.)*
3. [SUPABASE_PHASE_1_SECURITY_REVIEW.md](file:///c:/flutterDev/Projects/Own/LearnMateAI/docs/deployment/SUPABASE_PHASE_1_SECURITY_REVIEW.md) — Independent Gravitas + Ponytail Full SQL, RLS, RAG, and Flutter compatibility review (**PASS**).

---

## 2. Step-by-Step Execution in Supabase SQL Editor (`learnmate-ai-app`)

1. Sign in to **Supabase Dashboard** -> open **`learnmate-ai-app`** (**South Asia (Mumbai)**).
2. Click **SQL Editor** -> **New query**.
3. Open [001_initial_learnmate_schema.sql](file:///c:/flutterDev/Projects/Own/LearnMateAI/docs/deployment/001_initial_learnmate_schema.sql), copy its full contents, paste into the editor, and click **Run**.
   - Expected: `Success. No rows returned` (PostgreSQL completes cleanly; re-running the script is safe and idempotent).
4. Open a second **New query**, paste the full contents of [001_verify_phase1_rls_and_pgvector.sql](file:///c:/flutterDev/Projects/Own/LearnMateAI/docs/deployment/001_verify_phase1_rls_and_pgvector.sql), and click **Run**.
5. Inspect the results:
   - **`PART A` result grids:**
     - Extensions: `vector` and `pgcrypto` under `schema_name = 'extensions'`.
     - Tables: all 11 tables (`bookmarks`, `chat_messages`, `document_chunks`, `documents`, `flashcards`, `profiles`, `quiz_attempts`, `quizzes`, `study_activities`, `study_notes`, `study_tasks`) show `rowsecurity = true`.
     - Indexes: `idx_document_chunks_hnsw`, `idx_document_chunks_user_doc`, plus table B-tree indexes.
     - Bucket: `user-pdfs` with `public = false`, `file_size_limit = 20971520`, `allowed_mime_types = {application/pdf}`.
     - Storage Policies: `user_pdfs_delete_own`, `user_pdfs_insert_own`, `user_pdfs_select_own`, `user_pdfs_update_own`.
   - **`PART B` Messages tab:** Confirms `SQL-LAYER PHASE 1 VERIFICATION PASSED (all 11 RLS tables, atomic re-index, pgvector search, and anon isolation verified; rolled back cleanly).`

---

## 3. Manual Post-SQL Storage HTTP Sanity Check (Dashboard)

Because SQL transactions cannot invoke Supabase Storage's GoTrue HTTP gateway:
1. Open **Storage** in Supabase Dashboard -> verify **`user-pdfs`** displays **Private** (`Public` badge OFF).
2. Confirm in **Database -> Security Advisor** (built into Supabase Dashboard) that zero missing-RLS or mutable `search_path` errors appear on `public` tables/functions.
