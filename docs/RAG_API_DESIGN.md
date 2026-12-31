# LearnMate AI — RAG API Design Specification

> **Phase:** 1 (Specification Only — No endpoints implemented yet)  
> **Compatibility Rule:** All existing endpoints (`/`, `/health`, `/summarize-pdf`, `/study-companion`, `/chat-pdf`, `/quiz-pdf`, `/flashcards-pdf`) remain untouched and operational during rollout.

---

## 1. Proposed `/rag/*` Endpoints Overview

| Method & Path | Purpose | Execution Model | Status Codes |
|---|---|---|---|
| `POST /rag/documents/index` | Upload PDF, extract pages, chunk, embed via `gemini-embedding-001`, persist vectors | `async def` + `await asyncio.to_thread(...)` (or optional background job in prod) | `200`, `400`, `413`, `422`, `429`, `502`, `503` |
| `GET /rag/documents/{document_id}/status` | Check whether a document is indexed, chunk count, hash, and model compatibility | `async def` + `asyncio.to_thread(...)` | `200`, `400`, `404` |
| `POST /rag/ask` | Embed query, retrieve top-k filtered chunks, generate grounded answer + page citations | `async def` + `asyncio.to_thread(...)` | `200`, `400`, `404`, `422`, `429`, `502`, `503` |
| `DELETE /rag/documents/{document_id}` | Remove all chunks/vectors and index metadata for one document (scoped by user) | `async def` + `asyncio.to_thread(...)` | `200`, `400` |

> **Authentication Header (Forward-Compatible):** Accept optional `X-User-Id` header/field ONLY in trusted local dev mode defaulting to `"local_default"`; in production (`APP_ENV=production`), derive `user_id` strictly from a verified JWT/Firebase Auth token (never trust client-supplied `user_id` in multi-user production).

---

## 2. Endpoint Contracts

### 2.1 `POST /rag/documents/index`

**Purpose:** Ingest a PDF once, verify SHA-256 `content_hash`, skip work if already indexed identically (unless `force_reindex=true`), or atomically replace stale chunks and store new embeddings.

**Request (`multipart/form-data`):**
- `file`: `UploadFile` (required, `.pdf`, non-empty, `<= MAX_UPLOAD_SIZE_MB`)
- `document_id`: `str` (`Form(...)`, non-empty `1..128` chars matching safe ID charset `[A-Za-z0-9_-]+`, matches Flutter `SavedDocument.id`)
- `force_reindex`: `bool` (`Form(False)`)

**Response (`200 OK` — `RagIndexResponse`):**
```json
{
  "success": true,
  "document_id": "1797355864476264",
  "filename": "Drug_Repurposing_with_AI_Poster.pdf",
  "status": "indexed",
  "already_indexed": false,
  "content_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  "total_pages": 12,
  "chunk_count": 28,
  "embedding_model": "gemini-embedding-001",
  "embedding_dimensions": 768
}
```
- If identical `content_hash` + compatible `embedding_model`/`embedding_dimensions` already exists and `force_reindex` is `false`, returns `"already_indexed": true`, `"status": "cached"` without re-calling Gemini Embeddings.

**Validation & Error Handling:**
- `400`: Missing/blank `document_id`, invalid `document_id` chars, non-`.pdf` file, empty file.
- `413`: PDF exceeds `MAX_UPLOAD_SIZE_MB` (20 MB in `.env.example`, currently unenforced in `main.py` — should be enforced cleanly).
- `422`: Corrupt PDF or scanned image-only PDF with zero extractable text (`ValueError` from `pdf_service`).
- `429`: Gemini embedding quota/rate-limit hit (`RESOURCE_EXHAUSTED`).
- `502`: Upstream Gemini API failure.
- `503`: Vector store unavailable or lock failure.

**Synchronous vs. Asynchronous Execution:**
- Execute as `async def` endpoint awaiting `asyncio.to_thread(...)` for PyMuPDF parsing, Gemini `embed_content` batching, and ChromaDB writes so Uvicorn's event loop stays responsive for `/health` and concurrent tabs.
- For initial portfolio rollout (PDFs typically 1–50 pages, indexing in ~1–6 seconds), a **blocking-offloaded synchronous HTTP response (`200`)** is simplest and requires zero polling UI in Flutter.
- In production (`100+` page textbooks), upgrade cleanly to `202 Accepted` + background worker + polling `GET /rag/documents/{document_id}/status`.

---

### 2.2 `GET /rag/documents/{document_id}/status`

**Purpose:** Let Flutter check whether a PDF is already indexed on the active backend before deciding whether to upload the PDF for `/rag/documents/index` or jump straight to `/rag/ask`. (Essential because a student can clear app cache, reinstall, or switch backend URL.)

**Request:**
- Path param: `document_id: str`

