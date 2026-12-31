# LearnMate AI — RAG Architecture Analysis

> **Phase:** 1 (Research & Architecture Planning Only — No source code modified)  
> **Scope:** Grounded inspection of `mobile/`, `backend/`, and `docs/` in `LearnMateAI`.

---

## 1. Executive Summary

LearnMate AI currently runs a clean **stateless client-server pipeline**: the Flutter Android app stores PDFs and all generated study artifacts locally (`SharedPreferences` + app documents directory), and re-uploads the full PDF multipart file to the FastAPI backend on every AI request (`summarize`, `study-companion`, `chat`, `quiz`, `flashcards`).

Introducing **Retrieval-Augmented Generation (RAG)** transforms LearnMate AI from single-request full-text prompting (capped at 60,000 characters for chat, quiz, and flashcards) into an **indexed, page-cited, stateful study assistant** while preserving every existing screen, local storage schema, and legacy endpoint.

---

## 2. Existing Flutter Frontend Inspection (`mobile/`)

### 2.1 Entry Point, Navigation & Theme
- **Startup (`mobile/lib/main.dart`, `mobile/lib/screens/splash/splash_screen.dart`):** Hydrates `UserProfile` / `ApiConstants.baseUrl` via `ProfileStorageService.getProfile()`, shows the splash transition, and mounts `MainNavigation`.
- **Navigation (`mobile/lib/widgets/main_navigation.dart`):** `IndexedStack` with 4 primary tabs (`HomeScreen`, `LibraryScreen`, `HistoryScreen`, `ProfileScreen`) plus a raised center **Quick AI Studio** floating action button opening a bottom sheet for `AI Study Companion`, `Chat with PDF`, `AI Quiz`, and `AI Flashcards`.
- **Theme & Reusable Components (`mobile/lib/core/app_theme.dart`, `mobile/lib/widgets/lm_components.dart`):** Centralized **Option B ("Warm Scholar Light")** Material 3 theme (`#FFFFFF` background, `#F8FAFC` surface, `#F97316` primary orange, `#0284C7` sky secondary, `#7C3AED` violet AI accent) and shared UI widgets (`LmTwoToneTitle`, `LmSectionHeader`, `LmQuantitySelector`, etc.).
- **Routing Helpers (`mobile/lib/core/utils/activity_navigation.dart`):** `openToolForDocument(context, SavedDocument, activityType)` routes consistently across `'read'`, `'summary'`, `'chat'`, `'quiz'`, and `'flashcards'`.

### 2.2 PDF Upload, Document Representation & Persistence
- **File Picking (`mobile/lib/services/pdf_service.dart`):** `PdfService.pickPdfs()` wraps `FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf'])` returning `List<PickedPdfFile>` (`name`, `path`).
- **Storage & Document ID (`mobile/lib/services/document_storage_service.dart`):**
  - `DocumentStorageService.savePdf()` copies the source file to `<appDocumentsDirectory>/learnmate_pdfs/<id>.pdf`.
  - **Document ID format:** `DateTime.now().microsecondsSinceEpoch.toString()` (e.g., `"1797355864476264"`).
  - **Model (`SavedDocument`):** `{ id: String, name: String, path: String, size: int }`.
  - **Metadata list:** Stored in `SharedPreferences` under key `'saved_documents'` as JSON-encoded strings; reactive updates broadcast through `DocumentStorageService.documentsVersion` (`ValueNotifier<int>`).
  - **Import trigger (`mobile/lib/screens/library/library_screen.dart`):** `uploadDocument()` iterates picked files and calls `savePdf()`.

