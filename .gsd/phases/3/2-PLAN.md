# Phase 3, Plan 2: AI Quiz Generator (`REQ-05`)

## Goal
Generate interactive multiple-choice quizzes grounded in a saved PDF with difficulty options, explanations, scoring, and local attempt persistence.

## File Plan
- Backend:
  - Modify `backend/ai_service.py` (add `response_mime_type` support in `_call_gemini`, add `generate_pdf_quiz`)
  - Modify `backend/main.py` (add `POST /quiz-pdf`)
  - Modify `backend/test_api.py` (add `/quiz-pdf` tests)
- Mobile:
  - Create `mobile/lib/models/quiz_question.dart`
  - Create `mobile/lib/services/quiz_storage_service.dart`
  - Modify `mobile/lib/services/document_storage_service.dart` (cleanup quiz data on delete)
  - Create `mobile/lib/services/ai_quiz_service.dart`
  - Create `mobile/lib/screens/quiz_pdf/quiz_pdf_screen.dart`
  - Modify `mobile/lib/screens/pdf_preview/pdf_preview_screen.dart` (add Quiz entry point)
  - Modify `mobile/lib/screens/library/library_screen.dart` (add AI Quiz menu item)
  - Create `mobile/test/quiz_pdf_test.dart`
