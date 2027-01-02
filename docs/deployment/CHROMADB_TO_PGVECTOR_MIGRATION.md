# LearnMate AI — ChromaDB to Supabase `pgvector` Migration Plan

> **Verdict:** **READY WITH CHANGES (Adapter Pattern Already Prepared)**  
> **Key Finding:** `backend/rag/vector_store.py` already defines an abstract base class `VectorStore` (`lines 25-60`) whose 5 abstract methods cleanly decouple `RagService` (`backend/rag/retrieval_service.py`) from ChromaDB internals!

---

## 1. Preserved Invariants Checklist

All calibrated Phase 2 / 2.1 / 3 / 4 behaviors MUST remain mathematically identical across the migration:

| Invariant | Current Implementation | Target `pgvector` Equivalent |
|---|---|---|
| Embedding model & dim | `gemini-embedding-001`, `output_dimensionality=768`, asymmetric `RETRIEVAL_DOCUMENT` / `RETRIEVAL_QUERY` | **Unchanged** (`backend/rag/embedding_service.py`, `VECTOR(768)`) |
| Similarity formula | Cosine distance `d` -> `similarity = max(0.0, min(1.0, 1.0 - d))` | `GREATEST(0.0, LEAST(1.0, 1.0 - (embedding <=> query)))` (`vector_cosine_ops`) |
| Retrieval thresholds | `DEFAULT_MIN_SIMILARITY = 0.52`, `DEFAULT_MIN_TOP_SIMILARITY = 0.56`, `DEFAULT_SCORE_MARGIN = 0.07` | **Unchanged** inside `RagService.ask_document` (`retrieval_service.py:21-24`) |
| Page chunking | `chunk_size=1800`, `chunk_overlap=250`, `MAX_INDEX_CHUNKS=1500`, `page_number`, `page_end` | **Unchanged** (`backend/rag/ingestion_service.py`) |
| Stratified long PDFs | `get_document_chunks()` ordered by `(page_number, chunk_index)` | `ORDER BY page_number ASC, chunk_index ASC` |
| Topic-to-page mapping | `RagService.resolve_topic_pages` (`top_k=4`, `min_similarity=0.52`, `margin=0.10`) | Calls `VectorStore.query_chunks()` — zero change in `retrieval_service.py` |
| Duplicate skip | Compare `content_hash`, `embedding_model`, `embedding_dimensions`, `chunk_count` | Same columns stored on `public.documents` |
| Safe re-indexing | Upsert new versioned chunks *before* deleting stale `old_ids` so Gemini/DB failure never wipes old index | Execute atomic PostgreSQL transaction RPC `replace_document_chunks(...)` |
| Cascading deletion | Remove all vectors matching `(user_id, document_id)` | Delete from `public.document_chunks` (and/or `public.documents` `ON DELETE CASCADE`) |

---

## 2. Exact `VectorStore` Contract Mapping (`backend/rag/vector_store.py`)

Current abstract contract in `backend/rag/vector_store.py`:
1. `get_document_status(document_id, user_id) -> dict`
2. `replace_document_chunks(chunks, embeddings, total_pages) -> int`
3. `query_chunks(document_id, user_id, query_embedding, top_k=5) -> list[dict]`
4. `get_document_chunks(document_id, user_id) -> list[dict]`
5. `delete_document(document_id, user_id) -> int`

### Recommended Adapter Design: `PgVectorStore(VectorStore)` via PostgREST + `httpx`
Instead of adding `chromadb` (554.97 MB bloated tree) OR heavy `supabase-py` / raw `psycopg3` TCP pooler management on Vercel, create `backend/rag/pgvector_store.py` (or inside `backend/rag/vector_store.py` behind a factory) using **`httpx`** (already installed `0.29.0`) calling Supabase PostgREST with the authenticated user's JWT:

| Method | Supabase PostgREST / SQL RPC Call | Notes |
|---|---|---|
| `get_document_status(doc_id, user_id)` | `GET /rest/v1/documents?id=eq.<doc_id>&select=id,title,content_hash,total_pages,chunk_count,embedding_model,embedding_dimensions,indexed_at` | Evaluates RLS `user_id = auth.uid()`. Returns `indexed=True` only when `chunk_count > 0` & `content_hash` present. |
| `replace_document_chunks(...)` | `POST /rest/v1/rpc/replace_document_chunks` | **Single atomic PL/pgSQL transaction:** verifies document ownership (`documents`), `DELETE FROM document_chunks WHERE user_id = auth.uid() AND document_id = p_doc_id AND chunk_uid <> ALL(p_uids)`, upserts chunk rows (`ON CONFLICT DO UPDATE`), and updates `documents` metadata (`content_hash`, `total_pages`, `chunk_count`, `embedding_model`, `embedding_dimensions`, `indexed_at`). If RPC fails, PostgreSQL rolls back completely—preserving stale chunks! |
| `query_chunks(...)` | `POST /rest/v1/rpc/match_document_chunks` | Passes `p_query_embedding` serialized as `"[0.0123,...]"` string + `p_document_id` + `p_match_count`. HNSW index serves top-`k` sorted by `<=>` cosine distance. |
| `get_document_chunks(...)` | `GET /rest/v1/document_chunks?document_id=eq.<doc_id>&order=page_number.asc,chunk_index.asc` | Feeds `RagService.build_stratified_context` without calling Gemini embeddings. |
| `delete_document(...)` | `DELETE /rest/v1/document_chunks?document_id=eq.<doc_id>` (`Prefer: return=representation`) + clear `content_hash`/`chunk_count` on `documents` (or document delete cascades) | Returns exact count of deleted chunk rows cleanly (`RagDeleteResponse.deleted_chunks`). |

