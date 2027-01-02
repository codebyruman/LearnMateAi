# LearnMate AI — Phase 3, Step 3.4: Direct Supabase Storage PDF Uploads

## Overview

Step 3.4 integrates direct, authenticated client-to-Supabase-Storage PDF uploads into the Flutter application and connects every cloud AI/RAG request to `storage_path` references so no PDF bytes transit Vercel serverless bodies in production/cloud mode, while preserving local emulator multipart workflows.

---

## Architecture & Path Format

- **Private Storage Bucket:** `user-pdfs` (`public = false`, `20 MiB` limit, `application/pdf` MIME restriction, per-user RLS via `(storage.foldername(name))[1] = auth.uid()::TEXT`).
- **Canonical Storage Path:** `<authenticated_user_id>/<document_id>.pdf`
  - Matches `public.documents.chk_documents_storage_path` and `public.replace_document_chunks(...)` in [`001_initial_learnmate_schema.sql`](../001_initial_learnmate_schema.sql).
  - Matches `validate_storage_path` and `download_user_pdf` in [`backend/storage_service.py`](../../../backend/storage_service.py).
  - Preserves the sanitized original human-readable filename in `public.documents.title`, `SavedDocument.name`, and Supabase Storage `FileOptions.metadata`.
- **Database Migration:** None required — existing Phase 1 SQL tables, constraints, triggers, RPCs, and bucket policies already match cleanly.

---

## Upload Lifecycle (`PdfStorageService` + `DocumentStorageService`)

1. **Pre-upload validation:** `PdfStorageService` verifies `.pdf` extension, rejects empty (`0 B`) or oversized (`> 20 MB`) files, rejects path separators / `..` traversal / encoded traversal in filenames, and validates the `%PDF-` magic header.
2. **Direct Storage upload:** In signed-in cloud mode (`PdfStorageService.isCloudStorageEnabled`), `DocumentStorageService.savePdf` copies the validated PDF to a temporary app-storage file with a stable `documentId` and immediately uploads it via `PdfStorageService.uploadDocument` (`StorageFileApi.upload`, `upsert: false`, `contentType: 'application/pdf'`, `StorageRetryController` support). An active internet connection is required: if the upload fails (for example, while offline), `savePdf` deletes the temporary copied file and rethrows without creating a `SavedDocument` entry or queuing an upload; the original PDF on the user's device remains untouched.
3. **Metadata upsert & orphan rollback:** After Storage upload succeeds, `PdfStorageService` upserts the row in `public.documents` (`id`, `user_id`, `title`, `storage_path`, `file_size_bytes`). If metadata persistence fails, the newly uploaded Storage object is immediately removed so no inaccessible orphan object remains.
4. **Reuse & pre-sign-in local document upload:** `SavedDocument.storagePath` persists locally (per `LocalStorageScope`). Subsequent AI requests call `DocumentStorageService.sendPdfAiRequest` -> `ensureCloudStoragePath`:
   - If `SavedDocument.storagePath` is already owned by the current authenticated user, it is reused directly with zero repeat uploads.
   - If a PDF was saved locally while unconfigured/before cloud sign-in (with `storagePath == null`), `ensureCloudStoragePath` uploads it once and persists `storagePath` for future operations. This does **not** apply to newly imported PDFs attempted while offline in signed-in cloud mode, which fail immediately without creating a local `SavedDocument` record.

---

## Backend Retrieval Flow

- Affected endpoints in [`backend/main.py`](../../../backend/main.py):
  - `POST /summarize-pdf` (now also accepts optional `document_id`)
  - `POST /study-companion`
  - `POST /chat-pdf` (now also accepts optional `document_id`)
  - `POST /quiz-pdf`
  - `POST /flashcards-pdf`
  - `POST /rag/documents/index` (now also accepts optional `filename` to preserve `public.documents.title`)
- In cloud mode, Flutter sends URL-encoded form fields (`storage_path`, `document_id`, and endpoint parameters) via `AuthenticatedApiClient.postForm` — zero multipart PDF bytes sent to Vercel.
- FastAPI authenticates the Bearer JWT via `get_current_user`, validates ownership & traversal rules in `storage_service.validate_storage_path`, and downloads the PDF stream from Supabase Storage (`download_user_pdf`) using the caller's forwarded Bearer JWT (`SUPABASE_ANON_KEY`, never a service-role key).

