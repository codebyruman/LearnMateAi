# LearnMate AI — Production Deployment Readiness Audit

> **Audit Date:** 01 January 2027  
> **Overall Status:** **NOT READY FOR PUBLIC PRODUCTION AS-IS** -> **VIABLE (`READY WITH CHANGES`)** after phased hardening, `pgvector` adapter swap, Supabase Auth/Storage integration, and Vercel runtime adaptation.  
> **Baseline Verification Verified During Audit:** `backend` test suite **35/35 PASSED in 2.670s** (`test_api.py` + `test_rag.py`).

---

## 1. Component Readiness Verdicts

| Component | Verdict | Primary Evidence & Blocking Gaps |
|---|---|---|
| **Core AI & RAG Logic** (`ai_service.py`, `pdf_service.py`, `ingestion_service.py`, `embedding_service.py`, `retrieval_service.py`) | **READY WITH CHANGES** | Grounded RAG thresholds calibrated (`0.52` / `0.56` / `0.07`), fail-closed JSON handling, dynamic `1–50` quiz/flashcard dedup, and stratified chunking work and pass 35/35 tests. Must mitigate sequential 9-call Gemini RPM/timeout risk on Free Tier. |
| **Vector Store (`ChromaVectorStore`)** (`backend/rag/vector_store.py`) | **BLOCKED (for Vercel)** / **NOT RECOMMENDED (for Multi-Instance Prod)** | Persists local SQLite/HNSW to `backend/data/chroma/` (lost on Vercel ephemeral filesystem) and bloats dependencies to **554.97 MB** (`> 500 MB` Vercel limit). Clean `VectorStore` ABC already exists for `PgVectorStore` swap. |
| **FastAPI Hosting on Vercel** (`backend/main.py`, `backend/requirements.txt`) | **READY WITH CHANGES** | Missing Vercel Python 3.12 entrypoint config (`vercel.json` / `pyproject.toml`), misses `ALLOWED_ORIGINS` env parsing, imports ChromaDB (`554.97 MB`), and accepts `UploadFile` up to `20 MB` directly despite Vercel's **4.5 MB** default body cap. |
| **Authentication & API Authorization** (`backend/main.py`) | **BLOCKED** | `_resolve_user_id` (`main.py:135-153`) returns `"local_default"` when `X-User-Id` is omitted even if `APP_ENV=production`; `/summarize-pdf` and `/chat-pdf` lack identity checks completely; zero per-user rate limiting; `GEMINI_API_KEY` quota open to anyone if deployed directly. |
| **Supabase Database & Storage** (Not yet created) | **READY WITH CHANGES** | Currently zero remote DB/storage integration; all 10 persistence domains sit in local `SharedPreferences` + app storage. Target Supabase Free limits fit personal/early usage subject to 7-day inactivity pause policy. |
| **Flutter Android Client** (`mobile/`) | **READY WITH CHANGES** | Hardcodes `http://10.0.2.2:8000` (`ApiConstants.defaultBaseUrl`), enables `android:usesCleartextTraffic="true"`, uses default `applicationId = "com.example.mobile"` and debug release signing (`mobile/android/app/build.gradle.kts`), generates local microsecond IDs (`SavedDocument.id`), and lacks Supabase Auth UI/session handling. |

---

## 2. Exact Codebase Audit Findings (Local & Emulator Dependencies)

### A. Backend (`backend/`)
1. **Unprotected Auth Bypass & Open Endpoints (`backend/main.py`):**
   - `main.py:141-142`: `_resolve_user_id(None)` returns `"local_default"` regardless of `APP_ENV`.
   - `main.py:156` (`POST /summarize-pdf`) and `main.py:281` (`POST /chat-pdf`) do not call `_resolve_user_id` at all.
   - `main.py:48-55`: `allow_origins=["*"]` hardcoded; `ALLOWED_ORIGINS` from `backend/.env.example` is never read.
   - Zero rate limiting on expensive Gemini endpoints (`quiz-pdf` 1–50 items, `flashcards-pdf` 1–50 items, `study-companion` up to 8 chunks + summary + 5 embeddings, `rag/documents/index`).