### 2.3 PDF Preview & Reading (`mobile/lib/screens/pdf_preview/pdf_preview_screen.dart`)
- Uses `pdfx` (`PdfControllerPinch` + `PdfViewPinch`) for pinch-to-zoom (`1.0`–`5.0`) and page navigation (`controller.jumpToPage(page)`, `controller.animateToPage(...)`).
- Uses `syncfusion_flutter_pdf` (`PdfTextExtractor.findText`) to search text locally and generate temporary highlighted PDFs in `getTemporaryDirectory()`.
- Bookmarks stored in `SharedPreferences` under `'bookmarks_<documentId>'` as sorted 1-indexed page strings.
- Hosts direct toolbar/sheet launchers to `AiStudyCompanionScreen`, `ChatPdfScreen`, `QuizPdfScreen`, and `FlashcardsPdfScreen`.
- **Important RAG hook:** Line 359 already sets `initialPage: page` when constructing `PdfControllerPinch` during search reloads; exposing an optional `initialPage` constructor parameter on `PdfPreviewScreen` enables one-tap jumping from RAG source citations (`"Page 4"`) straight to that page.

### 2.4 Existing AI Features, Services & Models

| Feature | Screen | API Service | Backend Route | Local Persistence Service & Model |
|---|---|---|---|---|
| **Ask AI / Chat with PDF** | `ChatPdfScreen` (`chat_pdf_screen.dart`) | `AiChatService.askPdfQuestion` (`ai_chat_service.dart`) | `POST /chat-pdf` | `ChatStorageService` (`chat_history_<docId>`) / `ChatMessage` |
| **AI Study Companion (Notes)** | `AiStudyCompanionScreen` (`ai_study_companion_screen.dart`), legacy `StudyNotesScreen` | `AiSummaryService.generateStudyCompanion` (`ai_summary_service.dart`) | `POST /study-companion` (legacy `/summarize-pdf`) | `StudyNotesStorageService` (`study_note_<docId>`) / `StudyNote`, `StudyCompanionSummary`, `StudyTopic` |
| **AI Quiz** | `QuizPdfScreen` (`quiz_pdf_screen.dart`) | `AiQuizService.generateQuizWithMeta` (`ai_quiz_service.dart`) | `POST /quiz-pdf` (`1–50` items) | `QuizStorageService` (`quiz_questions_<docId>`, `quiz_attempts_<docId>`) / `QuizQuestion`, `QuizAttempt` |
| **AI Flashcards** | `FlashcardsPdfScreen` (`flashcards_pdf_screen.dart`) | `AiFlashcardsService.generateFlashcardsWithMeta` (`ai_flashcards_service.dart`) | `POST /flashcards-pdf` (`1–50` items) | `FlashcardsStorageService` (`flashcards_<docId>`) / `Flashcard` |
| **Study History & Analytics** | `HistoryScreen`, `LearningAnalyticsScreen` | None (local) | None | `StudyHistoryService` (`study_activities`, max 50) / `StudyActivity`, `AnalyticsService` |

### 2.5 Deletion Cascade (`DocumentStorageService.deleteDocument`)
Deleting a document already executes a clean, coordinated cascade (`document_storage_service.dart:164-219`):
1. Deletes the `.pdf` file on disk.
2. Removes its entry from `'saved_documents'` and `'bookmarks_<docId>'`.
3. Calls `StudyNotesStorageService.deleteNoteForDocument(docId)`.
4. Calls `ChatStorageService.clearChatForDocument(docId)`.
5. Calls `QuizStorageService.deleteQuizDataForDocument(docId)`.
6. Calls `FlashcardsStorageService.deleteFlashcardsForDocument(docId)`.
7. Calls `StudyHistoryService.deleteActivitiesForDocument(docId)`.

Adding a non-blocking backend `DELETE /rag/documents/{document_id}` call inside this flow (with offline/error tolerance) keeps local and vector storage synchronized.

### 2.6 Natural Home for "Ask Your PDF" UI
LearnMate AI **already has** `ChatPdfScreen` (`mobile/lib/screens/chat_pdf/chat_pdf_screen.dart`) accessible from 4 places:
1. `HomeScreen` -> **Ask AI** quick tool card.
2. `MainNavigation` -> **Quick AI Studio** FAB -> **Chat with PDF**.
3. `LibraryScreen` -> Document actions sheet -> **Chat with PDF**.
4. `PdfPreviewScreen` -> Reader AI actions -> **Chat with PDF**.

