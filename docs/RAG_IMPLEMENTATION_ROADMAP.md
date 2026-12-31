# LearnMate AI — RAG Implementation Roadmap

> **Phase:** 1 Approved Plan Proposal (Awaiting User Approval Before Phase 2 Code Changes)

---

## 1. Guiding Constraints

1. **Zero regressions:** Existing endpoints (`/summarize-pdf`, `/study-companion`, `/chat-pdf`, `/quiz-pdf`, `/flashcards-pdf`) and all existing `SharedPreferences` records remain intact.
2. **Reuse first (`/ponytail`):** Extend `pdf_service.py`, `ai_service.py`, `ChatPdfScreen`, `AiChatService`, `PdfPreviewScreen`, and `DocumentStorageService` rather than building parallel screens or duplicate HTTP services.
3. **Reliability baseline (`/gravitas`):** Before adding RAG load, fix the `genai.Client` idle keepalive hang (`HttpOptions` timeout) and wrap blocking Gemini endpoints in `asyncio.to_thread(...)` so FastAPI never freezes under concurrent mobile calls.

---

## 2. Step-by-Step Implementation Roadmap

### Phase 2 — Environment Verification & Backend RAG Core (`backend/`)
- **Gate 2.0 (Environment Check):**
  - Check `chromadb` wheel installation on the active Python `3.14.10` `backend/venv` (`pip install --dry-run chromadb`).
  - If Python 3.14 lacks binary wheels (`chroma-hnswlib`/dependencies), switch `backend/venv` to Python `3.12`/`3.13` **or** activate the `VectorStore` SQLite+NumPy local fallback behind the same interface so development is unblocked.
  - Add `backend/data/` to `backend/.gitignore` so local vector DB files are never committed to GitHub.
- **Step 2.1 — Ingestion & Chunking:**
  - Extend `backend/pdf_service.py` with `extract_pdf_pages(pdf_bytes) -> list[dict]` preserving 1-indexed `page_number`.
  - Create `backend/rag/ingestion_service.py`: SHA-256 `content_hash`, page-boundary-aware chunker (`~1,800` chars, `250` char overlap, metadata tracking `document_id`, `user_id`, `filename`, `page_number`, `page_end`, `chunk_index`).
- **Step 2.2 — Gemini Embedding Service:**
  - Create `backend/rag/embedding_service.py` reusing `ai_service`'s initialized `google-genai` client configuration.
  - Implement batched `embed_documents(texts, title=...)` (`gemini-embedding-001`, `task_type="RETRIEVAL_DOCUMENT"`, `output_dimensionality=768`) and `embed_query(question)` (`task_type="RETRIEVAL_QUERY"`, `output_dimensionality=768`) with bounded `429` backoff.
- **Step 2.3 — Vector Store Adapter:**
  - Create `backend/rag/vector_store.py` encapsulating `PersistentClient(path=...)`, collection management (`learnmate_chunks_gemini_001_768`), hash deduplication check, atomic re-index replacement, composite `user_id` + `document_id` filtering, and deletion.
- **Step 2.4 — Retrieval & Grounded Generation:**
  - Create `backend/rag/retrieval_service.py` + `backend/models/rag_models.py`.
  - Implement top-k semantic search, similarity cutoff, grounded prompt formatting (`[Source: Page X]`), strict unsupported-question refusal, and structured `sources` extraction.
- **Step 2.5 — FastAPI Endpoints & Reliability Fix:**
  - Add `POST /rag/documents/index`, `GET /rag/documents/{document_id}/status`, `POST /rag/ask`, and `DELETE /rag/documents/{document_id}` in `backend/main.py` using `asyncio.to_thread(...)`.
  - Enforce `MAX_UPLOAD_SIZE_MB` validation cleanly.
  - Run comprehensive `backend/test_api.py` + new RAG unit/persistence tests (`python -m unittest`).

### Phase 3 — Flutter "Ask Your PDF" + Source Citations Integration (`mobile/`)
- **Step 3.1 — Data Models & API Client:**
  - Add `RagSourceReference` model (`pageNumber`, `chunkIndex`, `excerpt`, `similarity`) and optional `sources` list to `ChatMessage` (fully backward-compatible with old JSON).
  - Extend `AiChatService` (`mobile/lib/services/ai_chat_service.dart`) with `getIndexStatus()`, `indexDocument()`, `askWithRag()` (auto-indexes seamlessly if `404 Not Indexed` occurs, or uses `/status` check), and `deleteIndexedDocument()` (with offline pending-delete queue in `SharedPreferences`).
