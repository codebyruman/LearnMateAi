# LearnMate AI — RAG Backend Setup & Operations Guide

> **Prerequisites:** Windows 11, PowerShell, Python `3.14.10` (`backend/venv`), valid `GEMINI_API_KEY` in `backend/.env` (never commit `.env`).

---

## 1. Environment Configuration

`backend/.env` (already ignored by `backend/.gitignore`) supports:

```env
GEMINI_API_KEY=<your_google_gemini_api_key>
APP_ENV=development
ALLOWED_ORIGINS=*
MAX_UPLOAD_SIZE_MB=20
# Optional override for ChromaDB storage folder (defaults to backend/data/chroma):
# CHROMA_PERSIST_DIR=data/chroma
```

`backend/data/` is excluded from Git via `backend/.gitignore`.

---

## 2. Installing Dependencies & Starting the Server

Activate or use `backend/venv` directly from `C:\flutterDev\Projects\Own\LearnMateAI`:

```powershell
cd C:\flutterDev\Projects\Own\LearnMateAI\backend

# Install dependencies if setting up a clean environment:
.\venv\Scripts\python.exe -m pip install -r requirements.txt

# Start FastAPI (accessible to Android emulator at http://10.0.2.2:8000):
.\venv\Scripts\python.exe -m uvicorn main:app --host 0.0.0.0 --port 8000
```

Verify health in another terminal:

```powershell
Invoke-RestMethod http://127.0.0.1:8000/health
```

---

## 3. How to Use the RAG Endpoints

### 3.1 Index a PDF (`POST /rag/documents/index`)
```powershell
curl.exe -X POST http://127.0.0.1:8000/rag/documents/index `
  -F "document_id=doc_101" `
  -F "force_reindex=false" `
  -F "file=@sample.pdf"
```
- Returns `"status": "indexed"` on first upload, or `"status": "cached"` (`"already_indexed": true`) if the identical PDF (`content_hash`) is already stored.
- Set `force_reindex=true` to regenerate embeddings safely without losing old chunks if Gemini fails mid-call.

### 3.2 Check Indexing Status (`GET /rag/documents/{document_id}/status`)
```powershell
Invoke-RestMethod http://127.0.0.1:8000/rag/documents/doc_101/status
```
Returns `{ "document_id", "indexed", "filename", "content_hash", "total_pages", "chunk_count", "embedding_model", "embedding_dimensions", "compatible", "indexed_at" }`.

### 3.3 Ask a Grounded Question (`POST /rag/ask`)
```powershell
$body = @{
  document_id = "doc_101"
  question    = "Explain virtual memory paging and TLB."
  history     = @()
  top_k       = 5
} | ConvertTo-Json

Invoke-RestMethod -Method Post -Uri http://127.0.0.1:8000/rag/ask `
  -ContentType "application/json" `
  -Body $body
```
- Returns `{ "grounded": true, "answer": "...", "sources": [{ "document_id", "page_number", "chunk_index", "excerpt", "similarity" }], "retrieval_stats": ... }`.
- If unindexed, returns `404 Not Found`.
- If the PDF does not cover the question, returns `200 OK` with `"grounded": false` and `"sources": []`.

### 3.4 Delete an Indexed Document (`DELETE /rag/documents/{document_id}`)
```powershell
Invoke-RestMethod -Method Delete http://127.0.0.1:8000/rag/documents/doc_101
```
Deletes every stored vector/chunk for that `(user_id, document_id)` pair (`200 OK` with `"deleted_chunks"`). Repeating the delete is safely idempotent (`"deleted_chunks": 0`).
