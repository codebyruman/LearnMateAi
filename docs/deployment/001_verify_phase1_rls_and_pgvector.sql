-- ============================================================================
-- LearnMate AI — Phase 1 Non-Destructive Schema, RLS & pgvector Verification
-- Safe to run in Supabase SQL Editor AFTER 001_initial_learnmate_schema.sql.
-- Wrapped in BEGIN ... ROLLBACK so ZERO test records persist afterward.
--
-- Scope distinction:
-- - PART A inspects PostgreSQL catalog metadata (extensions, RLS flags, indexes,
--   policies, RPC privileges, and storage.buckets configuration).
-- - PART B exercises PostgreSQL RLS & pgvector RPC isolation using synthetic
--   rolled-back transactions and JWT claims (`request.jwt.claims`). It does NOT
--   exercise GoTrue password/OAuth issuance or Supabase Storage HTTP gateway calls
--   (those require live HTTP client tests once Phase 2/4 Auth is wired).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- PART A: Catalog Inspection (Read-Only)
-- ----------------------------------------------------------------------------

-- 1. Verify extensions (expect vector, pgcrypto in `extensions` schema)
SELECT extname, extversion, n.nspname AS schema_name
FROM pg_extension e
JOIN pg_namespace n ON n.oid = e.extnamespace
WHERE extname IN ('vector', 'pgcrypto');

-- 2. Verify all 11 tables exist and have RLS enabled (rowsecurity = true)
SELECT tablename, rowsecurity
FROM pg_tables
WHERE schemaname = 'public'
  AND tablename IN (
    'profiles', 'documents', 'document_chunks', 'bookmarks',
    'study_notes', 'chat_messages', 'quizzes', 'quiz_attempts',
    'flashcards', 'study_activities', 'study_tasks'
  )
ORDER BY tablename;

-- 3. Verify HNSW & composite indexes exist
SELECT tablename, indexname
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('documents', 'document_chunks', 'chat_messages', 'quiz_attempts', 'study_activities', 'study_tasks')
ORDER BY tablename, indexname;

-- 4. Verify private storage bucket configuration (public MUST be false)
SELECT id, name, public, file_size_limit, allowed_mime_types
FROM storage.buckets
WHERE id = 'user-pdfs';

-- 5. Verify storage policies exist on storage.objects
SELECT policyname, cmd, roles
FROM pg_policies
WHERE schemaname = 'storage' AND tablename = 'objects'
  AND policyname LIKE 'user_pdfs_%'
ORDER BY policyname;

-- ----------------------------------------------------------------------------
-- PART B: Transactional Multi-User RLS, Re-Index & pgvector Isolation Proof
-- (Creates 2 synthetic UUIDs inside a transaction, runs assertions, ROLLS BACK)
-- ----------------------------------------------------------------------------
BEGIN;

DO $$
DECLARE
  v_user_a CONSTANT UUID := '11111111-1111-4111-8111-111111111111';
  v_user_b CONSTANT UUID := '22222222-2222-4222-8222-222222222222';
  v_count INTEGER;
  v_sim DOUBLE PRECISION;
  v_vec_page1 TEXT := '[' || array_to_string(
    ARRAY(SELECT CASE WHEN i = 1 THEN '1.0' ELSE '0.0' END FROM generate_series(1, 768) AS s(i)),
    ','
  ) || ']';
  v_vec_page2 TEXT := '[' || array_to_string(
    ARRAY(SELECT CASE WHEN i = 2 THEN '1.0' ELSE '0.0' END FROM generate_series(1, 768) AS s(i)),
    ','
  ) || ']';