> **Important Subtlety (Context Token / JWT Propagation):**  
> Currently `RagService` holds a singleton `_vector_store`. For multi-user RLS enforcement over PostgREST, each request passes the user's verified `access_token` (`user_jwt`) cleanly (e.g. via request-scoped `PgVectorStore(user_jwt=...)` OR explicit `user_jwt` parameter / `contextvars.ContextVar` read by `PgVectorStore` headers) so `RagService` never shares one user's token with another request!

---

## 3. Dependency & Bundle Impact

| Deployment Target | Vector Store Backend | `requirements.txt` Profile | Approximate Uncompressed Package Size |
|---|---|---|---|
| **Local Dev & Offline CI (`test_rag.py`)** | `ChromaVectorStore` (`VECTOR_BACKEND=chroma`) | Full dev `requirements-dev.txt` (includes `chromadb`) | 554.97 MB (local desktop/laptop only) |
| **Vercel Serverless Production** | `PgVectorStore` (`VECTOR_BACKEND=pgvector`) | Lean `requirements.txt` (drops `chromadb`) | **~145–165 MB** (`pymupdf` 104 MB + `google-genai` 20 MB + `fastapi`/`pydantic`/`httpx`/`pyjwt[crypto]`) — **well under Vercel's 500 MB cap** |

---

## 4. HNSW Index Accuracy & Similarity Equivalence Verification

1. ChromaDB's `hnsw:space: cosine` and PostgreSQL `pgvector` `<=>` (`vector_cosine_ops`) compute the exact same normalized `1 - cosine_similarity` metric for non-zero unit-length `gemini-embedding-001` vectors (`dim=768`).
2. **HNSW recall vs exact scan on small documents:** For `< 2,000` chunks (personal free-tier scale), HNSW with default `ef_search = 40` (`m = 16, ef_construction = 64`) achieves `~99%+` recall, and filtering by `(user_id, document_id)` in `WHERE` can use `pgvector 0.8+` iterative scan (`SET LOCAL hnsw.iterative_scan = 'relaxed_order';` inside `match_document_chunks`!) so a selective per-document filter never returns fewer than `top_k` results when the global index has chunks from other PDFs!
   - **CRITICAL PGVECTOR CATCH:** Without `hnsw.iterative_scan` (or a partial/B-tree fallback when a document has `< 500` chunks), filtering `WHERE document_id = X` *after* global HNSW `LIMIT 5` across 20 PDFs can return `0` matches from the target PDF!
   - **Recommended RPC Fix:** Use `hnsw.iterative_scan = 'relaxed_order'` (if Postgres runs pgvector >= 0.8.0) **OR** note that when querying a single `document_id` (usually `< 1,500` chunks per PDF), scanning that user/document's subset directly via `(user_id, document_id)` B-tree index (`< 2 ms` for 100–1,500 chunks!) has **100% exact cosine recall** without any HNSW post-filter drop-off! Let's verify pgvector version on Supabase provisioning (`SELECT extversion FROM pg_extension WHERE extname = 'vector';`) and keep B-tree + cosine sort as exact, zero-recall-loss primary/fallback!

---

## 5. Safe Migration, Verification & Rollback Strategy

1. **Zero Data Loss for Existing Local Users:** Because ChromaDB currently lives only in developer/emulator local folder `backend/data/chroma/` (containing PDFs derived from local device files), **no live production cloud vectors need offline ETL backfilling**. Upon upgrading the Flutter app and signing in, Flutter uploads existing local PDFs to Supabase Storage and invokes `/rag/documents/index` once per document (or lazily on opening Chat/Companion).
2. **Parity Gate Before Cutting Over:**
   - Run the existing 5-page calibration PDF (`RAG_PHASE_2_1_HARDENING_REPORT.md` test cases) against both `ChromaVectorStore` and `PgVectorStore` using identical `gemini-embedding-001` vectors.
   - Verify similarity scores match within `<= 0.0005` floating-point tolerance and all 10 calibration queries produce identical `grounded` decisions and cited pages.
3. **Rollback Plan:** Because `VectorStore` ABC remains intact (`VECTOR_BACKEND=pgvector|chroma`), keeping `ChromaVectorStore` untouched in the codebase lets local development continue immediately if Supabase experiences downtime or pauses, while production rollback on Vercel takes `< 30 seconds` via Vercel Instant Rollback to the prior deployment.
