# LearnMate AI — Production Deployment Architecture

> **Audit Scope:** Phase 0 Read-Only Production Deployment Readiness Audit (Gravitas Architecture + Ponytail Full Codebase Verification)  
> **Target Budget:** ₹0 / month (Personal / Early Portfolio Tier: Vercel Hobby + Supabase Free + Google Gemini AI Studio Free)  
> **Frontend:** Flutter Android Mobile App (`mobile/`) — no Next.js, React, or separate web frontend  

---

## 1. Unified Architecture Summary

LearnMate AI transitions from a **local-emulator single-student prototype** (`http://10.0.2.2:8000` + `SharedPreferences` + local `backend/data/chroma/`) to a **stateless, multi-user cloud architecture** preserving the existing Flutter mobile UI and all 11 existing FastAPI capabilities:

```text
+-------------------------------------------------------------------+
|               Flutter Android App (mobile/lib/)                   |
|  - Supabase Auth (PKCE + auto-refresh JWT, Email / Google OAuth)  |
|  - Local PDF Render & Search (pdfx + syncfusion_flutter_pdf)      |
|  - Local Cache + Cloud Sync (documents, bookmarks, notes, chats,  |
|    quizzes, flashcards, study history, study planner, profile)    |
+-------+-------------------------+-------------------------+-------+
        |                         |                         |
        | 1. Auth + CRUD (RLS)    | 2. Private PDF Upload   | 3. AI / RAG Requests
        |    HTTPS + User JWT     |    Signed/JWT Storage   |    HTTPS + Bearer JWT
        v                         v                         v
+---------------------+   +------------------+    +-------------------------+
|    Supabase Auth    |   | Supabase Storage |    | Vercel Serverless       |
|  (JWKS RS256/ES256) |   | Private Bucket:  |    | FastAPI (Python 3.12)   |
+----------+----------+   | "user-pdfs"      |    | backend/main.py         |
           |              +--------+---------+    +------------+------------+
           |                       ^                           |
           |                       | 4. Fetch PDF bytes        |
           |                       +---------------------------+
           |                       (only when storage_path sent)
           |                                                   |
           |              5. PostgREST + RPC (User JWT)        | 6. Gemini SDK
           v              over HTTPS (httpx)                   v
+--------------------------------------------+    +-------------------------+
|     Supabase PostgreSQL + pgvector         |    | Google Gemini API       |
|  - profiles, documents, bookmarks          |    | - gemini-3.1-flash-lite |
|  - study_notes, chat_messages              |    | - gemini-embedding-001  |
|  - quizzes, quiz_attempts, flashcards      |    |   (768 dims MRL)        |
|  - study_activities, study_tasks           |    +-------------------------+
|  - document_chunks (vector(768) + HNSW)    |
+--------------------------------------------+
```

---

## 2. Why Key Architectural Choices Were Selected (Cross-Validated)

| Decision Area | Initial / Naive Assumption | Verified Source + Platform Reality | Final Unified Design |
|---|---|---|---|
| **Vector Database** | Keep `chromadb==1.5.9` on Vercel | `backend/venv/Lib/site-packages` measures **554.97 MB** (`chromadb` + `kubernetes` + `onnxruntime` + `numpy` alone account for **~318 MB**), breaching Vercel's **500 MB** uncompressed limit, plus Vercel storage is read-only/ephemeral. | Replace `ChromaVectorStore` with `PgVectorStore` implementing the existing `VectorStore` ABC (`backend/rag/vector_store.py`) and drop `chromadb` from Vercel dependencies (drops bundle to **~145–165 MB**). |
| **Postgres Client from Vercel** | Direct SQL via `psycopg3` | Raw TCP Postgres connections across Vercel serverless cold starts risk connection-pool saturation on Supabase Free Nano (0.5 GB RAM) and require Transaction Pooler (`:6543`) `prepare_threshold=0` workarounds. | Use **Supabase PostgREST + SQL RPC via `httpx`** (already in `backend/requirements.txt`). Speaks stateless HTTPS, forwards the user's verified Supabase JWT, and enforces PostgreSQL RLS (`auth.uid()`) automatically. |
| **PDF Upload Path** | Send `UploadFile` (`<= 20 MB`) directly to Vercel FastAPI | Vercel Hobby enforces a **4.5 MB** default HTTP request body limit (`413 FUNCTION_PAYLOAD_TOO_LARGE`). LearnMate currently allows `MAX_UPLOAD_SIZE_MB=20` in `backend/main.py`. | Upload PDFs directly from Flutter to private **Supabase Storage** (`user-pdfs`, free limit **50 MB/file**), then pass `storage_path` + `document_id` to FastAPI. Keep small `file` multipart (`<= 4 MB`) optional for local tests. |
| **Authentication** | Gate `X-User-Id` via `APP_ENV` | `backend/main.py:141-142` returns `"local_default"` when `X-User-Id` is omitted even if `APP_ENV=production`, and `/summarize-pdf` / `/chat-pdf` ignore `_resolve_user_id` completely. | Enforce Supabase JWT verification via JWKS (`/.well-known/jwks.json`) on **all** non-health FastAPI endpoints in non-dev environments (`APP_ENV=production` fail-closed). |
| **CORS** | Configure `ALLOWED_ORIGINS` | `backend/.env.example` declares `ALLOWED_ORIGINS=*`, while `backend/main.py:48-55` hardcodes `allow_origins=["*"]` and ignores the env var. | Parse `ALLOWED_ORIGINS` strictly in `backend/main.py` and keep mobile native clients operating with Bearer JWT headers (not cookie auth). |
| **Flutter Offline / Feature Preservation** | Rewrite app state around network-only calls | Mobile already has polished local persistence (`DocumentStorageService`, `StudyNotesStorageService`, `ChatStorageService`, `QuizStorageService`, `FlashcardsStorageService`, `StudyHistoryService`, `StudyPlannerStorageService`, `ProfileStorageService`). | Adopt **local cache + Supabase cloud sync** by `document_id` (UUID), keeping PDF rendering (`pdfx`) and search (`syncfusion_flutter_pdf`) instant offline from local cached file. |

