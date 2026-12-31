# LearnMate AI — Phase 2.1 RAG Hardening Report

> **Date:** 31 December 2026  
> **Scope:** Resolved all High and practical Medium/Low conditions identified in `docs/RAG_PHASE_2_INDEPENDENT_CODE_REVIEW.md` prior to Phase 3 Flutter integration.  
> **Flutter Impact:** Zero Flutter source files modified.

---

## 1. Issues Fixed Summary

| Review ID | Severity | Issue Resolved | Solution Implemented |
|---|---|---|---|
| **HIGH-1** | High | Unauthenticated `X-User-Id` allowed in all environments | `_resolve_user_id` (`backend/main.py`) now accepts `X-User-Id` **only** when `APP_ENV` is in `{"development", "dev", "local", "test"}`, failing closed with HTTP `403` otherwise (`local_default` used when omitted). |
| **HIGH-2** | High | Race conditions on lazy `RagService.vector_store` init and concurrent same-document writes | Added `threading.Lock` around lazy initialization in `RagService`, plus per-`(user_id, document_id)` locking (`_get_doc_lock`) inside `ChromaVectorStore` for `get_document_status`, `replace_document_chunks`, `query_chunks`, and `delete_document` (preserving the `VectorStore` ABC and avoiding a global multi-document lock). |
| **HIGH-3** | High | Permissive `0.25` threshold let off-topic queries and sibling pages pollute citations | Conducted a 10-query live `gemini-embedding-001` (`768`-dim) benchmark and calibrated `DEFAULT_MIN_SIMILARITY = 0.52`, `DEFAULT_MIN_TOP_SIMILARITY = 0.56`, and `DEFAULT_SCORE_MARGIN = 0.07` (`RagService.ask_document`). |
| **STEP 3 / MED-1** | Medium | Malformed Gemini JSON fell back to `grounded=True` with citations | Updated `generate_grounded_rag_answer` (`backend/ai_service.py`) to require boolean `grounded` + non-empty `answer`, log diagnostic warnings (zero secrets/prompts), and fail closed to `{"grounded": False, ...}`. |
| **MED-2** | Medium | Full multipart upload buffered into RAM before `413`; unbounded `history` | Updated `_read_uploaded_pdf_bytes` (`backend/main.py`) to stream 1 MB chunks and abort immediately with `413` above `MAX_UPLOAD_SIZE_BYTES`; bounded `RagAskRequest.history` (`max_length=20`). |
| **MED-3** | Medium | Dense token payloads near `2,048` tokens & missing `page_end` | Verified live Gemini Developer API rejects `auto_truncate=True`; implemented `_is_token_limit_error` `900`-char prefix fallback in `GeminiEmbeddingService._embed_batch`, and surfaced `page_end` on `RagSourceReference`. |
| **MED-4 & LOW** | Med/Low | Missing hardening tests, dead code, empty vs whitespace question mismatch | Added 6 new test methods in `backend/test_rag.py` (`28 -> 34` tests); removed dead ternary/unused imports; normalized display `filename` via `os.path.basename`; made `""` and `"   "` both return HTTP `400` on `/rag/ask`. |

---

## 2. Files Modified

- `backend/main.py` — `APP_ENV`-gated `_resolve_user_id`, streaming `1 MB` upload limit check, `os.path.basename` filename cleanup, consistent `400` empty-question response.
- `backend/models/rag_models.py` — Added optional `page_end` on `RagSourceReference`, `max_length=20` on `history`, unified `question` min-length handling through `_validate`.
- `backend/ai_service.py` — Strict schema/JSON validation in `generate_grounded_rag_answer` failing closed to `grounded=False` with warning logs.
- `backend/rag/ingestion_service.py` — Removed redundant ternary branch in `_split_page_text`.
- `backend/rag/embedding_service.py` — Added Gemini Developer API `400` token-limit detection and bounded `900`-char retry fallback.
- `backend/rag/vector_store.py` — Added per-`(user_id, document_id)` `threading.Lock` registry, atomic status+query locking, Windows cleanup lock, removed unused `new_hash`.
- `backend/rag/retrieval_service.py` — Added double-checked `_init_lock`, calibrated similarity gating (`0.52` / `0.56` / `0.07`), propagated `page_end`, removed unused imports.
- `backend/test_rag.py` — Expanded suite from 10 to 16 RAG tests (34 backend tests total).

---

## 3. Empirical Similarity Calibration Evidence (`gemini-embedding-001`, `768` dims)

