# LearnMate AI — Phase 2 RAG Backend Implementation

> **Status:** Implemented & Verified (Phase 2 Backend Only — Flutter unchanged)  
> **Python Runtime:** `3.14.10` (`backend/venv`)

---

## 1. Summary of Backend Changes

Phase 2 upgrades the LearnMate AI FastAPI backend from a stateless single-request PDF processor into a persistent, retrieval-grounded RAG engine while preserving every existing endpoint (`/`, `/health`, `/summarize-pdf`, `/study-companion`, `/chat-pdf`, `/quiz-pdf`, `/flashcards-pdf`).

### Gemini Reliability Fixes Included
1. **Timeout & Socket Hygiene (`backend/ai_service.py`):** Configured `types.HttpOptions(timeout=60000, client_args={"limits": httpx.Limits(max_keepalive_connections=0)})` on `genai.Client` so long-lived Uvicorn processes never hang on stale pooled sockets after idle gaps.
2. **Transient Backoff & Rate-Limit Mapping (`backend/ai_service.py`):** Added `retry_gemini_call()` (shared by both text generation and embedding calls) with 2 bounded retries on `429`/`500`/`502`/`503`/`504` and transport timeouts, plus `GeminiRateLimitError` mapped to HTTP `429` in `main.py`.
3. **Non-Blocking Event Loop (`backend/main.py`):** Offloaded `summarize_pdf`, `chat_pdf`, `quiz_pdf`, `flashcards_pdf`, and all 4 new `/rag/*` routes onto worker threads via `asyncio.to_thread(...)`, matching `study_companion`.
4. **Upload Size Guard (`backend/main.py`):** Enforced `MAX_UPLOAD_SIZE_MB` (default `20` MB from `.env`) returning HTTP `413` on oversized uploads.

---

## 2. Files Created & Modified

### Modified Files
| File | Responsibility & Changes |
|---|---|
| `backend/.gitignore` | Added `data/` to prevent local ChromaDB storage files from entering Git. |
| `backend/requirements.txt` | Added `chromadb>=1.5.0` and `httpx>=0.27.0`. |
| `backend/pdf_service.py` | Kept `extract_pdf_text()` intact; added `extract_pdf_pages()` returning normalized 1-indexed per-page records, `total_pages`, and SHA-256 `content_hash`. |
| `backend/ai_service.py` | Added `HttpOptions` timeout/socket config, `GeminiRateLimitError`, `retry_gemini_call()`, `format_chat_history()`, and `generate_grounded_rag_answer()`. |
| `backend/main.py` | Wired `RagService`, added `/rag/documents/index`, `/rag/documents/{document_id}/status`, `/rag/ask`, `/rag/documents/{document_id}`, `asyncio.to_thread(...)`, `413` upload guard, and `429`/`503` error handling. |

### Created Files
| File | Responsibility |
|---|---|
| `backend/models/__init__.py` | Package marker for Pydantic models. |
| `backend/models/rag_models.py` | Typed Pydantic contracts (`RagSourceReference`, `RagIndexResponse`, `RagDocumentStatusResponse`, `ChatHistoryItem`, `RagAskRequest`, `RagRetrievalStats`, `RagAskResponse`, `RagDeleteResponse`). |
| `backend/rag/__init__.py` | Package marker for RAG services. |
| `backend/rag/ingestion_service.py` | Page-preserving chunker (`chunk_size=1800`, `chunk_overlap=250`, `max_chunks=1500`), skips empty chunks, generates deterministic chunk IDs (`user_id:document_id:hash12:chunkIdx`). |
| `backend/rag/embedding_service.py` | `GeminiEmbeddingService` wrapping `gemini-embedding-001` (`output_dimensionality=768`, batched `RETRIEVAL_DOCUMENT`, `RETRIEVAL_QUERY`, dimension validation, shared retry). |
| `backend/rag/vector_store.py` | `VectorStore` ABC + `ChromaVectorStore` (`PersistentClient`, `hnsw:space=cosine`, `$and` `[user_id, document_id]` isolation, hash deduplication, embed-before-delete safe replacement, deletion, `close()`). |
| `backend/rag/retrieval_service.py` | `RagService` orchestrating indexing, duplicate hash cache skip, similarity thresholding (`DEFAULT_MIN_SIMILARITY = 0.25`), context budgeting (`12,000` chars), grounded generation, and deletion. |
| `backend/test_rag.py` | Comprehensive 10-test suite for extraction, chunking, embedding retries, restart persistence, isolation, duplicate prevention, safe re-index, deletion, and `/rag/*` endpoints. |

---

## 3. Dependencies Added

- `chromadb>=1.5.0` (installed `chromadb-1.5.9-cp39-abi3-win_amd64.whl` + transitive runtime packages — verified prebuilt Python `3.14` Windows wheels available, zero source builds or Python downgrades required).
- `httpx>=0.27.0` (already resolved to `0.29.0`; explicitly used in `ai_service.py` for `httpx.Limits` and transport exception handling).

---

## 4. Known Limitations & Remaining Risks

1. **Single-Process Local Locking on Windows:** `ChromaDB PersistentClient` holds an embedded SQLite/HNSW lock inside the Uvicorn worker process (`--workers 1`). Horizontal multi-worker deployments should switch `VectorStore` to Chroma Client/Server mode or PostgreSQL + `pgvector` in Phase 6.
2. **Scanned / Image-Only PDFs:** Remain rejected with HTTP `422` (`No extractable text found. This PDF may contain scanned images.`) until optional OCR is added.
3. **Header Identity in Local Dev:** `X-User-Id` defaults to `"local_default"`. In Phase 6 production, `user_id` must come strictly from verified JWT/Firebase Auth middleware rather than client headers.
4. **Similarity Threshold Calibration:** `DEFAULT_MIN_SIMILARITY = 0.25` was verified against live academic test PDFs (`0.61–0.86` for matches) and may be tuned in Phase 5 with larger student datasets.