2. **Ephemeral / Local Filesystem & Process Assumptions:**
   - `backend/rag/vector_store.py:16-18`: `_default_chroma_dir()` resolves to `backend/data/chroma/`.
   - `backend/rag/retrieval_service.py:55-68`: `RagService._init_lock` uses `threading.RLock()` and `_doc_locks` in RAM, protecting single-process Uvicorn only — ineffective across serverless containers.
   - `backend/main.py:37`: `rag_service = RagService()` instantiated at module load.
3. **Vercel Runtime & Package Size Blockers:**
   - `backend/venv` runs **Python 3.14.10**; Vercel defaults to **Python 3.12**.
   - Measured `backend\venv\Lib\site-packages` = **554.97 MB** (`kubernetes` 116.01 MB, `pymupdf` 104.45 MB, `chromadb_rust_bindings` 60.46 MB, `onnxruntime` 52.48 MB, `numpy`+libs 51.61 MB, `google` 20.05 MB, `grpc` 13.22 MB). Removal of `chromadb` cuts **>318 MB**, solving the 500 MB Vercel cap.
4. **Payload Limit & Timeout Risks:**
   - `backend/main.py:34`: `MAX_UPLOAD_SIZE_BYTES` defaults to **20 MB**, exceeding Vercel's **4.5 MB** default body cap on all 6 PDF upload endpoints.
   - `backend/ai_service.py:678`: `MAX_COMPANION_CHUNKS = 8` executes up to `8` sequential `_summarize_chunk_digest` calls + `1` JSON synthesis call + `1` RAG index batch + `5` topic query embeddings = **up to 15 Gemini requests in one `/study-companion` call** (`~60-180s`, risky for Gemini Free `5-15 RPM` limits).
   - `backend/ai_service.py:21`: Module import raises `RuntimeError("GEMINI_API_KEY is missing from .env")` immediately if env var is unset; acceptable on Vercel if env var is configured, breaks import-only unit tests if unset without mocking.

### B. Flutter Mobile (`mobile/`)
1. **Emulator-Only Networking & Insecure Cleartext Config:**
   - `mobile/lib/core/constants/api_constants.dart:8`: `defaultBaseUrl = 'http://10.0.2.2:8000'`.
   - `mobile/lib/screens/profile/profile_screen.dart:629`: Hint text explicitly instructs emulator/LAN HTTP URLs (`http://10.0.2.2:8000`).
   - `mobile/android/app/src/main/AndroidManifest.xml:7`: `android:usesCleartextTraffic="true"` must be disabled (`false` or debug-only manifest) for Play Store / HTTPS production.
2. **Android Packaging Placeholders (`mobile/android/app/build.gradle.kts`):**
   - `namespace = "com.example.mobile"` and `applicationId = "com.example.mobile"` (`lines 8, 19`). Must be changed to a unique package ID before release or Google OAuth deep-link registration.
   - `buildTypes.release` currently uses `signingConfig = signingConfigs.getByName("debug")` (`lines 31-35`).
3. **100% Local Persistence Keys (`SharedPreferences` + App Docs):**
   - Files: `<appDocumentsDir>/learnmate_pdfs/<microseconds>.pdf` (`document_storage_service.dart:62-66`) + temp search highlights in `getTemporaryDirectory()` (`pdf_preview_screen.dart:301`).
   - `SharedPreferences` keys found across 8 services:
     - `saved_documents` + `bookmarks_<documentId>` (`document_storage_service.dart`)
     - `study_note_<documentId>` (`study_notes_storage_service.dart`)
     - `chat_history_<documentId>` (`chat_storage_service.dart`)
     - `quiz_questions_<documentId>` + `quiz_attempts_<documentId>` (`quiz_storage_service.dart`)
     - `flashcards_<documentId>` (`flashcards_storage_service.dart`)
     - `study_activities` (`study_history_service.dart`, capped at 50 entries)
     - `study_planner_tasks` (`study_planner_storage_service.dart`)
     - `user_profile_settings` (`profile_storage_service.dart`)
     - `pending_rag_deletes` (`ai_chat_service.dart`)
   - Note: `SavedDocument.id` uses `DateTime.now().microsecondsSinceEpoch.toString()` (`document_storage_service.dart:77`). While allowed by `_SAFE_ID_PATTERN`, migrating new cloud documents to UUIDv4 avoids multi-device collisions while remaining valid under `[A-Za-z0-9_-]{1,128}`.
