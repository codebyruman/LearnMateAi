-- ============================================================================
-- LearnMate AI — Supabase Phase 1 Initial Schema, Storage & Vector RPCs
-- Target Project : learnmate-ai-app (South Asia / Mumbai, Free Plan)
-- Compatibility  : PostgreSQL 15+ / Supabase SQL Editor (Idempotent)
-- Security Model : Strict auth.uid() RLS on every table & private bucket
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. EXTENSIONS (Isolated in `extensions` schema per Supabase best practice)
-- ----------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS extensions;

CREATE EXTENSION IF NOT EXISTS vector SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto SCHEMA extensions;

-- ----------------------------------------------------------------------------
-- 2. SHARED HELPER TRIGGERS
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.set_updated_at() FROM PUBLIC;

-- Automatically provision a minimal profile row whenever a user registers.
-- Uses SECURITY DEFINER because GoTrue invokes auth.users triggers under supabase_auth_admin.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.profiles (id, display_name, email)
  VALUES (
    NEW.id,
    COALESCE(
      NULLIF(TRIM(NEW.raw_user_meta_data ->> 'full_name'), ''),
      NULLIF(TRIM(NEW.raw_user_meta_data ->> 'name'), ''),
      'LearnMate Student'
    ),
    NEW.email
  )
  ON CONFLICT (id) DO UPDATE
    SET email = COALESCE(EXCLUDED.email, public.profiles.email),
        updated_at = NOW();
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC;

-- ----------------------------------------------------------------------------
-- 3. CORE TABLES (Matched 1-to-1 with existing Flutter & FastAPI models)
-- ----------------------------------------------------------------------------

-- 3.1 User Profiles (matches UserProfile in profile_storage_service.dart)
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  display_name TEXT NOT NULL DEFAULT 'LearnMate Student',
  email TEXT,
  daily_goal_minutes INTEGER NOT NULL DEFAULT 45
    CHECK (daily_goal_minutes BETWEEN 5 AND 600),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3.2 Saved PDF Documents & RAG Index Metadata
-- Matches SavedDocument (document_storage_service.dart) + RagDocumentStatusResponse (rag_models.py)
-- Uses TEXT document_id constrained to backend _SAFE_ID_PATTERN: ^[A-Za-z0-9_-]{1,128}$
-- storage_path is database-enforced to live strictly under "<user_id>/" without ".." traversal.
CREATE TABLE IF NOT EXISTS public.documents (
  id TEXT NOT NULL CHECK (id ~ '^[A-Za-z0-9_-]{1,128}$'),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  storage_path TEXT NOT NULL,
  file_size_bytes BIGINT NOT NULL DEFAULT 0 CHECK (file_size_bytes >= 0),
  content_hash TEXT,
  total_pages INTEGER NOT NULL DEFAULT 0 CHECK (total_pages >= 0),
  chunk_count INTEGER NOT NULL DEFAULT 0 CHECK (chunk_count >= 0),
  embedding_model TEXT,
  embedding_dimensions INTEGER CHECK (embedding_dimensions IS NULL OR embedding_dimensions > 0),
  indexed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, id),
  CONSTRAINT chk_documents_storage_path
    CHECK (storage_path LIKE (user_id::TEXT || '/%') AND storage_path NOT LIKE '%..%')
);

-- Ensure check constraint exists if table was created earlier without it
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'chk_documents_storage_path'
      AND conrelid = 'public.documents'::regclass
  ) THEN
    ALTER TABLE public.documents
      ADD CONSTRAINT chk_documents_storage_path
      CHECK (storage_path LIKE (user_id::TEXT || '/%') AND storage_path NOT LIKE '%..%');
  END IF;
END;
$$;

-- 3.3 RAG Vector Chunks (768-dim cosine vectors for gemini-embedding-001)
-- Matches TextChunk (ingestion_service.py) & ChromaVectorStore metadata (vector_store.py)
CREATE TABLE IF NOT EXISTS public.document_chunks (
  id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  chunk_uid TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  page_number INTEGER NOT NULL CHECK (page_number >= 1),
  page_end INTEGER NOT NULL CHECK (page_end >= page_number),
  chunk_index INTEGER NOT NULL CHECK (chunk_index >= 0),
  char_count INTEGER NOT NULL CHECK (char_count >= 1),
  content TEXT NOT NULL,
  embedding extensions.vector(768) NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT fk_document_chunks_document
    FOREIGN KEY (user_id, document_id)
    REFERENCES public.documents(user_id, id)
    ON DELETE CASCADE,
  CONSTRAINT uq_document_chunks_uid UNIQUE (user_id, document_id, chunk_uid),
  CONSTRAINT uq_document_chunks_order UNIQUE (user_id, document_id, chunk_index)
);