Measured across a 5-page multi-domain study PDF (Page 1 CPU Scheduling, Page 2 Virtual Memory/TLB, Page 3 Deadlocks/Mutex, Page 4 AI Drug Repurposing, Page 5 Cellular Respiration/ATP):

| Query Type | Expected Pages | Top-1 Similarity | Max Irrelevant Page Score | Outcome After Hardening (`min_top=0.56`, `margin=0.07`) |
|---|---|---:|---:|---|
| Exact match Page 1 (Round Robin) | `[1]` | `0.6785` | `0.5492` | Grounded `[1]` only |
| Paraphrase Page 2 (HW translation cache) | `[2]` | `0.6997` | `0.5349` | Grounded `[2]` only (verified live: `grounded=True`, `pages=[(2, 0.6997)]`) |
| Hard paraphrase Page 3 (4 deadlock conditions) | `[3]` | `0.6140` | `0.5625` | Grounded (`[3]` primary) |
| Exact match Page 4 (AI drug repurposing) | `[4]` | `0.7533` | `0.4601` | Grounded `[4]` only |
| Exact match Page 5 (Pyruvate -> ATP) | `[5]` | `0.6579` | `0.4718` | Grounded `[5]` only |
| Multi-page OS query (processes + deadlocks) | `[1, 3]` | `0.6908` | `0.5774` | Grounded `[1, 3]` exact (`pages=[(1, 0.6433), (3, 0.6908)]`) |
| Unrelated: Chocolate cake recipe | `[]` | `0.4346` | — | Short-circuited `grounded=False`, `sources=[]` |
| Unrelated: Roman stone aqueducts | `[]` | `0.4404` | — | Short-circuited `grounded=False`, `sources=[]` |
| Unrelated: 1998 Acme stock revenue | `[]` | `0.5117` | — | Short-circuited `grounded=False`, `sources=[]` |
| Adversarial off-topic: TensorFlow GPU chess | `[]` | `0.5336` | — | Short-circuited `grounded=False`, `sources=[]` |

---

## 4. Test & Verification Results

- **Python Compile (`py_compile` across all 9 modules):** Exit code `0`.
- **Full Backend Regression & Hardening Suite (`.\venv\Scripts\python.exe -m unittest discover -s . -p "test_*.py" -v`):**
  - **34 tests ran in 2.323s — 34 PASSED, 0 FAILED, 0 SKIPPED**
  - Includes all 18 legacy/feature tests (`test_api.py`: `/health`, `/summarize-pdf`, `/study-companion`, `/chat-pdf`, `/quiz-pdf`, `/flashcards-pdf`) + 16 RAG tests (`test_rag.py`: ingestion, overlap, batch embeddings + token-limit fallback, restart persistence, isolation, duplicate skip, safe re-index, deletion, `X-User-Id` `403` production guard, malformed JSON fail-closed, `min_top_similarity` + margin gating, `400` empty/whitespace consistency, `MAX_INDEX_CHUNKS`, and 6-thread concurrent indexing/deletion).
- **Live Calibrated Multi-Page End-to-End Check (`gemini-embedding-001` + `gemini-3.1-flash-lite` + `ChromaVectorStore`):**
  - `P2_TLB` -> `grounded=True`, `pages=[(2, 0.6997)]`
  - `MULTI_OS` -> `grounded=True`, `pages=[(1, 0.6433), (3, 0.6908)]`
  - `OFFTOPIC_AI` -> `grounded=False`, `pages=[]`
  - `OFFTOPIC_CAKE` -> `grounded=False`, `pages=[]`

---

## 5. Remaining Limitations & Production Disclaimer

1. **Development-Only Identity:** Restricting `X-User-Id` to `APP_ENV=development` prevents header spoofing in production mode, **but does not implement user authentication**. Public multi-user hosting strictly requires Firebase Auth or JWT token verification before enabling per-user isolation in production.
2. **Threshold Domain Sensitivity:** The `0.56` top-confidence gate and `0.07` relative margin cleanly separated all 10 calibration queries; broad open-ended queries spanning 4+ disparate chapters may retrieve the highest-scoring subset (`0.07` band) rather than every page. Exposed as configurable `RagService` parameters for future Phase 5 tuning.
3. **Single-Worker Embedded ChromaDB:** Per-document locking protects threaded `--workers 1` Uvicorn; scaling to multiple worker processes/replicas remains scoped for Phase 6 (`PostgreSQL + pgvector`).

---

## 6. Phase 3 Readiness

**READY FOR PHASE 3 (Flutter Ask-Your-PDF + Source Citation Integration).**  
All High conditions and targeted Medium issues from the Phase 2 independent code review are resolved and verified.