4. **Development Identity Header (`X-User-Id`):**
   - Sent conditionally under `kDebugMode` in `ai_chat_service.dart:85`, `ai_summary_service.dart:38`, `ai_quiz_service.dart:53`, `ai_flashcards_service.dart:50`. Replaced by `Authorization: Bearer <supabase_jwt>` in production.

### C. Repo Hygiene Note (Observed in Workspace)
- Untracked sample PDF `backend/bfs-dfs_traversal.pdf` exists in working tree; must remain excluded from git commits.
- Documentation drift: `docs/database_schema_md_data_models_relationships.md` predates Phases 3–4 (does not yet cover `document_chunks`, `StudyTopic`, or `StudyTask`). Addressed cleanly in `docs/deployment/SUPABASE_DATABASE_DESIGN.md` without modifying legacy docs.

---

## 3. Free-Tier Economics & Surprise Billing Audit (₹0 / month)

| Service | Free Tier Allowance | Hard Cap / Pause Policy | Surprise Cost Risk | Mitigation |
|---|---|---|---|---|
| **Vercel Hobby** | 100 GB bandwidth/mo, 1M invocations/mo, 4 active CPU-hrs/mo, 360 GB-hrs RAM/mo, 300s max duration, 500 MB function bundle | Personal/non-commercial use only. Exceeding limits **pauses features/deployments** rather than auto-billing unless paid add-ons or Pro trial enabled. | **₹0** unless upgraded to Pro. | Keep on Hobby plan without adding a credit card; shed `chromadb` bundle bloat; bypass 4.5 MB payload cap via Supabase Storage. |
| **Supabase Free** | 500 MB Postgres DB, 1 GB File Storage (50 MB max/file), 5 GB cached + 5 GB uncached egress, 50,000 MAU, 2 active projects | **Auto-pauses after 7 days of inactivity** (manual Dashboard restore preserves data up to 1 yr). **No automated backups** on Free Tier. Hard quotas block/throttle rather than overage-bill when spend cap / free org limits hold. | **₹0** (no credit card required for Free organization). | Keep only 1 active project; store PDFs in Storage (1 GB), compressed metadata/vectors in DB (500 MB); export SQL dumps manually (`pg_dump`) periodically; add friendly `503` UI message if project is paused. |
| **Google Gemini API (AI Studio Free)** | Free input/output tokens for `gemini-3.1-flash-lite` and `gemini-embedding-001`; baseline ~100 RPM / ~30k TPM / ~1k RPD for embeddings; ~5–15 RPM conservative cap on Flash-Lite free tier | Returns **HTTP `429 RESOURCE_EXHAUSTED`** when exceeded (never auto-charges unless Cloud Billing is linked to the GCP project). **Privacy caveat:** Free-tier prompts/PDF snippets may be reviewed by Google / used to improve models. | **₹0** strictly while **no Cloud Billing account** is linked. Do **NOT** link billing during ₹0/mo personal phase; inform users in privacy notice or upgrade to paid Tier 1 (`$0.15/1M` embed tokens) before public launch. | Keep `content_hash` skip-reindexing; rate-limit per user in FastAPI; handle HTTP `429` cleanly in Flutter (`Retry-After` guidance); reduce sequential Study Companion calls when approaching RPM caps. |

---

## 4. Existing Functionality Requiring Zero Regression

All 12 existing capabilities verified in code and docs must remain intact after migration:
1. Multi-PDF import (`PdfService.pickPdfs`)
2. Permanent local PDF viewing & pinch-to-zoom (`pdfx`)
3. Per-document bookmarks (`DocumentStorageService.toggleBookmark`)
4. In-PDF text search & yellow highlighting (`syncfusion_flutter_pdf`)
5. Legacy `/summarize-pdf` markdown summary contract
6. Structured AI Study Companion + YouTube topic searches + clickable `[Page X]` links
7. RAG Ask Your PDF + `grounded=false` honest refusal + clickable citation chips
8. Dynamic AI Quiz (`1–50`) with score tracking & attempts history
9. Dynamic AI Flashcards (`1–50`) with flip UX & mastery toggles
10. Chronological Study History & Learning Analytics day-streak computation
11. Study Planner tasks & Profile preferences
12. Cascading document deletion (local + remote chunks + pending retry queue)
