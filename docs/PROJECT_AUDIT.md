# LearnMate AI — Complete Project Audit

> **Audit Date:** 22 December 2026  
> **Scope:** Full read-only inspection of `docs/`, `readme_md_project_setup_overview.md`, `mobile/`, `backend/`, `.gitignore` files, and Git/GitHub configuration.  
> **Note:** No application source code was modified during this audit.

---

## 1. Current Project Architecture

LearnMate AI uses a **client–server architecture**:

- **Mobile Client (`mobile/`):** Flutter (Dart, Material 3 dark theme) Android application handling PDF selection, local file persistence, PDF rendering (`pdfx`), in-document text search and highlighting (`syncfusion_flutter_pdf`), persistent per-document bookmarks (`SharedPreferences`), and HTTP multipart upload to the backend for AI summarization.
- **Backend API (`backend/`):** Python FastAPI server exposing health and PDF summarization endpoints. Uses PyMuPDF (`pymupdf`) for page-by-page PDF text extraction and the official `google-genai` SDK (`gemini-3.1-flash-lite`) with `GEMINI_API_KEY` loaded from `backend/.env` via `python-dotenv`.

---

## 2. Flutter Folder & File Structure (`mobile/`)

| Path | Purpose |
|------|---------|
| `mobile/pubspec.yaml` | App metadata (`mobile`, `1.0.0+1`), Dart SDK `^3.12.2`, dependencies |
| `mobile/analysis_options.yaml` | Lint rules (`package:flutter_lints/flutter.yaml`) |
| `mobile/devtools_options.yaml` | Untracked DevTools extensions config |
| `mobile/android/app/src/main/AndroidManifest.xml` | `INTERNET` permission and `android:usesCleartextTraffic="true"` |
| `mobile/lib/main.dart` | Entry point (`LearnMateApp`, `AppTheme.darkTheme`, `MainNavigation`) |
| `mobile/lib/core/app_theme.dart` | Dark theme palette constants (`#0B0D17`, `#151827`, `#8B5CF6`, `#38BDF8`) |
| `mobile/lib/widgets/main_navigation.dart` | Bottom `NavigationBar` (`IndexedStack` with 4 destinations + 2 unused `PlaceholderScreen` entries) |
| `mobile/lib/widgets/action_card.dart` | Reusable quick-action card for Home screen |
| `mobile/lib/widgets/activity_card.dart` | Reusable recent-activity card for Home screen |
| `mobile/lib/screens/home/home_screen.dart` | Dashboard UI with hero card, quick actions, and hardcoded recent activity |
| `mobile/lib/screens/library/library_screen.dart` | PDF library: load, import, list, delete, and open PDFs |
| `mobile/lib/screens/pdf_preview/pdf_preview_screen.dart` | PDF viewer (`PdfViewPinch`), page controls, zoom, bookmarks, search + yellow highlight temp PDF, AI summary dialog |
| `mobile/lib/screens/history/history_screen.dart` | Static Study History UI with 4 hardcoded activity items |
| `mobile/lib/screens/profile/profile_screen.dart` | Static Profile UI with hardcoded user info, `0` stats, and non-interactive settings tiles |
| `mobile/lib/services/pdf_service.dart` | `FilePicker` wrapper for selecting PDFs |
| `mobile/lib/services/document_storage_service.dart` | `SavedDocument` model, PDF copying to `learnmate_pdfs/`, `SharedPreferences` storage for documents & bookmarks |
| `mobile/lib/services/ai_summary_service.dart` | `http.MultipartRequest` POST to `http://10.0.2.2:8000/summarize-pdf` |
| `mobile/test/widget_test.dart` | Default Flutter counter template test referencing non-existent `MyApp` |

---

## 3. Backend Folder & File Structure (`backend/`)

| Path | Purpose |
|------|---------|
| `backend/main.py` | FastAPI app (`LearnMate AI`, `1.0.0`), permissive CORS, `/`, `/health`, `/summarize-pdf` |
| `backend/pdf_service.py` | `extract_pdf_text(pdf_bytes)` using `pymupdf.open(stream=..., filetype="pdf")` |
| `backend/ai_service.py` | Loads `.env` (`GEMINI_API_KEY`), initializes `genai.Client`, `generate_pdf_summary(pdf_text)` with `gemini-3.1-flash-lite` |
| `backend/.env` | Local secret configuration (gitignored, untracked, not read during audit) |
| `backend/.gitignore` | Modified locally to ignore `.env`, `.env.*`, `venv/`, `.venv/`, `__pycache__/`, `*.pyc` while allowing `!.env.example` |
| `backend/venv/` | Local Python virtual environment (gitignored) |
| `backend/requirements.txt` | **Missing** (referenced in `readme_md_project_setup_overview.md` and technical docs) |
| `backend/.env.example` | **Missing** (referenced in technical docs) |

