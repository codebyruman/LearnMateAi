# LearnMate AI — Supabase Database, Auth & Storage Design

> **Target Platform:** Supabase Free Tier (PostgreSQL + `pgvector` + Supabase Auth + Supabase Storage)  
> **Scope Limit Check (Free Tier):** `500 MB` Database · `1 GB` File Storage (`50 MB`/file max) · `50,000 MAU` · Shared Nano Compute (`0.5 GB` RAM).  
> **Design Principle (Ponytail + Gravitas):** Match existing Flutter models (`SavedDocument`, `StudyNote`, `ChatMessage`, `QuizQuestion`, `QuizAttempt`, `Flashcard`, `StudyActivity`, `StudyTask`, `UserProfile`) cleanly with zero redundant tables and strict `auth.uid()` Row Level Security on every table and bucket.

---

## 1. Entity-Relationship Overview

```text
auth.users (Supabase Auth)
  │
  ├── 1:1 ──> public.profiles
  ├── 1:N ──> public.documents
  │              ├── 1:N ──> public.document_chunks (vector(768) + HNSW)
  │              ├── 1:N ──> public.bookmarks
  │              ├── 1:1 ──> public.study_notes (markdown + companion JSONB)
  │              ├── 1:N ──> public.chat_messages (grounded + sources JSONB)
  │              ├── 1:1 ──> public.quizzes (latest deck per doc)
  │              ├── 1:N ──> public.quiz_attempts
  │              ├── 1:N ──> public.flashcards
  │              ├── 1:N ──> public.study_activities
  │              └── 1:N ──> public.study_tasks
  └── Storage ─> private bucket "user-pdfs/{user_id}/{document_id}.pdf"
```

---

## 2. Persistence Split: Local vs. Cloud (Offline-First Sync)

| Data Type | Primary Cloud (Supabase) | Local Cache (Flutter Device) | Rationale |
|---|---|---|---|
| **Auth Session & Refresh Token** | Supabase Auth (`auth.users`) | `supabase_flutter` secure storage | SDK auto-refreshes asymmetric JWT before expiration. |
| **User Profile Settings** | `public.profiles` | `SharedPreferences` (`user_profile_settings`) | `backendUrl` preference remains local debug/override setting (`ProfileScreen`). |
| **PDF Binary Files** | `user-pdfs` Storage bucket | `<appDocumentsDir>/learnmate_pdfs/<id>.pdf` | Needed locally for lag-free `pdfx` zoom rendering & `syncfusion_flutter_pdf` offline yellow highlighting; cloud copy enables FastAPI fetch (`>4.5 MB` Vercel bypass) + multi-device restore. |
| **Temp Highlighted Search PDFs** | Never uploaded | `getTemporaryDirectory()` | Ephemeral UI render artifact (`pdf_preview_screen.dart:301`). |
| **Documents, Bookmarks, Notes, Chats, Quizzes, Flashcards, History, Tasks** | PostgreSQL tables (RLS protected) | `SharedPreferences` JSON mirror | Keeps instant startup UI; reconciles cleanly by `document_id` and `updated_at`. |
| **RAG Embeddings & Chunks** | `public.document_chunks` (`pgvector`) | None (backend-only) | Single authoritative persistent store across Vercel invocations (replaces local `backend/data/chroma/`). |

---

## 3. PostgreSQL Schema & `pgvector` Extension (SQL Blueprint)

> **Important:** Document IDs stay `TEXT` (accepting existing Flutter microsecond IDs like `"1797355864476264"` as well as UUID strings), bounded by `_SAFE_ID_PATTERN` (`^[A-Za-z0-9_-]{1,128}$`) so existing user documents migrate seamlessly without breaking saved links.

