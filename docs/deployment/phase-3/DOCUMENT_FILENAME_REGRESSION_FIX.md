# Phase 3 — Document Filename Preservation Fix (Step 3.5 / Step 3.4)

**Branch:** `feature/flutter-supabase-foundation`

## 1. Root Cause Analysis

Original imported filenames (for example `ddai_report.pdf`) were being replaced by numeric document IDs (such as `1254265.pdf`) in synced/restored Library entries due to an interaction across upload, RAG indexing, and cloud sync:

1. **Storage Object Path vs. Display Title:**
   - Imported PDFs use a numeric timestamp `id` (e.g., `1254265`) and store local cache files at `<docs>/<id>.pdf` and private Supabase Storage objects at `<user_id>/<id>.pdf`.
   - Initially, `PdfStorageService.uploadDocument` stores `original_filename` in Storage object metadata and writes `public.documents.title = 'ddai_report.pdf'` with `chunk_count = 0`.
2. **Backend Overwrite During RAG Indexing (`/rag/documents/index`):**
   - `validate_storage_path` derives `filename = "<id>.pdf"` (`1254265.pdf`) from `storage_path`.
   - `PgVectorStore.get_document_status` previously discarded `row["title"]` whenever `chunk_count == 0` (`indexed == False`).
   - `public.replace_document_chunks` executes `ON CONFLICT (user_id, id) DO UPDATE SET title = COALESCE(NULLIF(TRIM(EXCLUDED.title), ''), public.documents.title)`, overwriting `'ddai_report.pdf'` whenever a caller omitted `filename` or fell back to the storage path basename (`1254265.pdf`).
3. **Flutter Sync & Restoration (`CloudSyncService._pullAndMergeDocuments`):**
   - `_pullAndMergeDocuments` previously trusted `row['title']` unconditionally even when it equaled `<docId>.pdf`, overwriting valid local `SavedDocument.name` values and restoring numeric filenames onto other devices without checking Storage object metadata (`original_filename`) or `study_activities` / `study_tasks` (`document_title`).
   - `CloudSyncService._flushOutbox` (`ensureParentDocUploaded`) also called `applySyncedDocuments([singleDoc])`, dropping sibling local docs during an outbox flush.

## 2. Implemented Changes

- **Backend ([pgvector_store.py](file:///c:/flutterDev/Projects/Own/LearnMateAI/backend/rag/pgvector_store.py), [retrieval_service.py](file:///c:/flutterDev/Projects/Own/LearnMateAI/backend/rag/retrieval_service.py)):**
  - `PgVectorStore.get_document_status` retains existing `public.documents.title` even when unindexed (`chunk_count == 0`).
  - `RagService.index_document` and `PgVectorStore.replace_document_chunks` preserve existing non-synthetic `public.documents.title` values instead of overwriting them with synthetic `<document_id>.pdf` / `Document.pdf` filenames.
- **Flutter ([document_storage_service.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/services/document_storage_service.dart), [cloud_sync_service.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/services/cloud_sync_service.dart), [chat_pdf_screen.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/screens/chat_pdf/chat_pdf_screen.dart), [ai_chat_service.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/services/ai_chat_service.dart)):**
  - Added `DocumentStorageService.isSyntheticDocumentFilename` and `resolveBestDocumentFilename` to prefer real user filenames across cloud metadata, local records, Storage object `original_filename` metadata (`StorageFileApi.info`), and `study_activities` / `study_tasks` (`document_title`), without inventing titles when metadata is genuinely missing.
  - Self-heals polluted cloud `public.documents.title` rows when a valid original filename is recovered, while preserving existing `document_id` values and `<user_id>/<document_id>.pdf` Storage paths without moving Storage objects or altering RLS/SQL schemas.
  - Added `DocumentStorageService.upsertLocalDocument` for safe outbox parent-doc updates.
  - Updated `ChatPdfScreen` and `AiChatService` to pass the real `fileName` explicitly when indexing documents.