-- 3.4 Document Bookmarks (matches bookmarks_<documentId> in document_storage_service.dart)
CREATE TABLE IF NOT EXISTS public.bookmarks (
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  page_number INTEGER NOT NULL CHECK (page_number >= 1),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, document_id, page_number),
  CONSTRAINT fk_bookmarks_document
    FOREIGN KEY (user_id, document_id)
    REFERENCES public.documents(user_id, id)
    ON DELETE CASCADE
);

-- 3.5 AI Study Notes & Study Companion (matches StudyNote in models/study_note.dart)
CREATE TABLE IF NOT EXISTS public.study_notes (
  id TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  title TEXT NOT NULL,
  content_markdown TEXT NOT NULL DEFAULT '',
  structured_summary JSONB,
  topics JSONB NOT NULL DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, document_id),
  CONSTRAINT fk_study_notes_document
    FOREIGN KEY (user_id, document_id)
    REFERENCES public.documents(user_id, id)
    ON DELETE CASCADE
);

-- 3.6 RAG Chat Messages (matches ChatMessage + RagSourceReference in models/chat_message.dart)
CREATE TABLE IF NOT EXISTS public.chat_messages (
  id TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('user', 'assistant')),
  text TEXT NOT NULL,
  grounded BOOLEAN NOT NULL DEFAULT TRUE,
  sources JSONB NOT NULL DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, id),
  CONSTRAINT fk_chat_messages_document
    FOREIGN KEY (user_id, document_id)
    REFERENCES public.documents(user_id, id)
    ON DELETE CASCADE
);

-- 3.7 Saved Quizzes & Completed Quiz Attempts (matches models/quiz_question.dart)
CREATE TABLE IF NOT EXISTS public.quizzes (
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  questions JSONB NOT NULL DEFAULT '[]'::jsonb,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, document_id),
  CONSTRAINT fk_quizzes_document
    FOREIGN KEY (user_id, document_id)
    REFERENCES public.documents(user_id, id)
    ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS public.quiz_attempts (
  id TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  difficulty TEXT NOT NULL DEFAULT 'medium'
    CHECK (difficulty IN ('easy', 'medium', 'hard')),
  score INTEGER NOT NULL CHECK (score >= 0),
  total_questions INTEGER NOT NULL CHECK (total_questions >= 1),
  completed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, id),
  CONSTRAINT chk_quiz_attempts_score_bounds CHECK (score <= total_questions),
  CONSTRAINT fk_quiz_attempts_document
    FOREIGN KEY (user_id, document_id)
    REFERENCES public.documents(user_id, id)
    ON DELETE CASCADE
);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'chk_quiz_attempts_score_bounds'
      AND conrelid = 'public.quiz_attempts'::regclass
  ) THEN
    ALTER TABLE public.quiz_attempts
      ADD CONSTRAINT chk_quiz_attempts_score_bounds
      CHECK (score <= total_questions);
  END IF;
END;
$$;

-- 3.8 Active-Recall Flashcards (matches models/flashcard.dart)
CREATE TABLE IF NOT EXISTS public.flashcards (
  id TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  front TEXT NOT NULL,
  back TEXT NOT NULL,
  is_mastered BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, document_id, id),
  CONSTRAINT fk_flashcards_document
    FOREIGN KEY (user_id, document_id)
    REFERENCES public.documents(user_id, id)
    ON DELETE CASCADE
);

-- 3.9 Chronological Study History (matches models/study_activity.dart)
CREATE TABLE IF NOT EXISTS public.study_activities (
  id TEXT NOT NULL,
  user_id UUID NOT NULL,
  document_id TEXT NOT NULL,
  document_title TEXT NOT NULL,
  activity_type TEXT NOT NULL
    CHECK (activity_type IN ('read', 'summary', 'chat', 'quiz', 'flashcards')),
  detail TEXT NOT NULL DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, id),
  CONSTRAINT fk_study_activities_document
    FOREIGN KEY (user_id, document_id)
    REFERENCES public.documents(user_id, id)
    ON DELETE CASCADE
);