```sql
-- 1. Enable pgvector extension
CREATE EXTENSION IF NOT EXISTS vector;

-- 2. User profiles (auto-synced or upserted on first sign-in)
CREATE TABLE public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  display_name TEXT NOT NULL DEFAULT 'LearnMate Student',
  email TEXT,
  daily_goal_minutes INTEGER NOT NULL DEFAULT 45 CHECK (daily_goal_minutes BETWEEN 5 AND 600),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3. PDF Documents + Storage & Index state
CREATE TABLE public.documents (
  id TEXT NOT NULL,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  storage_path TEXT NOT NULL,              -- e.g. "<user_id>/<document_id>.pdf"
  file_size_bytes BIGINT NOT NULL DEFAULT 0 CHECK (file_size_bytes >= 0),
  content_hash TEXT,                       -- SHA-256 hex set when RAG indexed
  total_pages INTEGER NOT NULL DEFAULT 0,
  chunk_count INTEGER NOT NULL DEFAULT 0,
  embedding_model TEXT,
  embedding_dimensions INTEGER,
  indexed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, id)
);

-- 4. RAG Vector Chunks (Replaces ChromaDB collection learnmate_chunks_gemini_embedding_001_768)
CREATE TABLE public.document_chunks (
  id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  chunk_uid TEXT NOT NULL,                 -- "<user_id>:<doc_id>:<hash12>:<idx:05d>"
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  page_number INTEGER NOT NULL CHECK (page_number >= 1),
  page_end INTEGER NOT NULL CHECK (page_end >= 1),
  chunk_index INTEGER NOT NULL CHECK (chunk_index >= 0),
  char_count INTEGER NOT NULL CHECK (char_count >= 1),
  content TEXT NOT NULL,
  embedding VECTOR(768) NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT fk_chunk_document
    FOREIGN KEY (user_id, document_id)
    REFERENCES public.documents(user_id, id)
    ON DELETE CASCADE,
  CONSTRAINT uq_chunk_uid UNIQUE (user_id, document_id, chunk_uid)
);

-- HNSW index tuned for 768-dim cosine similarity (<=> operator) on Free Nano 0.5 GB RAM
CREATE INDEX idx_document_chunks_hnsw
  ON public.document_chunks
  USING hnsw (embedding vector_cosine_ops)
  WITH (m = 16, ef_construction = 64);

CREATE INDEX idx_document_chunks_user_doc
  ON public.document_chunks (user_id, document_id, page_number, chunk_index);

-- 5. Bookmarks
CREATE TABLE public.bookmarks (
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  page_number INTEGER NOT NULL CHECK (page_number >= 1),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, document_id, page_number),
  FOREIGN KEY (user_id, document_id) REFERENCES public.documents(user_id, id) ON DELETE CASCADE
);

-- 6. Study Notes + Study Companion structured data
CREATE TABLE public.study_notes (
  id TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  title TEXT NOT NULL,
  content_markdown TEXT NOT NULL DEFAULT '',
  structured_summary JSONB,                -- StudyCompanionSummary JSON
  topics JSONB NOT NULL DEFAULT '[]'::jsonb, -- StudyTopic[] JSON incl. page_numbers
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, document_id),      -- Matches StudyNotesStorageService 1-note-per-doc invariant
  FOREIGN KEY (user_id, document_id) REFERENCES public.documents(user_id, id) ON DELETE CASCADE
);

-- 7. RAG Chat Messages
CREATE TABLE public.chat_messages (
  id TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('user', 'assistant')),
  text TEXT NOT NULL,
  grounded BOOLEAN NOT NULL DEFAULT TRUE,
  sources JSONB NOT NULL DEFAULT '[]'::jsonb, -- RagSourceReference[]
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, id),
  FOREIGN KEY (user_id, document_id) REFERENCES public.documents(user_id, id) ON DELETE CASCADE
);
CREATE INDEX idx_chat_messages_doc_time ON public.chat_messages (user_id, document_id, created_at);

-- 8. Saved Quiz Deck per Document + Quiz Attempts
CREATE TABLE public.quizzes (
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  questions JSONB NOT NULL DEFAULT '[]'::jsonb,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, document_id),
  FOREIGN KEY (user_id, document_id) REFERENCES public.documents(user_id, id) ON DELETE CASCADE
);

CREATE TABLE public.quiz_attempts (
  id TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  difficulty TEXT NOT NULL DEFAULT 'medium',
  score INTEGER NOT NULL CHECK (score >= 0),
  total_questions INTEGER NOT NULL CHECK (total_questions >= 1),
  completed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, id),
  FOREIGN KEY (user_id, document_id) REFERENCES public.documents(user_id, id) ON DELETE CASCADE
);

-- 9. Flashcards
CREATE TABLE public.flashcards (
  id TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  front TEXT NOT NULL,
  back TEXT NOT NULL,
  is_mastered BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, document_id, id),
  FOREIGN KEY (user_id, document_id) REFERENCES public.documents(user_id, id) ON DELETE CASCADE
);

-- 10. Study History & Study Planner
CREATE TABLE public.study_activities (
  id TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  document_title TEXT NOT NULL,
  activity_type TEXT NOT NULL CHECK (activity_type IN ('read', 'summary', 'chat', 'quiz', 'flashcards')),
  detail TEXT NOT NULL DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, id),
  FOREIGN KEY (user_id, document_id) REFERENCES public.documents(user_id, id) ON DELETE CASCADE
);
CREATE INDEX idx_study_activities_user_time ON public.study_activities (user_id, created_at DESC);

CREATE TABLE public.study_tasks (
  id TEXT NOT NULL,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  document_id TEXT,
  document_title TEXT,
  title TEXT NOT NULL,
  due_date TIMESTAMPTZ NOT NULL,
  is_completed BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, id)
);
```

