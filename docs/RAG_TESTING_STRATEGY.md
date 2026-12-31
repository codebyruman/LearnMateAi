# LearnMate AI — RAG Testing Strategy & Production Readiness Matrix

> **Phase:** 1 (Testing Plan Only — Aligns with existing `backend/test_api.py` and `mobile/test/`)

---

## 1. Testing Architecture Overview

Follow LearnMate AI's existing fast, deterministic test conventions:
- **Backend (`backend/`):** Python `unittest` + `fastapi.testclient.TestClient` (currently 18 tests in `backend/test_api.py`), mocking Gemini network calls (`embed_content`, `_call_gemini`) for CI/offline speed, paired with an isolated ephemeral ChromaDB temp directory (`tempfile.TemporaryDirectory`) for real vector-store behavior tests.
- **Flutter (`mobile/test/`):** `flutter test` widget and service tests using dependency-injected callbacks (`PdfQuestionAsker`, custom `http.MockClient`, fake `SavedDocument` fixtures) matching existing tests in `quiz_pdf_test.dart` and `flashcards_pdf_test.dart`.
- **Emulator Integration Smoke:** Real Android emulator (`10.0.2.2:8000`) -> local FastAPI + live Gemini `gemini-embedding-001` & `gemini-3.1-flash-lite` -> tap citation -> `PdfPreviewScreen`.

---

## 2. Core Test Matrix (15 Required Scenarios)

| # | Area | What to Test | Expected Proof / Assertion |
|---|---|---|---|
| 1 | **PDF Ingestion** | Multi-page PDF parsed via `extract_pdf_pages()` | Exact 1-indexed `page_number` per page, whitespace cleaned, SHA-256 `content_hash` stable |
| 2 | **Chunking** | Page boundaries, overlap, oversized single-page text, tiny PDFs | Every chunk `<= max_chars`, preserves `page_number` & `page_end`, overlap matches tail/head tolerance, no empty chunks |
| 3 | **Embedding Generation** | `gemini-embedding-001` wrapper batching + task types | Indexing passes `task_type="RETRIEVAL_DOCUMENT"` & `output_dimensionality=768`; query passes `task_type="RETRIEVAL_QUERY"`; batches stay within token/item budget |
| 4 | **Vector Storage** | Upsert + query + metadata integrity in temp ChromaDB | Returned records contain `document_id`, `user_id`, `page_number`, `chunk_index`, `content_hash` |
| 5 | **Semantic Retrieval** | Paraphrased question vs keyword-mismatch wording | Expected relevant chunk ranks in `top_k` with similarity above threshold |
| 6 | **Document Isolation** | Two distinct documents (`docA`, `docB`) sharing similar vocabulary + cross-user filter (`user1`, `user2`) | Querying `docA` returns **zero** chunks from `docB`; querying `user2` for `docA` returns `0` hits / `404` |
| 7 | **Page References** | End-to-end citation mapping on a 10+ page PDF | Response `sources` contains exact `page_number` matching the retrieved chunk; Flutter parses `RagSourceReference` cleanly |
| 8 | **Duplicate Uploads** | Indexing identical PDF bytes twice for same `document_id` | 2nd call returns `already_indexed: true`, `status: "cached"`, and `embed_content` call count == 0 |
| 9 | **Re-indexing / Updates** | Indexing new PDF content under existing `document_id` (or `force_reindex=true`) | Old chunks completely replaced; failed embedding leaves old chunks intact |
| 10 | **Document Deletion** | `DELETE /rag/documents/{doc_id}` + `DocumentStorageService.deleteDocument()` | `deleted_chunks > 0`, subsequent `/status` shows `indexed: false`, `/ask` returns `404`, offline delete queues retry cleanly |
| 11 | **Backend Restart Persistence** | Index in `VectorStore` instance 1 -> close -> instantiate new `VectorStore` pointing at same path | `/status` reports `indexed: true` and `/ask` retrieves chunks without re-indexing |
| 12 | **Gemini API Failures & Rate Limits** | Mocked `429 RESOURCE_EXHAUSTED`, timeout, malformed output | Mapped cleanly to `429` / `502` JSON `detail` without crashing FastAPI or leaking API keys |
| 13 | **Invalid & Empty PDFs** | `.txt` upload, 0-byte PDF, corrupt bytes, scanned image-only PDF | Rejected with `400` (file type/empty) or `422` (`No extractable text found...`), zero vectors written |
| 14 | **Large PDFs** | 80–120+ page synthetic PDF | Batch embedding completes without token overflow (`2,048` token limit respected per chunk); oversized files rejected with `413` |
| 15 | **Retrieval Quality & Unsupported Questions** | Out-of-scope question (`"What is the capital of Mars?"`) on indexed study PDF | Low similarity triggers honest gap response (`grounded: false`, `sources: []`, refusal phrasing — zero hallucinated citations) |