Rather than building a duplicate screen, **Ask Your PDF (RAG)** should **enhance `ChatPdfScreen` and `AiChatService`**, adding:
- Automatic index-status check / silent indexing on first question (or optional background indexing right after `LibraryScreen` upload).
- Collapsible **Source References** pills (e.g., `Page 4 · "drug repurposing..."`) beneath each AI `_ChatBubble` that open `PdfPreviewScreen(initialPage: ...)`.
- Index status pill (`Indexed · 14 chunks` / `Indexing PDF...`) and re-index action if needed.

---

## 3. Existing FastAPI Backend Inspection (`backend/`)

### 3.1 File Inventory & Dependencies
- `backend/main.py`: FastAPI `1.0.0`, wildcard CORS (`allow_origins=["*"]`), endpoints `/`, `/health`, `/summarize-pdf`, `/study-companion`, `/chat-pdf`, `/quiz-pdf`, `/flashcards-pdf`.
- `backend/pdf_service.py`: `extract_pdf_text(pdf_bytes)` using `pymupdf.open(stream=pdf_bytes, filetype="pdf")`, iterating pages `1..N`, joining non-empty text with `--- Page {page_number} ---` markers, raising `ValueError` if empty/scanned or invalid.
- `backend/ai_service.py`: Loads `GEMINI_API_KEY` from `backend/.env` via `python-dotenv`, instantiates a module-level `genai.Client(api_key=api_key)`, uses `gemini-3.1-flash-lite` (`GEMINI_MODEL_NAME`) with `thinking_config=types.ThinkingConfig(thinking_level="low")`.
- `backend/requirements.txt`: `fastapi`, `uvicorn`, `python-multipart`, `pymupdf`, `google-genai`, `python-dotenv`, `pydantic`.
- `backend/test_api.py`: `unittest` suite using FastAPI `TestClient` with mocked `extract_pdf_text` and `ai_service` functions (18 existing tests).
- **Environment:** Active `backend/venv` runs **Python 3.14.10** with `google-genai==3.9.0`, `pymupdf==2.2`, `pydantic==2.14.4`, `onnxruntime==1.32.0`, `numpy==2.5.5`.

### 3.2 Existing PDF-to-Gemini Lifecycle & Architectural Gaps