- **Step 3.2 — Enhance `ChatPdfScreen` & `PdfPreviewScreen`:**
  - Add a subtle index status header/pill on `ChatPdfScreen` (with one-tap **Re-index** action if needed) and clickable **Source Reference** chips (`Page X` + excerpt preview) beneath grounded AI replies.
  - Add optional `int initialPage = 1` to `PdfPreviewScreen` so tapping a citation chip opens the PDF directly on that exact page.
  - Optionally trigger non-blocking background indexing right after `LibraryScreen.uploadDocument()` saves a PDF (when backend is reachable), and hook `DocumentStorageService.deleteDocument()` to queue/send `DELETE /rag/documents/{id}`.
- **Step 3.3 — Verification:**
  - Run `flutter analyze`, `flutter test`, and full Android emulator verification (index -> ask grounded -> ask unanswerable -> tap page citation -> kill & restart backend -> ask again without re-indexing -> delete PDF).

### Phase 4 — Extend Reusable RAG to Quiz, Flashcards & Companion (`backend/` + `mobile/`)
- **AI Quiz (`/quiz-pdf`) & AI Flashcards (`/flashcards-pdf`):**
  - Extend existing endpoints with optional `document_id` support: for PDFs `<= 60,000` chars keep single-pass extraction; for long PDFs (`> 60,000` chars) pull stratified/evenly distributed chunks across the indexed pages in `VectorStore` (so requesting `1–50` items samples Chapters 1..N instead of truncating after char 60,000).
- **AI Study Companion (`/study-companion`):**
  - Retain whole-document map-reduce (`split_into_page_chunks`) for global summaries (do NOT downgrade global summaries to top-k snippets!).
  - Optionally map generated `StudyTopic` cards to matching PDF page numbers via lightweight `VectorStore` topic queries so tapping a topic badge can also open that PDF section.

### Phase 5 — Retrieval Quality Tuning & Hardening
- Evaluate chunk sizes (`1,500` vs `1,800` chars), top-k (`4` vs `6`), and cosine similarity threshold against real student PDFs (`sample.pdf`, multi-page lecture notes, poster PDFs).
- Evaluate optional **Gemini multimodal page OCR fallback** only if users frequently upload scanned image PDFs.

### Phase 6 — Production Cloud Migration (Deferred Until Public Launch)
- Add Firebase Auth / JWT authentication middleware + derive `user_id` strictly from verified token claims.
- Swap `VectorStore` adapter implementation from local `ChromaDB` to managed **PostgreSQL + `pgvector`** (sharing DB schema with `User`, `Document`, `StudyNote`, `Quiz`, `Flashcard` tables from `docs/database_schema_md_data_models_relationships.md`).
- Move PDF storage to signed S3/GCS buckets, enforce per-user rate limits/quotas, add async worker queue (`202 Accepted` for `100+` page textbooks), restrict CORS origins, and enable HTTPS + telemetry.

---

## 3. Proposed File Footprint Summary

| Action | File | Responsibility |
|---|---|---|
| **Extend** | `backend/pdf_service.py` | Add `extract_pdf_pages()` alongside existing `extract_pdf_text()` |
| **Extend** | `backend/ai_service.py` | Add `HttpOptions` timeout safety, grounded RAG answer helper, stratified long-PDF helpers |
| **Extend** | `backend/main.py` | Add 4 `/rag/*` endpoints + `asyncio.to_thread()` + upload size guard |
| **Extend** | `backend/requirements.txt` & `.gitignore` | Pin verified vector store package + ignore `backend/data/` |
| **Create** | `backend/models/rag_models.py` | Pydantic request/response & chunk metadata models |
| **Create** | `backend/rag/ingestion_service.py` | Page-aware chunking + SHA-256 hashing |
| **Create** | `backend/rag/embedding_service.py` | `gemini-embedding-001` batched document + query embeddings |
| **Create** | `backend/rag/vector_store.py` | Swappable `VectorStore` (ChromaDB `PersistentClient` initially) |
| **Create** | `backend/rag/retrieval_service.py` | Retrieval, similarity filtering, grounding assembly |
| **Create** | `backend/test_rag.py` | Unit + persistence + isolation tests matching `test_api.py` style |
| **Extend** | `mobile/lib/models/chat_message.dart` | Add `RagSourceReference` + backward-compatible `sources` field |
| **Extend** | `mobile/lib/services/ai_chat_service.dart` | Add `/rag/documents/index`, `/status`, `/ask`, `/delete` + offline delete queue |
| **Extend** | `mobile/lib/services/document_storage_service.dart` | Hook backend vector cleanup on `deleteDocument()` |
| **Extend** | `mobile/lib/screens/chat_pdf/chat_pdf_screen.dart` | Index badge, grounded source page chips, tap-to-open-page |
| **Extend** | `mobile/lib/screens/pdf_preview/pdf_preview_screen.dart` | Optional `initialPage` parameter for source jumps |
