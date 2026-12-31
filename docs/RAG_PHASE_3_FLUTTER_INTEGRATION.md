# LearnMate AI — Phase 3: Flutter Ask Your PDF + Source Citations

> **Status:** Implemented & Verified (Flutter Mobile App + Live Emulator E2E)  
> **Scope:** Upgraded existing `ChatPdfScreen`, `AiChatService`, `ChatMessage`, `DocumentStorageService`, `LibraryScreen`, and `PdfPreviewScreen` to use persistent RAG indexing, grounded Q&A, clickable page citations, and synced deletion cleanup.

---

## 1. Files Created & Modified

### Modified Flutter Files
| File | Responsibility & Changes |
|---|---|
| `mobile/lib/models/chat_message.dart` | Added `RagSourceReference` (`documentId`, `pageNumber`, `pageEnd`, `chunkIndex`, `excerpt`, `similarity`, `pageLabel` supporting single pages and ranges) and optional `grounded` (`true` default) + `sources` (`[]` default) fields on `ChatMessage` while preserving legacy JSON compatibility. |
| `mobile/lib/services/ai_chat_service.dart` | Added `RagIndexStatus`, `RagIndexResult`, `RagAnswerResult`, `getDocumentStatus()`, `indexDocument()`, `askWithRag()` (transparent auto-index retry on `404`/`422`), `deleteIndexedDocument()`, and offline `SharedPreferences` `pending_rag_deletes` queue + `flushPendingDeletions()`. Retained `askPdfQuestion()` for backward compatibility. |
| `mobile/lib/services/document_storage_service.dart` | Hooked `AiChatService.deleteIndexedDocument(documentId)` inside `deleteDocument()` and returned `Future<bool>` indicating whether backend RAG cleanup succeeded (`false` when queued offline). |
| `mobile/lib/screens/library/library_screen.dart` | Updated `removeDocument()` to report clearly when local removal succeeded offline while backend RAG cleanup is pending reconnection. |
| `mobile/lib/screens/pdf_preview/pdf_preview_screen.dart` | Added optional `initialPage` parameter (`default = 1`), passed `initialPage` to `PdfControllerPinch`, clamped out-of-range page references safely (`1..totalPages`) with snackbar notification, and wired `onJumpToPage` into `ChatPdfScreen` launches from the reader. |
| `mobile/lib/screens/chat_pdf/chat_pdf_screen.dart` | Integrated live RAG indexing lifecycle (`checking` -> `indexing` -> `ready` / `failed` with `Retry Index` and `Re-index`), `POST /rag/ask` invocation, `grounded=false` amber banner (`LearnMate AI · Not in PDF`, zero citations), interactive `Sources` citation chips (`[Page X]` / `[Pages X-Y]`), and `didUpdateWidget` document isolation. |
| `mobile/test/chat_pdf_test.dart` | Expanded from 4 to 8 tests covering `RagSourceReference`, `AiChatService` (`404` auto-index + retry, offline delete queue + flush), `ChatPdfScreen` (indexing error/retry, grounded citations navigation, ungrounded display, cross-document isolation), and `PdfPreviewScreen` `initialPage` clamping. |

### Backend Bug Fix Discovered & Documented During Phase 3 Integration
- **`backend/rag/retrieval_service.py` & `backend/test_rag.py`:** Live emulator testing hit a cold-start `threading.Lock` deadlock on `RagService._init_lock` when `RagService.vector_store` accessed `self.embedding_service` while already holding non-reentrant `_init_lock`. Switched `_init_lock` to `threading.RLock()`, resolved `self.embedding_service` prior to acquiring `_init_lock`, and added a cold-start `RagService()` unit test in `backend/test_rag.py`.
- *Note:* Existing retrieval thresholds, endpoints, and summarization/quiz/flashcard contracts remained untouched.

---

## 2. API Integration & Indexing Lifecycle

1. **Pre-Flight Check (`GET /rag/documents/{document_id}/status`):** On opening `ChatPdfScreen` for a document (`SavedDocument.id`), Flutter queries index status.
   - If `indexed && compatible`, enters **`ready`** (`Indexed (cached) · N chunks ready`) with zero PDF re-upload.
   - Otherwise calls **`POST /rag/documents/index`** uploading the local `.pdf` once (`document_id`, `force_reindex`).
   - Sends `X-User-Id: local_default` only when `kDebugMode == true`.
2. **Error & Retry States:** Timeouts, connection drops, or `422`/`429`/`502`/`503` responses display a compact retry bar (`Retry Index`) without crashing.
3. **Ask Your PDF (`POST /rag/ask`):** Sends `{document_id, question, history (last 10 messages), top_k: 5}`.
   - If backend returns `404` (index missing, e.g., server restarted with ephemeral storage or wiped) or `422` (embedding version mismatch), `AiChatService.askWithRag` transparently indexes and retries once.
   - Responses with `grounded: true` display `LearnMate AI` + clickable `Sources` `ActionChip`s (`Page 2`, `Pages 4-5`).
   - Responses with `grounded: false` display `LearnMate AI · Not in PDF` in amber (`AppTheme.pastelAmber` / `AppTheme.warning`) and never attach citations.
