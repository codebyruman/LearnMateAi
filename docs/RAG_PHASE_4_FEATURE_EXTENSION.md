# LearnMate AI — Phase 4: Reusable RAG Integration for Quiz, Flashcards & Study Companion

> **Status:** Implemented & Verified  
> **Scope:** Extended `VectorStore`, `RagService`, `/quiz-pdf`, `/flashcards-pdf`, `/study-companion`, and their matching Flutter models/services/screens without breaking existing endpoints, saved user records, or tests.

---

## 1. Design Summary

Rather than forcing every AI feature into top-k retrieval (which would drop chapters during global summarization or quiz creation), Phase 4 applies the exact Phase 1 architectural split:

| Feature | PDF Size / Mode | Strategy Used |
|---|---|---|
| **AI Quiz (`/quiz-pdf`, 1–50)** | `<= 60,000` chars | Fast single-pass extraction (`"document_coverage": "full"`). |
| **AI Quiz (`/quiz-pdf`, 1–50)** | `> 60,000` chars | **Stratified Cross-Document Sampling** via `RagService.build_stratified_context()` (`"stratified_rag"` using ordered ChromaDB chunks when `document_id` is sent, or `"stratified_pages"` fallback), covering Pages `1..N` evenly. |
| **AI Flashcards (`/flashcards-pdf`, 1–50)** | `<= 60,000` / `> 60,000` chars | Identical adaptive full vs stratified cross-chapter coverage. |
| **AI Study Companion (`/study-companion`)** | Any PDF | Keeps **document-wide map-reduce** (`split_into_page_chunks`) for global summaries, and enriches extracted `LearningTopicItem`s with `page_numbers` (`<= 3` verified pages) via `RagService.resolve_topic_pages()` when `document_id` is provided. |

---

## 2. Files Modified

### Backend (`backend/`)
- `backend/rag/vector_store.py` — Added `get_document_chunks(document_id, user_id)` to `VectorStore` ABC & `ChromaVectorStore` returning stored chunks sorted by `(page_number, chunk_index)`.
- `backend/rag/retrieval_service.py` — Added `_sample_evenly_within_budget()`, `build_stratified_context()`, and non-blocking `resolve_topic_pages()` (gracefully degrades to `[]` if indexing/embedding fails so global Study Companion generation never aborts).
- `backend/ai_service.py` — Extended `LearningTopicItem` with optional `page_numbers: list[int] = Field(default_factory=list)`.
- `backend/main.py` — Added optional `document_id` form parameter and `X-User-Id` support on `/quiz-pdf`, `/flashcards-pdf`, and `/study-companion`, plus `"document_coverage"` metadata on Quiz/Flashcards responses.
- `backend/test_rag.py` — Added `test_phase4_stratified_rag_for_quiz_flashcards_and_companion_topic_pages` verifying multi-chapter coverage (`Page 1`..`Page 4`) and topic-to-page resolution.

### Flutter (`mobile/`)
- `mobile/lib/models/study_note.dart` — Added optional `pageNumbers` (`List<int>`, default `[]`) on `StudyTopic` (100% backward-compatible with previously persisted notes).
- `mobile/lib/services/ai_quiz_service.dart`, `mobile/lib/services/ai_flashcards_service.dart`, `mobile/lib/screens/quiz_pdf/quiz_pdf_screen.dart` — Pass optional `documentId` (plus `X-User-Id` in `kDebugMode` only) on generation requests.
- `mobile/lib/services/ai_summary_service.dart` & `mobile/lib/screens/ai_study_companion/ai_study_companion_screen.dart` — Pass `documentId` to `/study-companion`, render clickable `[Page X]` chips on `_TopicSearchCard` when `topic.pageNumbers` is non-empty, and navigate straight to `PdfPreviewScreen(initialPage: page)`.
- `mobile/test/ai_study_companion_test.dart` — Added widget + serialization test verifying `StudyTopic.pageNumbers` round-trip and `[Page 2]` / `[Page 5]` chip rendering.

---

## 3. Automated Test & Analysis Results

- **Backend (`py_compile` + `.\venv\Scripts\python.exe -m unittest discover -s . -p "test_*.py" -v`):**
  - **35/35 PASSED in 3.769s** (`0` failed, `0` skipped — 18 tests in `test_api.py` + 17 tests in `test_rag.py`).
- **Flutter Static Analysis (`flutter analyze --no-pub`):** `No issues found! (ran in 4.4s)`.
- **Flutter Tests (`flutter test --no-pub --timeout 20s`):** **48/48 PASSED** across all 12 test files (`0` failed).
