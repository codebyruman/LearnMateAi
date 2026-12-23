# Phase 3, Plan 1: Chat with PDF (`REQ-04`)

## Goal
Allow students to ask contextual questions grounded in a saved PDF's content and keep persistent per-document Q&A conversations.

## File Plan
- Backend:
  - Modify `backend/ai_service.py` (extract shared `_call_gemini` helper, add `answer_pdf_question`)
  - Modify `backend/main.py` (add `POST /chat-pdf` endpoint)
  - Create `backend/test_api.py` (FastAPI `TestClient` tests for endpoints)
- Mobile:
  - Create `mobile/lib/core/constants/api_constants.dart`
  - Modify `mobile/lib/services/ai_summary_service.dart` (use `ApiConstants.baseUrl`)
  - Create `mobile/lib/models/chat_message.dart`
  - Create `mobile/lib/services/chat_storage_service.dart`
  - Modify `mobile/lib/services/document_storage_service.dart` (cleanup chat history on delete)
  - Create `mobile/lib/services/ai_chat_service.dart`
  - Create `mobile/lib/screens/chat_pdf/chat_pdf_screen.dart`
  - Modify `mobile/lib/screens/pdf_preview/pdf_preview_screen.dart` (add Chat with PDF button)
  - Modify `mobile/lib/screens/library/library_screen.dart` (add actions menu with Study Notes, Chat with PDF, Delete)
  - Create `mobile/test/chat_pdf_test.dart`
