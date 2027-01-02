# LearnMate AI — Phase 2 Supabase Storage PDF Integration Plan

> **Why Required:** Vercel Hobby rejects HTTP request bodies **> 4.5 MB** (`413 FUNCTION_PAYLOAD_TOO_LARGE`). Currently `backend/main.py` allows PDFs up to `MAX_UPLOAD_SIZE_MB=20` via `UploadFile = File(...)`. Passing `storage_path` + `document_id` shrinks FastAPI request payloads from up to 20 MB down to **< 1 KB**!

---

## 1. End-to-End Storage-Backed Request Flow

```text
1. Flutter signs in -> gets Supabase Access JWT (auth.uid() = <user_uuid>).
2. Flutter uploads PDF bytes directly to Supabase Storage:
      Bucket : user-pdfs (private, verified in Phase 1)
      Path   : <user_uuid>/<document_id>.pdf
      Header : apikey=<ANON_KEY>, Authorization=Bearer <user_jwt>
      Policy : user_pdfs_insert_own enforces (foldername(name))[1] = auth.uid()::text
3. Flutter calls Vercel FastAPI (POST /rag/documents/index, /study-companion, /quiz-pdf, etc.)
      Header : Authorization=Bearer <user_jwt>
      Body   : document_id + storage_path="<user_uuid>/<document_id>.pdf"  (NO PDF bytes!)
4. FastAPI validates JWT -> confirms user.user_id == <user_uuid> and storage_path format.
5. FastAPI fetches PDF bytes from Supabase Storage:
      GET https://<project-ref>.supabase.co/storage/v1/object/authenticated/user-pdfs/<storage_path>
      Header : apikey=<SUPABASE_ANON_KEY>, Authorization=Bearer <user_jwt>
6. FastAPI streams response up to MAX_UPLOAD_SIZE_BYTES (20 MiB), checks `%PDF-` header,
   and feeds bytes into existing extract_pdf_pages() / extract_pdf_text() (PyMuPDF).
```

---

## 2. Do We Need `SUPABASE_SERVICE_ROLE_KEY` for Storage Retrieval?

**Answer: NO.** Verified against official Supabase Storage REST API and Phase 1 SQL (`001_initial_learnmate_schema.sql:617-623`):
- Endpoint `GET /storage/v1/object/authenticated/user-pdfs/{object_path}` accepts the **authenticated user's Bearer JWT + `apikey: SUPABASE_ANON_KEY`** and evaluates `user_pdfs_select_own` (`(storage.foldername(name))[1] = auth.uid()::TEXT`).
- **Advantage:** Even a path-validation bug in Python could never leak User B's PDF because Supabase Storage itself rejects User A's JWT on `<user_b_uuid>/...` with HTTP `400`/`403`/`404`!
- *Only reason to ever add a signed-URL fallback:* Future background cron jobs without an active user session (not part of Phase 2 stateless requests).

---

## 3. Input Schema Strategy (Backward-Compatible Transition)

Every PDF-accepting endpoint currently declares `file: UploadFile = File(...)`:
- `/summarize-pdf`
- `/study-companion`
- `/chat-pdf`
- `/quiz-pdf`
- `/flashcards-pdf`
- `/rag/documents/index`

In Phase 2, update shared helper `_resolve_pdf_input(...)`:
- Accept **`file: UploadFile | None = File(default=None)`** AND **`storage_path: str | None = Form(default=None)`** (plus JSON request option or form fields seamlessly; keeping `multipart/form-data` fields keeps existing `Form(...)` routes & `test_api.py` 100% compatible without breaking Flutter callers even before Phase 4 updates!).
- Wait: what about `/rag/documents/index`? Keep `multipart/form-data` `file: UploadFile | None = File(default=None)` + `storage_path: str | None = Form(default=None)` + `document_id: str = Form(...)` + `force_reindex: bool = Form(False)` (OR allow JSON body on a clean union if desired — keeping Form fields requires zero duplicate route and preserves all existing Phase 3 `AiChatService` & `test_rag.py` tests unchanged!).

### Strict Validation Rules on `storage_path` (`backend/storage_service.py`)
1. Must be non-empty string `<= 300` chars.
2. Must not start/end with `/` or contain `..`, `\`, URL schemes (`http://`), null bytes, or query fragments (`?`, `#`).
3. Normalize & match exact pattern: `^{user_id}/[A-Za-z0-9_.-]{1,128}\.pdf$` (case-insensitive `.pdf`).
4. **Cross-check ownership:** First path segment **MUST equal** authenticated `user.user_id` (`403 Forbidden` immediately before making an outbound Storage request if mismatched).
5. If `document_id` is also supplied, enforce expected convention (`<user_id>/<document_id>.pdf` or document row ownership verification) so one user cannot swap `document_id` against an unrelated PDF path.
6. Verify neither `file` nor `storage_path` missing (`400 Bad Request` if both missing; `400` if both provided inconsistently? Better: if `storage_path` is provided, prefer `storage_path`; ignore empty file).

---

## 4. Streaming, Memory Cap & Error Mapping

- **Streamed Download (`httpx.stream`):** Read chunks (`1 MB`) up to `MAX_UPLOAD_SIZE_BYTES + 1` (currently `20 MiB`), closing immediately with HTTP `413` if exceeded (prevents OOM inside Vercel 2 GB RAM!).
- **Single Memory Copy:** Unlike writing `/tmp/*.pdf`, pass downloaded `bytes` straight to `extract_pdf_pages(pdf_bytes)` (PyMuPDF opens `stream=pdf_bytes` in RAM and releases immediately upon context exit).
- **Magic-Byte Verification:** Check `pdf_bytes[:1024].lstrip().startswith(b"%PDF-")` (and apply same check to `UploadFile` uploads!) -> HTTP `400` if a user renamed an image/executable `.pdf`.
- **Supabase Storage HTTP Error Mapping:**
  - `404` / Storage `"Object not found"` -> HTTP `404` (`"Uploaded PDF could not be found in cloud storage. Please re-upload the document."`).
  - `401` / `403` from Storage -> HTTP `403` (`"Access denied for requested PDF storage path."`).
  - `5xx` / timeout from Storage -> HTTP `503` (`"Cloud PDF storage is temporarily unavailable (project may be waking up or paused). Please try again."`).
- **Duplicate & Deleted Document Preservation:**
  - `extract_pdf_pages(pdf_bytes)` still computes identical `SHA-256 content_hash`; duplicate calls to `/rag/documents/index` with identical `content_hash` still hit the early cached return in `RagService.index_document` before calling Gemini embeddings!
  - If a student deletes a document cleanly (Storage object deleted + `documents` row deleted), any stale client call referencing that `storage_path` gets crisp HTTP `404`.
