# Phase 3, Plan 3: AI Flashcards (`REQ-06`)

## Goal
Generate front/back active-recall flashcards grounded in a saved PDF, persist them per document with mastery tracking, and provide an interactive flip-card revision UI.

## File Plan
- Cleanup:
  - Modify `backend/main.py` (remove duplicate `@app.post("/quiz-pdf")`)
  - Modify `.gsd/ROADMAP.md` (remove duplicate status line)
- Backend:
  - Modify `backend/ai_service.py` (add `generate_pdf_flashcards`)
  - Modify `backend/main.py` (add `POST /flashcards-pdf`)
  - Modify `backend/test_api.py` (add `/flashcards-pdf` tests)
- Mobile:
  - Create `mobile/lib/models/flashcard.dart`
  - Create `mobile/lib/services/flashcards_storage_service.dart`
  - Modify `mobile/lib/services/document_storage_service.dart` (cleanup flashcards on delete)
  - Create `mobile/lib/services/ai_flashcards_service.dart`
  - Create `mobile/lib/screens/flashcards_pdf/flashcards_pdf_screen.dart`
  - Modify `mobile/lib/screens/pdf_preview/pdf_preview_screen.dart` (add Flashcards access via AI Tools menu)
  - Modify `mobile/lib/screens/library/library_screen.dart` (add AI Flashcards menu item)
  - Create `mobile/test/flashcards_pdf_test.dart`