---

## 3. Flutter Widget & Service Tests (`mobile/test/`)

1. **`ChatMessage` serialization compatibility:** Verify legacy JSON without `'sources'` still loads (`sources == []`), and new JSON round-trips `sources` (`pageNumber`, `excerpt`).
2. **`AiChatService` / `RagService` unit tests (`MockClient`):**
   - `/ask` `200` parses `answer`, `grounded`, and `sources`.
   - `/ask` `404` triggers automatic `/rag/documents/index` multipart upload and seamless retry of `/ask`.
   - `/delete` failure queues `pending_rag_deletes` cleanly without throwing out of `deleteDocument`.
3. **`ChatPdfScreen` widget tests:**
   - Displays `"Grounded in PDF"` / source page pills (`Page 4`) beneath AI answers.
   - Tapping a source page pill triggers navigation callback to `PdfPreviewScreen(initialPage: 4)`.
   - Error banner + Retry still work cleanly for network timeouts.

---

## 4. Initial Portfolio Scope vs. Future Production Requirements

Keeping the phased boundary explicit prevents over-engineering during initial implementation (`/ponytail`):

| Requirement | **Initial RAG Release (Phase 2–5: Local / Portfolio)** | **Production Hardening (Phase 6: Public Cloud)** |
|---|---|---|
| **Authentication & Ownership** | Single local `user_id = "local_default"` metadata field already wired into every vector filter | Firebase Auth / JWT bearer verification on every FastAPI route; derive `user_id` exclusively from verified token `sub` |
| **Vector & Relational Storage** | Local disk `ChromaDB PersistentClient` (`backend/data/chroma/`) + Flutter `SharedPreferences` | Managed **PostgreSQL + `pgvector`** (multi-replica safe, relational joins across `users`, `documents`, `chunks`) |
| **Transport & CORS** | HTTP LAN/emulator (`10.0.2.2:8000`) | Mandatory HTTPS / TLS termination; strict `ALLOWED_ORIGINS` allowlist instead of `*` |
| **PDF Storage** | App-local storage on Android device (`learnmate_pdfs/`) | Encrypted cloud object storage (S3 / GCS / Supabase Storage) with signed URLs |
| **Rate Limiting & Abuse Guard** | Basic `MAX_UPLOAD_SIZE_MB` upload guard + Gemini retry backoff | Per-user IP/token rate limiting (Redis / API Gateway) + per-user daily embedding token quotas |
| **Background Jobs** | `asyncio.to_thread()` inside FastAPI (`200` for typical study PDFs) | Task queue (`Celery` / `ARQ` / `Cloud Tasks`) returning `202` + status polling for `100+` MB textbooks |
| **OCR for Scanned PDFs** | Clear `422` message for image-only PDFs | Optional multimodal page transcription fallback via Gemini when extracted text is empty |
| **Observability** | Structured console request/latency logs (zero secrets logged) | Centralized telemetry (latency, retrieval hit rate, empty-citation rate, token cost per user, Sentry alerts) |