---

## 4. Existing Features & Implementation Status

| Feature | Status | Details & Observed Gaps |
|---------|--------|-------------------------|
| Bottom Navigation | **Working (with minor dead code)** | `MainNavigation` switches between Home, Library, History, Profile; `screens` list has 2 extra unreachable `PlaceholderScreen` widgets (`main_navigation.dart:20-35`). |
| PDF Library (List / Open / Delete) | **Working** | Loads `SavedDocument` list from `SharedPreferences`, checks file existence on disk, opens `PdfPreviewScreen`, deletes PDF file + bookmarks (`library_screen.dart`, `document_storage_service.dart`). |
| PDF Import (Multiple) | **Working** | `PdfService.pickPdfs()` uses `file_picker` v13.6.1 `FilePicker.pickFiles(...)` which supports multi-selection natively and returns `List<PlatformFile>` (`pdf_service.dart:6-11`). |
| PDF Reader & Zoom | **Working** | `PdfViewPinch` vertical scroll, previous/next page buttons, page counter, zoom in/out (`1.0`–`5.0`), loading spinner, and error display (`pdf_preview_screen.dart`). |
| Persistent Bookmarks | **Working** | Per-document bookmarks saved in `SharedPreferences` (`bookmarks_<documentId>`), bottom sheet list, jump-to-page animation (`document_storage_service.dart:114-156`, `pdf_preview_screen.dart:121-166`). |
| PDF Search & Highlighting | **Working** | `Syncfusion` `PdfTextExtractor.findText` draws semi-transparent yellow rectangles on a temporary PDF in `getTemporaryDirectory()`, opens it, cleans up prior temp PDFs (`pdf_preview_screen.dart:169-306`). |
| AI PDF Summarization | **Working (Basic Dialog)** | Uploads PDF multipart to `http://10.0.2.2:8000/summarize-pdf` and displays plain `SelectableText` inside an `AlertDialog` (`ai_summary_service.dart`, `pdf_preview_screen.dart:68-117`). Not persisted; no dedicated screen, copy, or share. |
| Home Screen | **UI Stub / Mocked** | Hardcoded Quick Actions & Recent Activity cards all trigger `showComingSoon()` snackbar (`home_screen.dart:8-15`). |
| Study History | **UI Stub / Mocked** | Static `const` list of 4 fake activities (`history_screen.dart:6-35`). |
| My Profile | **UI Stub / Mocked** | Hardcoded `'Student Name'`, `'student@example.com'`, `'0'` stats, and non-interactive `ListTile`s (`profile_screen.dart:54-206`). |

---

## 5. Existing API Endpoints

| Method & Path | Implemented Response | Error Handling |
|---------------|----------------------|----------------|
| `GET /` | `{"message": "Welcome to LearnMate AI!", "status": "Backend is running"}` | N/A |
| `GET /health` | `{"status": "healthy"}` | N/A |
| `POST /summarize-pdf` | `{"filename": file.filename, "summary": summary}` | `400` (non-PDF or empty file), `422` (`ValueError` from empty/unreadable PDF), `502` (`RuntimeError` from Gemini), `500` (unexpected) |

---

## 6. Dependencies & Purposes

### Flutter (`mobile/pubspec.yaml`)
- `flutter` (SDK): Core UI framework
- `cupertino_icons: ^1.0.8`: iOS-style icon set
- `file_picker: ^13.6.1`: Native file selection for PDFs
- `pdfx: ^2.11.1`: Pinch-to-zoom PDF rendering
- `shared_preferences: ^2.5.6`: Key-value persistence for document metadata and bookmarks
- `path_provider: ^2.1.6`: Application documents and temporary directories
- `syncfusion_flutter_pdf: ^35.1.43`: PDF text search and highlight rectangle drawing
- `http: ^1.7.0`: Multipart HTTP client to call FastAPI
- `flutter_test` & `flutter_lints: ^6.0.0` (dev): Testing and Dart linting

### Backend (`backend/venv` installed packages used by code)
- `fastapi` (`0.165.0`) + `starlette` (`1.10.0`) + `uvicorn` (`0.55.0`): Web API framework and ASGI server
- `python-multipart` (`0.0.34`): Multipart form/file upload parsing
- `pymupdf` (`2.2`): PDF parsing and page text extraction
- `google-genai` (`3.9.0`): Google Gemini API client SDK
- `python-dotenv` (`1.2.4`): `.env` loading for `GEMINI_API_KEY`
- `pydantic` (`2.14.4`): Request/schema validation

