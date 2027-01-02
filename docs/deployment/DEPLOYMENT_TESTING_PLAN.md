# LearnMate AI — Production Deployment Testing Plan

> **Verified Current Baseline (Observed 01 January 2027):**  
> - Backend suite (`backend/test_api.py` + `backend/test_rag.py`): **35 / 35 PASSED in 2.670s**.  
> - Flutter suite (`mobile/test/`): 12 test files present (`ai_study_companion_test`, `chat_pdf_test`, `flashcards_pdf_test`, `home_redesign_test`, `library_redesign_test`, `pdf_reader_redesign_test`, `phase4_planner_analytics_profile_test`, `quiz_pdf_test`, `splash_screen_test`, `study_history_home_test`, `study_notes_test`, `widget_test`) — verified passing prior to Phase 0 audit and must remain green across all migration phases.

---

## 1. Regression Gates (Must Pass After Every Phase)

| Gate | Command | Required Pass Criteria |
|---|---|---|
| **Backend Unit & RAG Suite** | `python -m unittest discover -s . -p "test_*.py" -v` (in `backend/`, Python 3.12 CI + 3.14 local) | 100% of existing 35 tests + all new cloud adapter/auth tests pass (`0` skipped). |
| **Backend Compilation & Lean Import** | `python -m py_compile` on `backend/*.py`, `backend/models/*.py`, `backend/rag/*.py` with `VECTOR_BACKEND=pgvector` & no `chromadb` installed | Zero `ImportError` when running Vercel production `requirements.txt`. |
| **Flutter Static Analysis** | `flutter analyze --no-pub` | `No issues found!`. |
| **Flutter Widget & Service Suite** | `flutter test --no-pub --timeout 20s` | All existing 50+ widget/service tests + new Auth/Sync tests pass. |

---

## 2. Cloud Migration & Security Test Matrix (New Tests Required)

### A. Authentication, JWT & Cross-User Isolation
1. **Unauthenticated Production Fail-Closed:** Set `APP_ENV=production`; call `/health` (`200`), then call `/summarize-pdf`, `/chat-pdf`, `/study-companion`, `/quiz-pdf`, `/flashcards-pdf`, `/rag/documents/index`, `/rag/documents/{id}/status`, `/rag/ask`, `DELETE /rag/documents/{id}` without Bearer token -> **every endpoint returns `401`**.
2. **`X-User-Id` Reject Verification:** Send `X-User-Id: victim_user` with no valid JWT (or alongside User A's JWT) when `APP_ENV=production` -> verify identity resolves strictly from JWT `sub` (`user_a`) or returns `401`/`403`; User A can **never** read/query/delete User B's `documents`, `document_chunks`, or `user-pdfs` objects.
3. **PostgreSQL RLS Direct Bypass Check:** Query `document_chunks`, `study_notes`, `bookmarks`, `chat_messages`, and `match_document_chunks(...)` via Supabase PostgREST directly using User A's JWT -> assert `0` rows returned for User B's records.
4. **Storage Cross-Tenant Block:** Attempt `GET`/`UPLOAD`/`DELETE` on `user-pdfs/<user_b_uuid>/doc.pdf` authenticated as `user_a` -> verify HTTP `403`/`404` policy rejection.
5. **Token Expiry & Refresh (Flutter):** Force access token expiry in `supabase_flutter`, trigger RAG question -> confirm automatic refresh token renewal succeeds transparently without logging student out.

### B. `PgVectorStore` & RAG Parity Tests
1. **Calibration Parity Test:** Index the Phase 2.1 5-page benchmark PDF into `PgVectorStore` using `gemini-embedding-001` (`768` dims) and run all 10 benchmark queries (`P1`–`P5`, multi-page OS, 4 off-topic queries):
   - Verify cosine similarity matches `ChromaVectorStore` within `<= 0.001`.
   - Verify off-topic queries return `grounded=False` and `sources=[]`.
   - Verify multi-page query cites exact pages `[1, 3]`.
2. **Selective HNSW Post-Filter Accuracy Test:** Index **10 distinct multi-page PDFs** for the same user, then query an unmentioned detail in the smallest PDF -> confirm `match_document_chunks` does **not** return `0` hits due to HNSW global top-k exhaustion across other documents.
3. **Duplicate Skip & Atomic Re-Index:** Re-upload identical `content_hash` -> `status="cached"` (zero `embed_documents` calls). Modify PDF + `force_reindex=true` and simulate Postgres failure midway -> assert prior chunks remain intact cleanly.
4. **Chunk Limit & Magic-Byte Reject:** Upload non-PDF renamed `.pdf`, empty file, >20 MB file, and >1,500-chunk PDF -> verify HTTP `400`/`413`/`422`.

### C. Vercel Deployment & Payload Bypass Integration Tests
1. **Bundle Size CI Check:** Build Python `3.12` virtual environment strictly from Vercel `requirements.txt` -> verify total uncompressed `site-packages` + `backend/` < **250 MB** (leaving wide margin under Vercel's 500 MB cap).
2. **Vercel Preview Smoke & Timeout Test:**
   - Deploy to Vercel Preview URL.
   - `GET /health` -> `200`.
   - Upload a **12 MB PDF** (`> 4.5 MB` Vercel body cap!) from Flutter to Supabase Storage (`user-pdfs`), trigger `/rag/documents/index`, `/study-companion`, `/quiz-pdf` (`count=25`), `/flashcards-pdf` (`count=25`), `/rag/ask` with `storage_path` -> confirm **zero `413 FUNCTION_PAYLOAD_TOO_LARGE` errors** and full completion within Vercel's `300s` budget.
3. **Citation Jump & Document Deletion E2E (Physical Device / Emulator):**
   - Tap `[Page 4]` citation chip in `ChatPdfScreen` and Topic `[Page 2]` in `AiStudyCompanionScreen` -> confirm `PdfPreviewScreen` jumps directly to exact 1-based page.
   - Delete document from `LibraryScreen` -> verify local file deleted, `SharedPreferences` cleared, Supabase `documents` + `document_chunks` rows removed (`0` chunks left), and Storage PDF object deleted (`200`).
4. **Supabase Paused / Offline Recovery Simulation:** Simulate HTTP `503` (Supabase paused) and airplane mode -> confirm `ApiConstants.connectionException` / friendly error banner displays clearly and offline delete queue reconciles once reconnected.