-- 3.10 Study Planner Tasks (matches models/study_task.dart; document link optional)
CREATE TABLE IF NOT EXISTS public.study_tasks (
  id TEXT NOT NULL,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  document_id TEXT CHECK (document_id IS NULL OR document_id ~ '^[A-Za-z0-9_-]{1,128}$'),
  document_title TEXT,
  title TEXT NOT NULL,
  due_date TIMESTAMPTZ NOT NULL,
  is_completed BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, id)
);

-- ----------------------------------------------------------------------------
-- 4. INDEXES (Vector HNSW + Fast Per-User/Document Access Paths)
-- ----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_document_chunks_hnsw
  ON public.document_chunks
  USING hnsw (embedding extensions.vector_cosine_ops)
  WITH (m = 16, ef_construction = 64);

CREATE INDEX IF NOT EXISTS idx_document_chunks_user_doc
  ON public.document_chunks (user_id, document_id, page_number, chunk_index);

CREATE INDEX IF NOT EXISTS idx_documents_user_updated
  ON public.documents (user_id, updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_chat_messages_doc_time
  ON public.chat_messages (user_id, document_id, created_at);

CREATE INDEX IF NOT EXISTS idx_quiz_attempts_doc_time
  ON public.quiz_attempts (user_id, document_id, completed_at DESC);

CREATE INDEX IF NOT EXISTS idx_study_activities_user_time
  ON public.study_activities (user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_study_tasks_user_due
  ON public.study_tasks (user_id, is_completed, due_date);

-- ----------------------------------------------------------------------------
-- 5. ATTACH AUTOMATIC `updated_at` & AUTH PROFILE TRIGGERS
-- ----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_profiles_updated_at ON public.profiles;
CREATE TRIGGER trg_profiles_updated_at
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_documents_updated_at ON public.documents;
CREATE TRIGGER trg_documents_updated_at
  BEFORE UPDATE ON public.documents
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_study_notes_updated_at ON public.study_notes;
CREATE TRIGGER trg_study_notes_updated_at
  BEFORE UPDATE ON public.study_notes
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_quizzes_updated_at ON public.quizzes;
CREATE TRIGGER trg_quizzes_updated_at
  BEFORE UPDATE ON public.quizzes
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- ----------------------------------------------------------------------------
-- 6. ROW LEVEL SECURITY (RLS) POLICIES — STRICT USER ISOLATION
-- ----------------------------------------------------------------------------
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

DROP POLICY IF EXISTS "profiles_owner_all" ON public.profiles;
CREATE POLICY "profiles_owner_all" ON public.profiles
  FOR ALL TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "documents_owner_all" ON public.documents;
CREATE POLICY "documents_owner_all" ON public.documents
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "document_chunks_owner_all" ON public.document_chunks;
CREATE POLICY "document_chunks_owner_all" ON public.document_chunks
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "bookmarks_owner_all" ON public.bookmarks;
CREATE POLICY "bookmarks_owner_all" ON public.bookmarks
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "study_notes_owner_all" ON public.study_notes;
CREATE POLICY "study_notes_owner_all" ON public.study_notes
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "chat_messages_owner_all" ON public.chat_messages;
CREATE POLICY "chat_messages_owner_all" ON public.chat_messages
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "quizzes_owner_all" ON public.quizzes;
CREATE POLICY "quizzes_owner_all" ON public.quizzes
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "quiz_attempts_owner_all" ON public.quiz_attempts;
CREATE POLICY "quiz_attempts_owner_all" ON public.quiz_attempts
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "flashcards_owner_all" ON public.flashcards;
CREATE POLICY "flashcards_owner_all" ON public.flashcards
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "study_activities_owner_all" ON public.study_activities;
CREATE POLICY "study_activities_owner_all" ON public.study_activities
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "study_tasks_owner_all" ON public.study_tasks;
CREATE POLICY "study_tasks_owner_all" ON public.study_tasks
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- ----------------------------------------------------------------------------
-- 7. RAG VECTOR SEARCH, ATOMIC RE-INDEX & VECTOR CLEANUP RPC FUNCTIONS
-- ----------------------------------------------------------------------------

-- 7.1 Semantic chunk retrieval for a single authenticated user's PDF.
-- SECURITY INVOKER ensures Postgres RLS (`auth.uid()`) is always respected.
CREATE OR REPLACE FUNCTION public.match_document_chunks(
  p_document_id TEXT,
  p_query_embedding extensions.vector(768),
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
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_limit INTEGER := LEAST(GREATEST(COALESCE(p_match_count, 5), 1), 20);
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  -- Enable pgvector >= 0.8 iterative HNSW scan when available so filtered
  -- per-document queries never return fewer than v_limit matches.
  BEGIN
    PERFORM set_config('hnsw.iterative_scan', 'relaxed_order', true);
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;

  RETURN QUERY
  SELECT
    dc.document_id,
    dc.page_number,
    dc.page_end,
    dc.chunk_index,
    dc.content,
    GREATEST(
      0.0::DOUBLE PRECISION,
      LEAST(1.0::DOUBLE PRECISION, 1.0::DOUBLE PRECISION - (dc.embedding OPERATOR(extensions.<=>) p_query_embedding))
    ) AS similarity
  FROM public.document_chunks dc
  WHERE dc.user_id = v_uid
    AND dc.document_id = p_document_id
  ORDER BY dc.embedding OPERATOR(extensions.<=>) p_query_embedding ASC
  LIMIT v_limit;
END;
$$;

-- 7.2 Atomic replace_document_chunks RPC (preserves prior index on failure).
-- Deletes old chunks INSIDE the same atomic PL/pgSQL transaction AFTER validating
-- inputs, preventing uq_document_chunks_order (chunk_index) collisions when a
-- modified PDF changes chunk_uid while reusing chunk_index 0..N.
-- Any failure during INSERT rolls back the entire transaction cleanly.
CREATE OR REPLACE FUNCTION public.replace_document_chunks(
  p_document_id TEXT,
  p_filename TEXT,
  p_storage_path TEXT,
  p_content_hash TEXT,
  p_total_pages INTEGER,
  p_embedding_model TEXT,
  p_embedding_dimensions INTEGER,
  p_chunks JSONB
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_count INTEGER := 0;
  v_clean_storage_path TEXT;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  IF p_chunks IS NULL OR jsonb_typeof(p_chunks) <> 'array' OR jsonb_array_length(p_chunks) = 0 THEN
    RAISE EXCEPTION 'p_chunks must be a non-empty JSON array' USING ERRCODE = '22023';
  END IF;

  IF p_embedding_dimensions IS DISTINCT FROM 768 THEN
    RAISE EXCEPTION 'Expected 768 embedding dimensions, got %', p_embedding_dimensions USING ERRCODE = '22023';
  END IF;

  v_clean_storage_path := COALESCE(
    NULLIF(TRIM(p_storage_path), ''),
    v_uid::TEXT || '/' || p_document_id || '.pdf'
  );

  -- Enforce caller folder prefix early before touching tables
  IF v_clean_storage_path NOT LIKE (v_uid::TEXT || '/%') OR v_clean_storage_path LIKE '%..%' THEN
    RAISE EXCEPTION 'Invalid storage_path for caller' USING ERRCODE = '42501';
  END IF;

  -- Ensure parent document row exists and belongs to the caller
  INSERT INTO public.documents (
    id, user_id, title, storage_path, content_hash, total_pages,
    chunk_count, embedding_model, embedding_dimensions, indexed_at
  )
  VALUES (
    p_document_id,
    v_uid,
    COALESCE(NULLIF(TRIM(p_filename), ''), 'Document.pdf'),
    v_clean_storage_path,
    p_content_hash,
    GREATEST(COALESCE(p_total_pages, 1), 1),
    0,
    p_embedding_model,
    p_embedding_dimensions,
    NOW()
  )
  ON CONFLICT (user_id, id) DO UPDATE
    SET title = COALESCE(NULLIF(TRIM(EXCLUDED.title), ''), public.documents.title),
        storage_path = v_clean_storage_path,
        content_hash = EXCLUDED.content_hash,
        total_pages = EXCLUDED.total_pages,
        embedding_model = EXCLUDED.embedding_model,
        embedding_dimensions = EXCLUDED.embedding_dimensions,
        indexed_at = NOW();

  -- Replace existing chunks cleanly inside one transaction so hash changes on
  -- chunk_index never collide with uq_document_chunks_order, while any INSERT
  -- error rolls back the DELETE automatically.
  DELETE FROM public.document_chunks
  WHERE user_id = v_uid
    AND document_id = p_document_id;

  INSERT INTO public.document_chunks (
    chunk_uid, user_id, document_id, page_number, page_end, chunk_index, char_count, content, embedding
  )
  SELECT
    elem ->> 'chunk_uid',
    v_uid,
    p_document_id,
    (elem ->> 'page_number')::INTEGER,
    COALESCE((elem ->> 'page_end')::INTEGER, (elem ->> 'page_number')::INTEGER),
    (elem ->> 'chunk_index')::INTEGER,
    (elem ->> 'char_count')::INTEGER,
    elem ->> 'content',
    (elem ->> 'embedding')::extensions.vector(768)
  FROM jsonb_array_elements(p_chunks) AS elem;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  UPDATE public.documents
  SET chunk_count = v_count,
      indexed_at = NOW()
  WHERE user_id = v_uid
    AND id = p_document_id;

  RETURN v_count;
END;
$$;

-- 7.3 Delete vector index chunks for a document and clear index metadata cleanly
CREATE OR REPLACE FUNCTION public.delete_document_chunks(p_document_id TEXT)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_deleted INTEGER := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.document_chunks
  WHERE user_id = v_uid
    AND document_id = p_document_id;

  GET DIAGNOSTICS v_deleted = ROW_COUNT;

  UPDATE public.documents
  SET content_hash = NULL,
      chunk_count = 0,
      embedding_model = NULL,
      embedding_dimensions = NULL,
      indexed_at = NULL
  WHERE user_id = v_uid
    AND id = p_document_id;

  RETURN v_deleted;
END;
$$;

REVOKE ALL ON FUNCTION public.match_document_chunks(TEXT, extensions.vector, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.match_document_chunks(TEXT, extensions.vector, INTEGER) TO authenticated;

REVOKE ALL ON FUNCTION public.replace_document_chunks(TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, INTEGER, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.replace_document_chunks(TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, INTEGER, JSONB) TO authenticated;

REVOKE ALL ON FUNCTION public.delete_document_chunks(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_document_chunks(TEXT) TO authenticated;

-- ----------------------------------------------------------------------------
-- 8. PRIVATE PDF STORAGE BUCKET & OBJECT RLS POLICIES
-- ----------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'user-pdfs',
  'user-pdfs',
  FALSE,
  20971520, -- 20 MiB per file (matches backend MAX_UPLOAD_SIZE_MB=20; <= Supabase Free 50 MB limit)
  ARRAY['application/pdf']
)
ON CONFLICT (id) DO UPDATE
  SET public = FALSE,
      file_size_limit = EXCLUDED.file_size_limit,
      allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS "user_pdfs_select_own" ON storage.objects;
CREATE POLICY "user_pdfs_select_own" ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'user-pdfs'
    AND (storage.foldername(name))[1] = auth.uid()::TEXT
  );

DROP POLICY IF EXISTS "user_pdfs_insert_own" ON storage.objects;
CREATE POLICY "user_pdfs_insert_own" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'user-pdfs'
    AND (storage.foldername(name))[1] = auth.uid()::TEXT
  );

DROP POLICY IF EXISTS "user_pdfs_update_own" ON storage.objects;
CREATE POLICY "user_pdfs_update_own" ON storage.objects
  FOR UPDATE TO authenticated
  USING (
    bucket_id = 'user-pdfs'
    AND (storage.foldername(name))[1] = auth.uid()::TEXT
  )
  WITH CHECK (
    bucket_id = 'user-pdfs'
    AND (storage.foldername(name))[1] = auth.uid()::TEXT
  );

DROP POLICY IF EXISTS "user_pdfs_delete_own" ON storage.objects;
CREATE POLICY "user_pdfs_delete_own" ON storage.objects
  FOR DELETE TO authenticated
  USING (
    bucket_id = 'user-pdfs'
    AND (storage.foldername(name))[1] = auth.uid()::TEXT
  );