**Response (`200 OK` — `RagDocumentStatusResponse`):**
```json
{
  "document_id": "1797355864476264",
  "indexed": true,
  "filename": "Drug_Repurposing_with_AI_Poster.pdf",
  "content_hash": "e3b0c44298fc...",
  "total_pages": 12,
  "chunk_count": 28,
  "embedding_model": "gemini-embedding-001",
  "embedding_dimensions": 768,
  "compatible": true,
  "indexed_at": "2026-12-31T14:15:00Z"
}
```
- When not indexed (or belongs to another user): returns `200 OK` with `"indexed": false, "chunk_count": 0, "compatible": false` (or `404` on `/rag/ask`; returning `"indexed": false` on `/status` avoids noisy 404 logs during normal pre-flight checks in Flutter!).

**Validation & Error Handling:**
- `400`: Malformed `document_id`.
- `503`: Vector store read error.

---

### 2.3 `POST /rag/ask`

**Purpose:** Answer a student's question grounded strictly in the indexed chunks of a single `document_id` (no `.pdf` upload needed!) and return verifiable page citations.

**Request (`application/json` — `RagAskRequest`):**
```json
{
  "document_id": "1797355864476264",
  "question": "What are the main AI methods used for drug repurposing?",
  "history": [
    { "role": "user", "text": "What is drug repurposing?" },
    { "role": "assistant", "text": "It finds new therapeutic uses for existing drugs." }
  ],
  "top_k": 5
}
```
- Validation via Pydantic:
  - `document_id`: non-empty, `1..128` chars
  - `question`: `min_length=1, max_length=2000` (stripped)
  - `history`: max last `8` messages passed to prompt, `role` in `{"user", "assistant"}`
  - `top_k`: integer bounded `1 <= top_k <= 12` (default `5`)

**Response (`200 OK` — `RagAskResponse`):**
```json
{
  "success": true,
  "document_id": "1797355864476264",
  "answer": "According to Page 1 of the document, the main AI methods include knowledge graphs, deep learning models, and natural language processing...",
  "grounded": true,
  "sources": [
    {
      "page_number": 1,
      "chunk_index": 2,
      "excerpt": "Key AI Methods: Knowledge graphs, deep learning, NLP mining of biomedical literature...",
      "similarity": 0.84
    }
  ],
  "retrieval_stats": {
    "chunks_retrieved": 3,
    "top_k": 5,
    "model": "gemini-3.1-flash-lite",
    "embedding_model": "gemini-embedding-001"
  }
}
```
- **Unsupported question behavior (`grounded: false`):** If all retrieved chunks fall below similarity threshold (or the LLM determines the retrieved excerpts lack the answer), returns `200 OK` with an honest explanation (`"Your uploaded PDF does not appear to cover..."`), `"grounded": false`, and `sources: []` (or low-relevance note). Never guesses from outside training data.

**Validation & Error Handling:**
- `400`: Empty `question`, invalid `top_k`, malformed JSON.
- `404`: Document is not indexed (`detail: "Document has not been indexed yet. Please index the PDF first."`) — Flutter catches `404`, automatically calls `/rag/documents/index` using the local PDF path, and transparently retries `/rag/ask`!
- `422`: Embedding model/dimension mismatch requiring re-index.
- `429` / `502`: Gemini embedding or generation rate-limit / upstream error.

**Execution Model:** `async def` offloading query embedding + vector search + Gemini `generate_content` to `asyncio.to_thread(...)`.

---

### 2.4 `DELETE /rag/documents/{document_id}`

**Purpose:** Delete all indexed vectors, chunks, and status records for `document_id` (scoped to the authenticated `user_id`) when a student deletes a PDF from `LibraryScreen`.

**Request:**
- Path param: `document_id: str`

**Response (`200 OK` — `RagDeleteResponse`):**
```json
{
  "success": true,
  "document_id": "1797355864476264",
  "deleted_chunks": 28
}
```
- **Idempotency:** Deleting a `document_id` that is not indexed returns `200 OK` with `"deleted_chunks": 0` so retries and delete cascades in Flutter remain cleanly idempotent.

**Validation & Error Handling:**
- `400`: Malformed `document_id`.
- `503`: Vector store deletion error.

---

## 3. Compatibility & Integration Notes for Existing Endpoints

- **`POST /chat-pdf` (Existing):** Keep operational as fallback for older app clients, or optionally delegate internally to `rag` once tested; do NOT break its `(file, question, history) -> {filename, answer}` contract.
- **`POST /quiz-pdf` & `POST /flashcards-pdf`:** May remain multipart-based for stateless clients OR accept optional `document_id` in Phase 4 so long PDFs (`> 60k` chars) can retrieve stratified chunks across all indexed pages instead of truncating at 60,000 chars.
- **Pydantic Models (`backend/models/rag_models.py`):** Define strict typed schemas (`RagChunkMetadata`, `RagSourceReference`, `RagIndexResponse`, `RagDocumentStatusResponse`, `RagAskRequest`, `RagAskResponse`, `RagDeleteResponse`) mirroring `StudyCompanionResponse` in `backend/main.py`.