---

## 7. Data Storage & Persistence Mechanisms

- **PDF Files:** Copied into `<appDocumentsDirectory>/learnmate_pdfs/<microseconds>.pdf` via `DocumentStorageService.savePdf()` (`document_storage_service.dart:61-65`).
- **Document Metadata:** Stored in `SharedPreferences` under key `'saved_documents'` as a `List<String>` of JSON-encoded `SavedDocument` objects (`id`, `name`, `path`, `size`).
- **Bookmarks:** Stored in `SharedPreferences` under `'bookmarks_<documentId>'` as a `List<String>` of 1-indexed page numbers.
- **Temporary Highlighted PDFs:** Written to `getTemporaryDirectory()` as `learnmate_highlighted_<micros>.pdf` during search and cleaned up on new search or `dispose()`.
- **Database:** No SQLite, Hive, or backend database exists yet. Study notes, chat history, quizzes, flashcards, and study activities are not persisted.

---

## 8. Gemini Integration Workflow

1. `backend/ai_service.py` calls `load_dotenv()` on import and reads `GEMINI_API_KEY` via `os.getenv("GEMINI_API_KEY")`, raising `RuntimeError` if absent (`ai_service.py:10-16`).
2. `POST /summarize-pdf` reads uploaded bytes, extracts page-labeled text (`--- Page N ---`) via `pymupdf` (`pdf_service.py:4-42`), raising `ValueError` if no extractable text exists (e.g., scanned PDF).
3. `generate_pdf_summary(pdf_text)` sends a 6-section study-summary prompt to `gemini-3.1-flash-lite` with `ThinkingConfig(thinking_level="low")` (`ai_service.py:59-67`).
4. Errors from Gemini are wrapped in `RuntimeError` and mapped to HTTP `502` in `backend/main.py:72-76`.

---

## 9. Bugs & Incomplete Implementations

1. **Broken Widget Test (`mobile/test/widget_test.dart:16`):** References `const MyApp()` instead of `LearnMateApp`, so `flutter test` cannot compile/pass as-is.
2. **Multi-PDF Picker Note:** Verified `file_picker` `13.6.1` `FilePicker.pickFiles` supports multi-file selection natively (no `allowMultiple` parameter in v13).
3. **Unchecked JSON Decode (`mobile/lib/services/ai_summary_service.dart:33`):** `jsonDecode(response.body)` runs before checking `response.statusCode` or content type; non-JSON error pages (e.g., proxy 502) throw `FormatException` instead of a clean error message.
4. **Unused `AppTheme` Tokens (`mobile/lib/core/app_theme.dart:10-16`):** `textPrimary` is set to purple (`#8B5CF6`) and `textSecondary` to blue (`#38BDF8`); `darkTheme` does not configure `colorScheme`, `textTheme`, or `cardTheme`, causing screens to duplicate inline colors.
5. **Dead Code in Navigation (`mobile/lib/widgets/main_navigation.dart:24-34`):** `screens` contains 6 widgets for 4 tabs.
6. **Large PDF / Timeout Risk (`backend/ai_service.py`, `backend/main.py`):** No upload size cap (`MAX_UPLOAD_SIZE_MB`) and no text chunking/truncation before calling Gemini; `ai_service.py` also calls `load_dotenv()` and creates `genai.Client()` at import time (harder to test without `.env`).
7. **Missing Backend Packaging Files:** No `backend/requirements.txt` and no `backend/.env.example`.
8. **Static Screens:** `HomeScreen`, `HistoryScreen`, and `ProfileScreen` are placeholder UIs not wired to `DocumentStorageService` or real study data.

---

## 10. Security & Production-Readiness Concerns

- **API Key Protection (Verified Safe Locally):** `backend/.env` is not tracked (`git ls-files backend/.env` returned empty), is ignored by `backend/.gitignore:2`, and has never appeared in Git history (`git log --all --stat -- "*.env*"` returned empty). No Gemini API key exists in `mobile/` or `docs/`.
- **Cleartext HTTP (`mobile/android/app/src/main/AndroidManifest.xml:7`):** `android:usesCleartextTraffic="true"` and hardcoded `http://10.0.2.2:8000` (`ai_summary_service.dart:9`) work only for local Android emulator development; physical devices need configurable LAN URLs, and production requires HTTPS with cleartext disabled.
- **Permissive CORS (`backend/main.py:17-22`):** `allow_origins=["*"]` should be restricted via environment config for production.
- **Error Detail Leakage (`backend/main.py:80-83`, `ai_service.py:73-75`):** Raw Python exception strings are returned to the client in `detail`.
- **Missing Production Controls:** No authentication, no rate limiting, no file-size guard on `await file.read()`, and no Syncfusion license notice check if deploying commercially.