---

## 4. Row Level Security (RLS) Policies & Vector RPC

Every table **MUST** enable RLS (`FORCE ROW LEVEL SECURITY` optional for extra safety against non-owner roles; note `service_role` bypasses RLS, which is another reason FastAPI should pass the **user's JWT** to PostgREST whenever possible).

```sql
-- Enable RLS across all 10 tables
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_chunks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bookmarks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.study_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.chat_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quizzes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.flashcards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.study_activities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.study_tasks ENABLE ROW LEVEL SECURITY;

-- Profiles policy (uses id = auth.uid())
CREATE POLICY "profiles_owner_all" ON public.profiles
  FOR ALL USING (auth.uid() = id) WITH CHECK (auth.uid() = id);

-- User-owned tables policy template (apply identically to all 9 document/study tables)
CREATE POLICY "documents_owner_all" ON public.documents
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE POLICY "chunks_owner_all" ON public.document_chunks
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE POLICY "bookmarks_owner_all" ON public.bookmarks
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE POLICY "study_notes_owner_all" ON public.study_notes
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE POLICY "chat_messages_owner_all" ON public.chat_messages
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE POLICY "quizzes_owner_all" ON public.quizzes
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE POLICY "quiz_attempts_owner_all" ON public.quiz_attempts
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE POLICY "flashcards_owner_all" ON public.flashcards
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE POLICY "study_activities_owner_all" ON public.study_activities
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE POLICY "study_tasks_owner_all" ON public.study_tasks
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- Semantic search RPC respecting RLS (SECURITY INVOKER executes with caller auth.uid())
CREATE OR REPLACE FUNCTION public.match_document_chunks(
  p_document_id TEXT,
  p_query_embedding VECTOR(768),
  p_match_count INTEGER DEFAULT 5
)
RETURNS TABLE (
  document_id TEXT,
  page_number INTEGER,
  page_end INTEGER,
  chunk_index INTEGER,
  content TEXT,
  similarity DOUBLE PRECISION
)
LANGUAGE SQL
STABLE
SECURITY INVOKER
AS $$
  SELECT
    dc.document_id,
    dc.page_number,
    dc.page_end,
    dc.chunk_index,
    dc.content,
    GREATEST(0.0, LEAST(1.0, 1.0 - (dc.embedding <=> p_query_embedding))) AS similarity
  FROM public.document_chunks dc
  WHERE dc.user_id = auth.uid()
    AND dc.document_id = p_document_id
  ORDER BY dc.embedding <=> p_query_embedding ASC
  LIMIT LEAST(GREATEST(p_match_count, 1), 20);
$$;
```

---

## 5. Private Supabase Storage Bucket (`user-pdfs`)

- **Bucket Settings:** Name `user-pdfs`, **`public = false`**, max file size **20–50 MB** (bounded by Supabase Free **50 MB** limit and `MAX_UPLOAD_SIZE_MB=20`), allowed MIME types: `["application/pdf"]`.
- **Storage RLS Policies on `storage.objects`:**
```sql
CREATE POLICY "user_pdfs_select_own" ON storage.objects
  FOR SELECT TO authenticated
  USING (bucket_id = 'user-pdfs' AND (storage.foldername(name))[1] = auth.uid()::text);

CREATE POLICY "user_pdfs_insert_own" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'user-pdfs' AND (storage.foldername(name))[1] = auth.uid()::text);

CREATE POLICY "user_pdfs_delete_own" ON storage.objects
  FOR DELETE TO authenticated
  USING (bucket_id = 'user-pdfs' AND (storage.foldername(name))[1] = auth.uid()::text);
```
- **Free Tier Capacity Check:**
  - Storage: `1 GB` (`1,024 MB`) holds **~200–500 typical 2–5 MB study PDFs**. Enforce client-side & backend pre-upload quota warning around `800 MB`.
  - Postgres DB: Each PDF chunk (`1,800` chars + `768`-dim float32 vector + HNSW index) takes `~9–10 KB`. Even **10,000 chunks** (`~4,000–6,000` PDF pages) uses **~100 MB** of the `500 MB` database cap!