---

## 3. Component Responsibility Matrix

### A. Flutter Android Client (`mobile/`)
- **Preserved unchanged (UI/UX):** Warm Scholar Light theme (`app_theme.dart`), animated `SplashScreen`, 4-tab `MainNavigation`, all screens (`HomeScreen`, `LibraryScreen`, `PdfPreviewScreen`, `ChatPdfScreen`, `QuizPdfScreen`, `FlashcardsPdfScreen`, `AiStudyCompanionScreen`, `HistoryScreen`, `StudyPlannerScreen`, `LearningAnalyticsScreen`, `ProfileScreen`), citation navigation, and `LmMarkdownText`.
- **New/Updated responsibilities:**
  - Authenticate student via `supabase_flutter` (PKCE flow, auto-refreshing JWT).
  - Sign in screen / session gate before `MainNavigation` when cloud auth is enabled.
  - Upload imported PDFs to Supabase Storage bucket `user-pdfs/{user_id}/{document_id}.pdf` and persist local file copy for offline `PdfViewPinch` + `syncfusion_flutter_pdf` search.
  - Attach `Authorization: Bearer <access_token>` on all FastAPI requests (`AiSummaryService`, `AiChatService`, `AiQuizService`, `AiFlashcardsService`).
  - Pass `storage_path` + `document_id` instead of >4.5 MB multipart PDF uploads when targeting cloud backend.
  - Sync CRUD records (`documents`, `bookmarks`, `study_notes`, `chat_messages`, `quizzes`, `quiz_attempts`, `flashcards`, `study_activities`, `study_tasks`, `profiles`) with Supabase PostgreSQL.

### B. Vercel Serverless FastAPI Backend (`backend/`)
- **Preserved contracts:** All endpoints (`/health`, `/summarize-pdf`, `/study-companion`, `/chat-pdf`, `/quiz-pdf`, `/flashcards-pdf`, `/rag/documents/index`, `/rag/documents/{document_id}/status`, `/rag/ask`, `/rag/documents/{document_id}`) keep identical JSON response shapes.
- **Adapted internals:**
  - Accept either `storage_path` (downloads authorized user PDF bytes from Supabase Storage) or small `file` upload (`<= 4 MB` on Vercel).
  - Replace `X-User-Id` trust with mandatory verified Supabase JWT dependency (`Depends(get_current_user)`).
  - Select `VectorStore` implementation via backend env/factory: `ChromaVectorStore` for local/offline dev/tests (`VECTOR_BACKEND=chroma`), `PgVectorStore` for Supabase production (`VECTOR_BACKEND=pgvector`).
  - Hold zero server-side state across requests: no module-level persistent file paths on Vercel.

### C. Supabase Platform (Free Tier)
- **Supabase Auth:** Manages accounts, password hashing, Google OAuth, PKCE tokens, and `.well-known/jwks.json`.
- **Supabase Storage (`user-pdfs`):** Private bucket scoped by `(storage.foldername(name))[1] = auth.uid()::text`.
- **Supabase PostgreSQL + `pgvector`:** Single durable source of truth for user data + `document_chunks` (`vector(768)` HNSW index), enforced at the database engine layer by Row Level Security (RLS).

### D. Google Gemini Developer API (Backend-Only)
- **`gemini-3.1-flash-lite`:** Summarization, Study Companion structured extraction, dynamic Quiz/Flashcard generation (`1–50`), grounded RAG answering.
- **`gemini-embedding-001` (`output_dimensionality=768`):** `RETRIEVAL_DOCUMENT` batching for indexing + `RETRIEVAL_QUERY` for RAG queries and Study Companion topic-to-page lookup.
- **Security:** `GEMINI_API_KEY` remains strictly inside Vercel server environment variables and `backend/.env` (gitignored); never shipped in Flutter APKs or Dart code.