---

## 11. Differences Between Documentation & Actual Code

| Topic | Documentation Says | Actual Implementation |
|-------|-------------------|-----------------------|
| Root README | `README.md` at project root | Currently untracked `readme_md_project_setup_overview.md` |
| Docs filenames | `docs/PRD.md`, `docs/API_DOCUMENTATION.md`, etc. | Named `docs/prd_md_product_requirements_document.md`, `docs/api_documentation_md_fastapi_endpoints.md`, etc. |
| Directory layout | `mobile_app/` with `core/constants/`, `models/`, `providers/`; `backend/app/api/`, `schemas/`, `services/` | `mobile/` (`core/`, `screens/`, `services/`, `widgets/`) and flat `backend/*.py` |
| Backend files | `backend/requirements.txt` and `backend/.env.example` | Neither file exists yet |
| Health endpoint | `GET /health` -> `{"status": "ok", "service": "LearnMate AI Backend"}` | `GET /health` -> `{"status": "healthy"}` |
| Summarize endpoint | `POST /api/v1/summarize` returning `{document_id, title, summary, key_points, notes_markdown}` | `POST /summarize-pdf` returning `{filename, summary}` |
| Other API endpoints | `/api/v1/chat`, `/api/v1/quiz/generate`, `/api/v1/flashcards/generate`, `/api/v1/documents*`, `/api/v1/history` | Not yet implemented |
| Theme tokens | `ui_ux_guidelines` lists `#0B0F17`, `#131A26`, `#6366F1`/`#3B82F6` | Actual app & Master Instructions use `#0B0D17`, `#151827`, `#8B5CF6`, `#38BDF8` |
| Roadmap checkboxes | Phase 1–2 mark Home screen & clean UI/backend connection | Home screen is a static stub; summary uses a basic `AlertDialog` |

---

## 12. Git, GitHub & `.gitignore` Security Review

- **Branch & Remote:** Active branch `main`, tracking `origin` at `https://github.com/codebyruman/LearnMateAi.git`.
- **Secret Verification:**
  - `git ls-files backend/.env` → empty (not tracked).
  - `git check-ignore -v backend/.env` → `backend/.gitignore:2:.env`.
  - `git check-ignore -v backend/venv backend/__pycache__ mobile/.dart_tool mobile/build` → all properly ignored by `backend/.gitignore` and `mobile/.gitignore`.
- **Root `.gitignore`:** Exists as an untracked file in the root and covers `.env`, `.env.*`, `!.env.example`, `venv/`, `.venv/`, `__pycache__/`, `*.pyc`, `.dart_tool/`, `build/`, `.idea/`, `*.iml`, `.gradle/`, `local.properties`, `coverage/`.
- **Current Working Tree Notes:** Preserves modified `.idea/caches/deviceStreaming.xml`, modified `backend/.gitignore`, untracked `docs/`, untracked `readme_md_project_setup_overview.md`, and GSD/agent setup files.

---

## 13. Verification Baseline Observed

- Backend Python packages verified via `.\backend\venv\Scripts\python.exe -m pip list`.
- `flutter analyze` and `dart analyze` inside the offline sandbox did not complete within the wait window (likely waiting on Dart/Flutter tooling checks). Verification commands should be run outside the sandbox or once confirmed responsive before feature commits.

---

## 14. Recommended Development Sequence

1. **Audit Approval & Foundation Stabilization (Phase 1):**
   - Fix `mobile/test/widget_test.dart`, add `backend/requirements.txt` & `backend/.env.example`, harden `AiSummaryService` error/JSON parsing, and align docs/README naming as approved.
2. **AI Study Notes (Phase 2 — Next Milestone):**
   - Extract backend/client API config cleanly, create `StudyNote` model + persistent local storage linked by `documentId`, build a dedicated AI Study Notes screen (structured sections/Markdown, reopen saved notes, regenerate, copy, share, loading/error/empty states).
3. **Active Learning & Live Dashboard (Phase 3):**
   - Implement Chat with PDF, AI Quiz Generator, AI Flashcards, real `StudyActivity` logging for Study History, and wire Home screen quick actions/recent activity to live state.
4. **Planner, Analytics & Profile (Phase 4):**
   - Build Study Planner, Learning Analytics, and functional Profile/Settings (including configurable backend URL for LAN devices).
5. **Production Hardening (Phase 5):**
   - Cloud hosting, HTTPS (remove `usesCleartextTraffic`), Auth, Cloud DB/Storage, CORS restriction, and rate limiting.
