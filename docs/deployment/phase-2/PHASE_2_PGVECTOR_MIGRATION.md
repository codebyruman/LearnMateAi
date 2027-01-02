# LearnMate AI — Phase 2 ChromaDB to `pgvector` Adapter Migration Plan

> **Ponytail Advantage:** `backend/rag/vector_store.py` ALREADY defines the abstract `VectorStore` interface (`lines 25-60`) with the exact 5 methods consumed by `RagService` (`backend/rag/retrieval_service.py`). Migration stays cleanly encapsulated inside one new adapter (`backend/rag/pgvector_store.py`) + a configuration factory (`VECTOR_BACKEND=chroma|pgvector`).

---

## 1. Exact Contract Comparison (`VectorStore` ABC -> Supabase PostgREST + Phase 1 RPCs)

Verified directly against `backend/rag/vector_store.py` and `docs/deployment/001_initial_learnmate_schema.sql`:

| `VectorStore` ABC Method | Current `ChromaVectorStore` Return / Behavior | Planned `PgVectorStore` Implementation (via `httpx` + Caller JWT) |
|---|---|---|
| `get_document_status(document_id, user_id)` | Returns `{document_id, indexed, filename, content_hash, total_pages, chunk_count, embedding_model, embedding_dimensions, compatible, indexed_at}`. Returns `indexed: False` when empty. | `GET /rest/v1/documents?id=eq.{document_id}&select=id,title,content_hash,total_pages,chunk_count,embedding_model,embedding_dimensions,indexed_at` (RLS filters `user_id = auth.uid()`). Marks `indexed = bool(row and row["chunk_count"] > 0 and row["content_hash"])` and `compatible = (stored_model == self.embedding_model and stored_dim == self.embedding_dimensions)`. Maps `title` -> `filename`. |
| `replace_document_chunks(chunks, embeddings, total_pages)` | Validates non-empty equal lengths, upserts versioned chunks, deletes stale IDs, returns `int` chunk count. | `POST /rest/v1/rpc/replace_document_chunks` sending `{p_document_id, p_filename, p_storage_path, p_content_hash, p_total_pages, p_embedding_model, p_embedding_dimensions, p_chunks}` where each chunk maps `chunk_id -> chunk_uid`, `text -> content`, `embedding -> "[f1,f2,...,f768]"`. Note: atomic transaction in Phase 1 SQL prevents partial corruption & `chunk_index` collision! |
| `query_chunks(document_id, user_id, query_embedding, top_k=5)` | Returns `list[dict]` sorted descending: `{document_id, page_number, page_end, chunk_index, text, similarity}`. | Check status first (return `[]` if not indexed, preserving parity with Chroma lines 229-231). Call `POST /rest/v1/rpc/match_document_chunks` with `{p_document_id, p_query_embedding: "[...]", p_match_count: top_k}`. Map returned `content -> text` and `round(float(similarity), 4)`. |
| `get_document_chunks(document_id, user_id)` | Returns all chunks ordered by `(page_number, chunk_index)` with `{document_id, page_number, page_end, chunk_index, text}`. | `GET /rest/v1/document_chunks?document_id=eq.{document_id}&select=document_id,page_number,page_end,chunk_index,content&order=page_number.asc,chunk_index.asc`. Maps `content -> text`. *(Note: PostgREST default `max-rows` cap check! Supabase defaults to `1000` rows per GET unless paginated with `Range` header; since `MAX_INDEX_CHUNKS = 1500`, `PgVectorStore.get_document_chunks` MUST paginate cleanly in 1,000-row `Range` slices when a PDF has 1,001–1,500 chunks!)* |
| `delete_document(document_id, user_id)` | Deletes all vectors matching `(user_id, document_id)` and returns `int` deleted count. | `POST /rest/v1/rpc/delete_document_chunks` with `{p_document_id: document_id}`. Returns integer deleted chunk count and atomically clears `documents` index metadata. |

> **Verified Subtle Edge Case Caught During Inspection (`1,000`-row PostgREST Limit):**  
> `backend/rag/ingestion_service.py:10` sets `MAX_INDEX_CHUNKS = 1500`, while Supabase PostgREST caps unpaginated `GET /rest/v1/...` responses at `1000` rows by default! Adding a simple `Range: 0-999`, `1000-1499` loop in `PgVectorStore.get_document_chunks` guarantees long-document stratified sampling (`Phase 4`) never silently drops the last 500 chunks!

---

## 2. Preserving Storage Path Across Existing `RagService.index_document` Signature

Notice `replace_document_chunks` SQL RPC expects `p_storage_path` (`CONSTRAINT chk_documents_storage_path`), while `VectorStore.replace_document_chunks(chunks, embeddings, total_pages)` doesn't explicitly take `storage_path`:
- **Clean Ponytail Solution:** Carry an optional request-scoped `ContextVar` (`current_storage_path`, defaulting to `None`, which Phase 1 SQL RPC cleanly falls back to `f"{v_uid}/{p_document_id}.pdf"` when `storage_path` is omitted/blank!). When fast-path multipart upload runs, `f"{user_id}/{document_id}.pdf"` satisfies `chk_documents_storage_path`; when Storage path upload runs, the exact `storage_path` is recorded! Zero breakage to `VectorStore` ABC or `test_rag.py`!

---

## 3. Dependency Footprint & Safe Cutover Sequence

- **Why keep `VECTOR_BACKEND=chroma` during Phase 2 development?**
  1. All 35 existing tests (`test_api.py` + `test_rag.py`) run offline with `TempDirectory` + `ChromaVectorStore`.
  2. Allows side-by-side calibration comparison between `ChromaVectorStore` and `PgVectorStore` using identical PDFs and `gemini-embedding-001` vectors before any cutover.
- **Cutover Gate to Remove `chromadb` from Vercel `requirements.txt`:**
  1. All unit tests (`mocked httpx` for `PgVectorStore`) pass.
  2. Live benchmark against `learnmate-ai-app` confirms similarity scores match `ChromaVectorStore` within `<= 0.001` across all 10 calibration queries (`min_similarity=0.52`, `min_top_similarity=0.56`, `score_margin=0.07`).
  3. Only then move `chromadb>=1.5.0` from production `backend/requirements.txt` into `backend/requirements-dev.txt` (reducing Vercel bundle size from `554.97 MB` to `~145–165 MB`).
- **Zero Unnecessary Drivers:** By using `httpx` (already installed `0.29.0`) over Supabase HTTPS PostgREST instead of adding `psycopg[binary]` (`+~35 MB`) or `supabase` SDK (`+extra dependencies`), serverless cold starts stay fast and PgBouncer connection limits cannot be exhausted.
