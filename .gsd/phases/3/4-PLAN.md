# Phase 3, Plan 4: Real Study History & Live Home Dashboard (`REQ-07`)

## Goal
Replace hardcoded mock activities on `HistoryScreen` and `HomeScreen` with persisted `StudyActivity` logs and wire Home quick actions to real PDF/AI workflows.

## File Plan
- Create `mobile/lib/models/study_activity.dart`
- Create `mobile/lib/services/study_history_service.dart`
- Modify `mobile/lib/services/document_storage_service.dart` (notify on save/delete, cascade delete history)
- Modify `mobile/lib/screens/library/library_screen.dart` (log `read` activity)
- Modify `mobile/lib/screens/study_notes/study_notes_screen.dart` (log `summary` activity)
- Modify `mobile/lib/screens/chat_pdf/chat_pdf_screen.dart` (log `chat` activity)
- Modify `mobile/lib/screens/quiz_pdf/quiz_pdf_screen.dart` (log `quiz` activity)
- Modify `mobile/lib/screens/flashcards_pdf/flashcards_pdf_screen.dart` (log `flashcards` activity)
- Modify `mobile/lib/screens/history/history_screen.dart` (live history list, empty state, clear, tap-to-reopen)
- Modify `mobile/lib/screens/home/home_screen.dart` & `mobile/lib/widgets/main_navigation.dart` (live quick actions + recent activity)
- Create `mobile/test/study_history_home_test.dart`