---

## Security & Ownership Controls

- Ownership is always derived from `AuthService.currentUser.id` (Flutter) and verified Supabase JWT `sub` claim (FastAPI); never trusts client-supplied `X-User-Id` in cloud mode.
- Bucket `user-pdfs` remains private; `getPublicUrl` is never used.
- Tokens, secrets, and raw PDF contents are never logged.
- `LocalStorageScope` namespaces `pending_storage_deletes` and `pending_rag_deletes` per authenticated user ID so queued cleanups never run across switched user accounts.

---

## Local vs Cloud Behavior

| Capability | Local Offline Dev (`http://10.0.2.2:8000`, Supabase unconfigured) | Cloud Mode (HTTPS backend / Supabase initialized) |
|---|---|---|
| PDF Import (`savePdf`) | Saved locally only (`storagePath = null`) | Saved locally + uploaded to `user-pdfs/<user_id>/<doc_id>.pdf` |
| AI/RAG Requests | `sendMultipart` with `file` bytes + `X-User-Id: local_default` (debug only) | `postForm` with `storage_path` + `Authorization: Bearer <jwt>` (no `X-User-Id`) |
| Document Deletion | Local cleanup + `DELETE /rag/documents/{id}` | Local + RAG index + `user-pdfs` object + `public.documents` row + retry queues |

---

## Document Deletion & Retry Queues

1. Local PDF file, bookmarks, study notes, chats, quizzes, flashcards, and history are removed.
2. Backend RAG chunks are deleted via `DELETE /rag/documents/{document_id}` (failures queued in `pending_rag_deletes`).
3. In cloud mode, `PdfStorageService.deleteDocumentRemoteWithQueue` verifies that `storagePath` belongs to the currently authenticated user, deletes the object in `user-pdfs` and the row in `public.documents`, and queues failures in user-scoped `pending_storage_deletes`.
4. Pending RAG and Storage deletions are flushed automatically during subsequent status/index/delete operations under the matching `userId`.

---

## Known Limitations & Manual Verification Procedure

- **Offline PDF import in cloud mode is not supported:** Importing a new PDF while signed in and offline fails immediately during cloud upload (`ClientException` / `SocketException`). No `SavedDocument` entry is saved, the failed import is not queued for automatic upload later, and the original PDF on the user's device remains untouched.
- `storage_client` v2.8.1 exposes retry cancellation (`StorageRetryController`) but not granular upload-byte percentage callbacks; progress stages are emitted cleanly by lifecycle step (`Checking account session...`, `Validating PDF...`, `Uploading PDF to private storage...`, `Saving document metadata...`).
- Automated Flutter (`MockClient` + `_InMemoryStorageGateway`) and backend (`unittest` + `httpx.MockTransport`) suites verify logic offline without contacting live Supabase or Vercel services.

### Manual Live-Testing Checklist (Android Emulator / Device + Supabase Dashboard)

1. Build/run Flutter with `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=sb_publishable_... --dart-define=BACKEND_BASE_URL=https://learnmate-ai-backend-three.vercel.app`.
2. Sign in with User A in the app and upload a real PDF in Library.
3. In **Supabase Dashboard -> Storage -> `user-pdfs`**, verify `<userA_id>/<doc_id>.pdf` exists and bucket `user-pdfs` remains marked Private.
4. In **Supabase Dashboard -> Table Editor -> `public.documents`**, verify the row matches `id`, `user_id`, `title` (original filename), `storage_path`, and `file_size_bytes`.
5. Run **AI Study Companion**, **AI Quiz**, **AI Flashcards**, and **Ask Your PDF** and confirm backend responses succeed without re-uploading to Storage (`updated_at` unchanged).
6. Sign out, sign in as User B, and confirm User B cannot see User A's PDFs or query User A's `storage_path` (receives HTTP `403`).
7. Sign back in as User A, delete the document from Library, and confirm `<userA_id>/<doc_id>.pdf`, its `public.documents` row, and `document_chunks` are removed cleanly.
