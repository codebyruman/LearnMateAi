# Phase 2, Plan 1: Dedicated AI Study Notes Experience

## Goal
Transform the temporary `AlertDialog` summary in `PdfPreviewScreen` into a dedicated, persistent **AI Study Notes** screen linked to each source PDF (`documentId`).

## Requirements Covered
- `REQ-03`: Dedicated study-notes screen, structured AI-generated notes, persistent per-PDF storage, reopen, regenerate, copy, share, loading/error/empty states, existing dark theme.

## File Plan
- Create `mobile/lib/models/study_note.dart`
- Create `mobile/lib/services/study_notes_storage_service.dart`
- Create `mobile/lib/services/share_service.dart`
- Modify `mobile/android/app/src/main/kotlin/com/example/mobile/MainActivity.kt`
- Modify `mobile/lib/services/document_storage_service.dart`
- Create `mobile/lib/screens/study_notes/study_notes_screen.dart`
- Modify `mobile/lib/screens/pdf_preview/pdf_preview_screen.dart`
- Modify `mobile/lib/screens/library/library_screen.dart`
- Create `mobile/test/study_notes_test.dart`