4. **Synced Deletion:** `DocumentStorageService.deleteDocument` deletes local files and `SharedPreferences` keys, calls `DELETE /rag/documents/{document_id}`, and queues failed remote deletions in `pending_rag_deletes` (`SharedPreferences`) for automatic flushing via `flushPendingDeletions()` on the next backend call.

---

## 3. Citation Page Navigation

- Tapping any `[Page N]` chip:
  - **When `ChatPdfScreen` was opened from `PdfPreviewScreen`:** Pops back to the already-open viewer and invokes `onJumpToPage(page)`, animating the existing `PdfControllerPinch` smoothly to that 1-based page.
  - **When opened from Home, Quick AI Studio, or Library:** Pushes `PdfPreviewScreen(initialPage: targetPage)` using the existing viewer implementation.
- **Range Safety:** Any `pageNumber < 1` normalizes to `1`, and `PdfPreviewScreen.onDocumentLoaded` clamps `initialPage` cleanly to `1..document.pagesCount`, displaying a notice snackbar if a cited page exceeded document bounds.

---

## 4. Verification & Test Results

### Automated Checks (Ran After Final Code Edits)
- **Flutter Static Analysis (`flutter analyze --no-pub`):** `No issues found! (ran in 6.4s)`
- **Flutter Test Suite (`flutter test --no-pub --timeout 20s`):** **47/47 PASSED** across all 12 test files (`ai_study_companion_test`, `chat_pdf_test`, `flashcards_pdf_test`, `home_redesign_test`, `library_redesign_test`, `pdf_reader_redesign_test`, `phase4_planner_analytics_profile_test`, `quiz_pdf_test`, `splash_screen_test`, `study_history_home_test`, `study_notes_test`, `widget_test`).
- **Backend Test Suite (`.\venv\Scripts\python.exe -m unittest discover -s . -p "test_*.py" -v`):** **34/34 PASSED in `4.225s`** (18 existing tests in `test_api.py` + 16 RAG tests in `test_rag.py` including cold-start deadlock fix).

### Live Android Emulator Verification (`Pixel_9_Pro_2` + Local FastAPI `0.0.0.0:8000`)
| Scenario | Observed Result |
|---|---|
| Indexing failure & Retry UX | Observed timeout/offline banner with `Retry Index`; tapping `Retry Index` triggered `GET /status` (`200`) -> `POST /rag/documents/index` (`200`) -> **`Indexed · 4 chunks ready`** (`sample.pdf`). |
| Grounded question + citations | Asked `"Where should ap_bookmark.IFD be placed?"` -> `POST /rag/ask` (`200`) -> answered `(Page 4)` with `[Page 2]`, `[Page 3]`, `[Page 4]` citation chips. |
| Citation tap -> PDF viewer page | Tapping `[Page 4]` opened `PdfPreviewScreen` directly on **`Page 4 of 4`** centered on the matching section (`Designs subdirectory`). |
| Unrelated question (`grounded=false`) | Asked `"What is the recipe for chocolate cake?"` -> `POST /rag/ask` (`200`) -> rendered **`LearnMate AI · Not in PDF`** with `"Your uploaded PDF does not appear to contain relevant information to answer this question."` and zero citation chips. |
| Re-opening already-indexed PDF | Reopening `sample.pdf` showed **`Indexed (cached) · 4 chunks ready`** (`GET /status` returned `indexed=true` with zero re-index request) and preserved persisted RAG/ungrounded history. |
| Document switching & legacy compatibility | Switched to `Drug_Repurposing_with_AI_Poster.pdf` (`Indexed · 1 chunk ready`): kept its own earlier chat messages cleanly isolated with zero leakage from `sample.pdf`. |
| Deletion & Existing Features | Tested offline delete queuing + recovery, `DocumentStorageService.deleteDocument` cascade, Study Companion, Quiz (`1–50`), and Flashcards (`1–50`) via automated unit/widget test suites (`47/47` Flutter, `34/34` Python). *(Live emulator delete was skipped on existing user PDFs to avoid deleting local user library files.)* |

---

## 5. Known Limitations

1. **Multiline Composer Enter Key on Android:** Because the chat `TextField` sets `minLines: 1, maxLines: 4`, Android soft keyboards insert a newline on hardware/IME Enter (`KEYCODE_ENTER`) and submit via the Send `IconButton` (which meets 48x48dp touch accessibility).
2. **Offline Deletion Pending Queue:** If a student deletes a PDF while offline, local storage is cleared immediately and backend vector cleanup is deferred to `pending_rag_deletes` until the next `ChatPdfScreen` / RAG backend interaction succeeds.
3. **Quiz / Flashcards / Study Companion RAG Extension Deferred to Phase 4:** As scoped, only Ask Your PDF (`ChatPdfScreen`) uses `/rag/*` in Phase 3; long-document stratified RAG integration for Quiz (`1–50`), Flashcards (`1–50`), and Companion topic links remains scoped for Phase 4.