BEGIN
  -- Seed two synthetic auth.users rows strictly inside this rolled-back transaction
  INSERT INTO auth.users (id, instance_id, aud, role, email)
  VALUES
    (v_user_a, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'test_a@example.invalid'),
    (v_user_b, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'test_b@example.invalid')
  ON CONFLICT (id) DO NOTHING;

  -- Switch to PostgREST `authenticated` role with User A JWT claims
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_user_a::TEXT, 'role', 'authenticated')::TEXT, true);

  -- 1. User A indexes doc_alpha_1 (v1 hash)
  SELECT public.replace_document_chunks(
    'doc_alpha_1',
    'OS_Notes.pdf',
    v_user_a::TEXT || '/doc_alpha_1.pdf',
    'hash_v1_aaaa1111',
    2,
    'gemini-embedding-001',
    768,
    jsonb_build_array(
      jsonb_build_object(
        'chunk_uid', v_user_a::TEXT || ':doc_alpha_1:hash_v1:00000',
        'page_number', 1,
        'page_end', 1,
        'chunk_index', 0,
        'char_count', 34,
        'content', 'CPU scheduling and Round Robin.',
        'embedding', v_vec_page1
      )
    )
  ) INTO v_count;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'Expected 1 chunk on initial index, got %', v_count;
  END IF;

  -- 2. User A re-indexes doc_alpha_1 with updated PDF hash (tests chunk_index=0 replacement!)
  SELECT public.replace_document_chunks(
    'doc_alpha_1',
    'OS_Notes_Updated.pdf',
    v_user_a::TEXT || '/doc_alpha_1.pdf',
    'hash_v2_bbbb2222',
    2,
    'gemini-embedding-001',
    768,
    jsonb_build_array(
      jsonb_build_object(
        'chunk_uid', v_user_a::TEXT || ':doc_alpha_1:hash_v2:00000',
        'page_number', 2,
        'page_end', 2,
        'chunk_index', 0,
        'char_count', 28,
        'content', 'Virtual memory and TLB cache.',
        'embedding', v_vec_page2
      )
    )
  ) INTO v_count;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'Expected 1 chunk after re-index, got %', v_count;
  END IF;

  -- 3. Populate User A's secondary study tables
  INSERT INTO public.bookmarks (user_id, document_id, page_number) VALUES (v_user_a, 'doc_alpha_1', 2);
  INSERT INTO public.study_notes (id, user_id, document_id, title, content_markdown)
    VALUES ('note_1', v_user_a, 'doc_alpha_1', 'OS Notes', '## TLB Summary');
  INSERT INTO public.chat_messages (id, user_id, document_id, role, text)
    VALUES ('msg_1', v_user_a, 'doc_alpha_1', 'user', 'What is TLB?');
  INSERT INTO public.quizzes (user_id, document_id, questions)
    VALUES (v_user_a, 'doc_alpha_1', '[{"id":"q1"}]'::jsonb);
  INSERT INTO public.quiz_attempts (id, user_id, document_id, difficulty, score, total_questions)
    VALUES ('att_1', v_user_a, 'doc_alpha_1', 'medium', 4, 5);
  INSERT INTO public.flashcards (id, user_id, document_id, front, back)
    VALUES ('fc1', v_user_a, 'doc_alpha_1', 'TLB', 'Translation Lookaside Buffer');
  INSERT INTO public.study_activities (id, user_id, document_id, document_title, activity_type)
    VALUES ('act_1', v_user_a, 'doc_alpha_1', 'OS_Notes_Updated.pdf', 'chat');
  INSERT INTO public.study_tasks (id, user_id, document_id, title, due_date)
    VALUES ('task_1', v_user_a, 'doc_alpha_1', 'Revise Page 2', NOW());

  -- 4. Verify User A retrieves updated v2 chunk via match_document_chunks
  SELECT similarity INTO v_sim
  FROM public.match_document_chunks('doc_alpha_1', v_vec_page2::extensions.vector(768), 5)
  LIMIT 1;
  IF v_sim IS NULL OR v_sim < 0.99 THEN
    RAISE EXCEPTION 'User A similarity lookup failed: %', v_sim;
  END IF;

  -- 5. Verify storage_path traversal/foreign-prefix rejection for caller
  BEGIN
    INSERT INTO public.documents (id, user_id, title, storage_path)
    VALUES ('bad_path_doc', v_user_a, 'Evil.pdf', v_user_b::TEXT || '/secret.pdf');
    RAISE EXCEPTION 'SECURITY BREACH: Allowed cross-user storage_path on User A row!';
  EXCEPTION WHEN check_violation THEN
    NULL; -- Expected
  END;

  -- --------------------------------------------------------------------------
  -- Switch JWT claim to User B (`authenticated` role) and verify strict isolation
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_user_b::TEXT, 'role', 'authenticated')::TEXT, true);

  SELECT COUNT(*) INTO v_count FROM public.profiles WHERE id = v_user_a;
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A profile'; END IF;

  SELECT COUNT(*) INTO v_count FROM public.documents WHERE id = 'doc_alpha_1';
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A document'; END IF;

  SELECT COUNT(*) INTO v_count FROM public.document_chunks WHERE document_id = 'doc_alpha_1';
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A vector chunks'; END IF;

  SELECT COUNT(*) INTO v_count
  FROM public.match_document_chunks('doc_alpha_1', v_vec_page2::extensions.vector(768), 5);
  IF v_count <> 0 THEN RAISE EXCEPTION 'RPC RLS BREACH: User B vector search returned User A chunks'; END IF;

  SELECT COUNT(*) INTO v_count FROM public.bookmarks WHERE document_id = 'doc_alpha_1';
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A bookmarks'; END IF;

  SELECT COUNT(*) INTO v_count FROM public.study_notes WHERE document_id = 'doc_alpha_1';
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A study_notes'; END IF;

  SELECT COUNT(*) INTO v_count FROM public.chat_messages WHERE document_id = 'doc_alpha_1';
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A chat_messages'; END IF;

  SELECT COUNT(*) INTO v_count FROM public.quizzes WHERE document_id = 'doc_alpha_1';
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A quizzes'; END IF;

  SELECT COUNT(*) INTO v_count FROM public.quiz_attempts WHERE document_id = 'doc_alpha_1';
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A quiz_attempts'; END IF;

  SELECT COUNT(*) INTO v_count FROM public.flashcards WHERE document_id = 'doc_alpha_1';
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A flashcards'; END IF;

  SELECT COUNT(*) INTO v_count FROM public.study_activities WHERE document_id = 'doc_alpha_1';
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A study_activities'; END IF;

  SELECT COUNT(*) INTO v_count FROM public.study_tasks WHERE id = 'task_1';
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B read User A study_tasks'; END IF;

  -- Verify User B cannot spoof insert/update/delete on User A's records
  BEGIN
    INSERT INTO public.documents (id, user_id, title, storage_path)
    VALUES ('spoof_doc', v_user_a, 'Spoof.pdf', v_user_a::TEXT || '/spoof_doc.pdf');
    RAISE EXCEPTION 'RLS BREACH: User B inserted document owned by User A!';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL; -- Expected RLS WITH CHECK violation (42501)
  END;

  UPDATE public.documents SET title = 'Hacked' WHERE id = 'doc_alpha_1';
  GET DIAGNOSTICS v_count = ROW_COUNT;
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B updated User A document!'; END IF;

  DELETE FROM public.documents WHERE id = 'doc_alpha_1';
  GET DIAGNOSTICS v_count = ROW_COUNT;
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: User B deleted User A document!'; END IF;

  -- Verify User B delete_document_chunks on User A's document deletes 0 chunks
  SELECT public.delete_document_chunks('doc_alpha_1') INTO v_count;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'RPC RLS BREACH: User B delete_document_chunks affected % rows!', v_count;
  END IF;

  -- --------------------------------------------------------------------------
  -- Switch to `anon` role and verify public/unauthenticated denial
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE anon';
  PERFORM set_config('request.jwt.claims', '{}', true);

  SELECT COUNT(*) INTO v_count FROM public.documents;
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: anon role read % documents!', v_count; END IF;

  SELECT COUNT(*) INTO v_count FROM public.document_chunks;
  IF v_count <> 0 THEN RAISE EXCEPTION 'RLS BREACH: anon role read % chunks!', v_count; END IF;

  BEGIN
    PERFORM public.match_document_chunks('doc_alpha_1', v_vec_page2::extensions.vector(768), 5);
    RAISE EXCEPTION 'PRIVILEGE BREACH: anon executed match_document_chunks!';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL; -- Expected (42501)
  END;

  EXECUTE 'RESET ROLE';
  RAISE NOTICE 'SQL-LAYER PHASE 1 VERIFICATION PASSED (all 11 RLS tables, atomic re-index, pgvector search, and anon isolation verified; rolled back cleanly).';
END;
$$;

ROLLBACK;

-- Reached only when all preceding statements/assertions succeed without exception
-- (Supabase SQL Editor halts batch execution on the first uncaught error; use
--  `psql -v ON_ERROR_STOP=1` if executing from CLI).
SELECT
    'PASSED' AS verification_status,
    'All Phase 1 SQL-layer checks completed successfully' AS message;