1. **Repeated Full-File Uploads:** Every chat turn (`POST /chat-pdf`) currently re-uploads the entire `.pdf` binary over HTTP multipart (`AiChatService.askPdfQuestion`), re-parses the PDF with PyMuPDF, and sends the text to Gemini.
2. **Hard 60,000-Character Truncation:** `_prepare_pdf_context()` (`ai_service.py:25-36`) silently slices `cleaned[:60000]` for `generate_pdf_summary`, `answer_pdf_question`, `generate_pdf_quiz`, and `generate_pdf_flashcards`. Any questions or facts past ~page 20–30 are invisible to Chat, Quiz, and Flashcards. (Only `generate_study_companion` already uses `split_into_page_chunks()` + map-reduce up to `MAX_COMPANION_CHUNKS = 8`).
3. **No Backend Persistence:** Zero local database or vector store exists on the server (`backend/` is 100% stateless).
4. **No Structured Citations:** `answer_pdf_question` prompts Gemini to mention page numbers in free prose (`"Reference page numbers (e.g., Page 3) when visible"`), returning a flat `{"filename": ..., "answer": str}` payload with no verifiable chunk excerpts or page list.
5. **Event-Loop & Socket Timeout Hazard:** `summarize_pdf`, `chat_pdf`, `quiz_pdf`, and `flashcards_pdf` invoke synchronous `google-genai` calls directly inside `async def` handlers (blocking Uvicorn's loop, unlike `study_companion` which wraps work in `await asyncio.to_thread(...)`), and the global `genai.Client` currently specifies no `HttpOptions` timeout/keepalive bounds.
6. **No Multi-User Identity / Auth:** Requests have no auth token; `UserProfile` (`profile_storage_service.dart`) is purely local preferences (`displayName`, `email`, `dailyGoalMinutes`, `backendUrl`). `StudyNote.userId` is currently nullable (`null`).

---

## 4. Target Reusable RAG Architecture

### 4.1 Design Principles (`/ponytail` + `/gravitas`)
- **Reuse before inventing:** Extend `pdf_service.py` (add `extract_pdf_pages()` returning per-page records while keeping `extract_pdf_text()` intact) and reuse `ai_service.py`'s `genai.Client` / `_call_gemini()` / `_prepare_pdf_context()` patterns.
- **Keep legacy routes working:** Keep `POST /chat-pdf`, `/summarize-pdf`, `/study-companion`, `/quiz-pdf`, and `/flashcards-pdf` intact so existing builds and all 18 backend unit tests + 43 Flutter tests never break.
- **Dedicated modular `backend/rag/` package:** Only create the cohesive RAG modules genuinely required for ingestion, chunking, embedding, vector persistence, and retrieval (`rag_models.py`, `ingestion_service.py`, `embedding_service.py`, `vector_store.py`, `retrieval_service.py`). Combine chunking with page ingestion if small, or isolate pure chunking helper functions so unit testing requires zero I/O.
- **Backward-compatible isolation:** Require `document_id` on every indexed chunk, compute SHA-256 `content_hash` to avoid redundant re-embedding, and include `user_id` metadata field (defaulting to `"local_default"` in portfolio mode, populated from verified auth `sub` claim in production) so tenant filtering requires zero vector-schema migration later.

### 4.2 High-Level Module Map

```text
backend/
├── main.py                      # Existing routes + new /rag/* routes (via asyncio.to_thread)
├── pdf_service.py               # Existing extract_pdf_text + new extract_pdf_pages()
├── ai_service.py                # Existing Gemini generation + grounded RAG answer / quiz / flashcard helpers
├── models/
│   └── rag_models.py            # Pydantic request/response & chunk/citation contracts
├── rag/
│   ├── __init__.py
│   ├── ingestion_service.py     # Page extraction + page-aware chunking + SHA-256 hashing
│   ├── embedding_service.py     # Gemini gemini-embedding-001 wrapper (batch doc + query embeddings)
│   ├── vector_store.py          # ChromaDB PersistentClient CRUD, deduplication, document/user filtering
│   └── retrieval_service.py     # Query embedding, top-k retrieval, grounding verification, prompt context
├── data/                        # Gitignored persistent ChromaDB storage directory
│   └── chroma/
└── tests/ (or root test_*.py)   # Unit + integration tests (mocked & smoke)
```

### 4.3 Summary of Architecture Fit

| Need | How RAG Fits Cleanly |
|---|---|
| **Ask Your PDF (`ChatPdfScreen`)** | Primary RAG consumer: indexes once per PDF hash, sends only `{document_id, question, history}` per chat message, returns grounded answer + page citations (`sources`). |
| **AI Study Companion (`/study-companion`)** | Continues using **document-wide map-reduce** (`split_into_page_chunks`) because whole-document overviews require full coverage, NOT top-k snippet search. Optionally links extracted topics to retrieved page citations. |
| **AI Quiz (`/quiz-pdf`) & Flashcards (`/flashcards-pdf`)** | Short PDFs (`<= 60k` chars) can stay single-pass; **long PDFs (`> 60k` chars)** use diverse/stratified chunk sampling across the indexed document in ChromaDB so all `1–50` items cover the whole book rather than only the first 60,000 characters. |
| **PDF Reader (`PdfPreviewScreen`)** | Gains optional `initialPage` support so clicking a citation badge (`Page 12`) in Chat opens the exact referenced PDF page. |
