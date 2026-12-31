# LearnMate AI — Phase 2 RAG API Testing & Verification Report

> **Verified Date:** 31 December 2026  
> **Runtime Verified:** Python `3.14.10`, `chromadb==1.5.9`, `google-genai==3.9.0`, `pymupdf==2.2`

---

## 1. Automated Unit & Integration Test Suite (`test_api.py` + `test_rag.py`)

Command executed in `backend/`:

```powershell
.\venv\Scripts\python.exe -m unittest discover -s . -p "test_*.py" -v
```

### Observed Result: **28 tests ran in 2.144s — 28 PASSED, 0 FAILED, 0 SKIPPED**

#### Coverage Breakdown
- **Existing Regression Suite (`test_api.py`, 18 tests — ALL PASS):**
  - `/health`, `/summarize-pdf`, `/study-companion`, `/chat-pdf`, `/quiz-pdf` (`1–50` + validation), `/flashcards-pdf` (`1–50` + validation), `split_into_page_chunks()`.
- **New RAG Pipeline & Endpoint Suite (`test_rag.py`, 10 tests — ALL PASS):**
  1. `test_pdf_extraction_preserves_page_numbers_and_rejects_empty` — Multi-page PyMuPDF extraction preserves 1-indexed `page_number`; rejects blank/corrupt PDFs with `ValueError`.
  2. `test_chunking_with_overlap_and_page_provenance` — Splits long pages along boundaries with configurable overlap, preserves `page_number`, excludes empty chunks.
  3. `test_embedding_service_batches_aligns_tasks_and_retries_transient` — Batches document chunks (`RETRIEVAL_DOCUMENT`), embeds queries (`RETRIEVAL_QUERY`), validates `768` dimensions, retries transient timeout errors.
  4. `test_persistent_storage_across_restart_and_document_isolation` — Persists to disk via `ChromaVectorStore`, closes & reloads a fresh instance, verifies strict isolation between two documents (`doc_os` vs `doc_bio`) and two users (`student_1` vs `student_2`).
  5. `test_duplicate_upload_skips_reembedding_and_reindex_replaces_stale` — Identical `content_hash` returns `status="cached"` with 0 extra embedding calls; failed re-index keeps previous valid vectors intact; valid re-index replaces stale chunks cleanly.
  6. `test_unsupported_question_returns_honest_ungrounded_response` — Unrelated questions below similarity floor return `grounded=False`, `sources=[]`, and an honest refusal.
  7. `test_delete_removes_vectors_cleanly` — Deletes all chunks and verifies idempotent second `delete_document`.
  8. `test_rag_api_full_lifecycle_and_validation` — Full FastAPI `TestClient` lifecycle (`400` bad ID, `404` ask before index, `400` non-PDF, `422` scanned PDF, `200` index, `200` status, `200` ask with `page_number` citations, `200` delete).
  9. `test_rag_api_handles_rate_limit_and_oversized_upload` — Verifies HTTP `429` mapping for `GeminiRateLimitError` and HTTP `413` for oversized uploads.
  10. `test_ai_service_retry_maps_rate_limit_without_crashing` — Verifies `retry_gemini_call` handles `429 RESOURCE_EXHAUSTED` cleanly.

---

## 2. Live Uvicorn + Gemini + ChromaDB Restart Smoke Verification

Executed against a real Uvicorn server (`127.0.0.1:8011`) backed by live `gemini-embedding-001` (`768` dims), `gemini-3.1-flash-lite`, and a temporary `CHROMA_PERSIST_DIR`:

| Step | Request / Check | Observed HTTP & Payload Result |
|---|---|---|
| 1 | `GET /health` | `200` `{"status": "healthy"}` |
| 2 | `POST /quiz-pdf` (`num_questions=1`, existing route) | `200` `generated_count=1` |
| 3 | `POST /rag/documents/index` (`os.pdf`, 2 pages) | `200` `status="indexed"`, `total_pages=2`, `chunk_count=2`, `embedding_model="gemini-embedding-001"`, `embedding_dimensions=768` |
| 4 | `GET /rag/documents/live_doc_1/status` | `200` `indexed=true`, `compatible=true` |
| 5 | `POST /rag/ask` ("virtual memory and TLB") | `200` `grounded=true`, `sources=[(1, 0.6127), (2, 0.8585)]` |
| 6 | `POST /rag/ask` ("chocolate cake") | `200` `grounded=false`, `sources=[]` |
| 7 | *Kill & Restart Uvicorn process* -> `GET .../status` | `200` `indexed=true`, `chunk_count=2` |
| 8 | Re-upload duplicate `os.pdf` | `200` `status="cached"`, `already_indexed=true` |
| 9 | `POST /rag/ask` ("CPU scheduling algorithms") post-restart | `200` `grounded=true`, `pages=[1, 2]` |
| 10 | `DELETE /rag/documents/live_doc_1` | `200` `deleted_chunks=2` |
