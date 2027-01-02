# LearnMate AI — Phase 2 FastAPI Backend Integration: Master Implementation Plan

> **Task Mode:** Planning Only (Gravitas Architecture + Ponytail Full Codebase Alignment)  
> **Target Environment:** Vercel Serverless FastAPI (`Python 3.12`) + Supabase (`learnmate-ai-app`, Mumbai) + Google Gemini API Free Tier (`₹0/month`)  
> **Phase 1 Prerequisite Status:** **PASSED** (`verification_status: PASSED`, 11 RLS tables, `extensions.vector(768)`, `match_document_chunks`, `replace_document_chunks`, `delete_document_chunks`, private `user-pdfs` Storage bucket).

---

## 1. Existing Backend Architecture Summary (Verified)

Current modules inside `backend/`:
- `backend/main.py` (`682` lines): FastAPI `1.0.0`, hardcodes `allow_origins=["*"]`, instantiates module-level `rag_service = RagService()`, enforces `MAX_UPLOAD_SIZE_BYTES` (`20 MB` default), and exposes `11` application endpoints (`/`, `/health`, `/summarize-pdf`, `/study-companion`, `/chat-pdf`, `/quiz-pdf`, `/flashcards-pdf`, `/rag/documents/index`, `/rag/documents/{document_id}/status`, `/rag/ask`, `/rag/documents/{document_id}`).
- `backend/ai_service.py` (`947` lines): Loads `.env`, instantiates `genai.Client` (`_GEMINI_HTTP_TIMEOUT_MS = 60000`, `max_keepalive_connections=0`, retry 2x on `429`/`5xx`/transport errors) using `gemini-3.1-flash-lite`, dynamic quiz/flashcards (`1–50`), `generate_study_companion` (`MAX_COMPANION_CHUNKS = 8`), and `generate_grounded_rag_answer` (fail-closed `grounded=False`).
- `backend/pdf_service.py` (`73` lines): PyMuPDF page-aware extractor (`extract_pdf_pages` with SHA-256 `content_hash` + `extract_pdf_text`).
- `backend/models/rag_models.py` (`72` lines): Pydantic DTOs (`RagSourceReference`, `RagIndexResponse`, `RagDocumentStatusResponse`, `RagAskRequest`, `RagAskResponse`, `RagDeleteResponse`).
- `backend/rag/`:
  - `ingestion_service.py` (`209` lines): `chunk_pdf_pages` (`1800` chars, `250` overlap, `MAX_INDEX_CHUNKS=1500`).
  - `embedding_service.py` (`119` lines): `GeminiEmbeddingService` (`gemini-embedding-001`, `768` dims, batch `20`, `RETRIEVAL_DOCUMENT` / `RETRIEVAL_QUERY`, `900`-char token-limit retry).
  - `vector_store.py` (`324` lines): `VectorStore` ABC + `ChromaVectorStore` (`backend/data/chroma/`, per-doc `threading.Lock`).
  - `retrieval_service.py` (`437` lines): `RagService` (`RLock`, calibrated thresholds `0.52`/`0.56`/`0.07`, `build_stratified_context`, `resolve_topic_pages`).

---

## 2. Ordered Phase 2 Implementation Steps (When Approved)

| Step | Scope | Primary Files | Verification Gate |
|---|---|---|---|
| **2.1** | **Auth Context & JWKS Middleware** | Create `backend/auth.py` (Supabase JWKS `ES256`/`RS256` verifier + `AuthContext` + `ContextVar` request JWT + isolated `APP_ENV` dev bypass). Update `backend/main.py` CORS (`ALLOWED_ORIGINS`) & wire `Depends(get_current_user)` onto **all** AI & RAG routes. | Unit tests for missing/expired/forged/rotated/wrong-iss/wrong-aud JWTs + `401` on all protected endpoints + `X-User-Id` rejection in prod. |
| **2.2** | **Supabase Storage PDF Ingestion Adapter** | Create `backend/storage_service.py` (authenticated `GET /storage/v1/object/authenticated/user-pdfs/{storage_path}` via `httpx` forwarding caller JWT + `apikey`, strict path & `%PDF-` magic-byte checks, 20 MB cap). Update `backend/main.py` helper `_resolve_pdf_bytes(...)` to accept `storage_path` OR local/small `file` (`UploadFile`). | Unit tests for valid download, traversal reject, cross-user path reject, `404` missing object, `413` oversized stream, spoofed non-PDF reject, and preserved multipart upload in dev. |
| **2.3** | **`PgVectorStore` Adapter Implementation** | Create `backend/rag/pgvector_store.py` implementing `VectorStore` ABC via `httpx` PostgREST (`documents`, `document_chunks`, `match_document_chunks`, `replace_document_chunks`, `delete_document_chunks`). Add vector factory (`VECTOR_BACKEND=chroma\|pgvector`) in `backend/rag/retrieval_service.py` & `main.py` while keeping `ChromaVectorStore` untouched. | Offline PostgREST mock tests + live Parity Test against `learnmate-ai-app` comparing `PgVectorStore` vs `ChromaVectorStore` scores on the 5-page benchmark PDF. |
| **2.4** | **Persistent Per-User Rate Limiting** | Create additive `docs/deployment/002_phase2_rate_limiting.sql` (`api_rate_limits` table + RLS + `consume_rate_limit` atomic RPC) and `backend/rate_limit.py`. Protect heavy Gemini endpoints with `429` + `Retry-After` headers. | Concurrent burst tests + `429` `Retry-After` contract tests + graceful degradation if limiter RPC is transiently unavailable. |
| **2.5** | **Gemini Quota Safeguards & Config Hygiene** | Make `MAX_COMPANION_CHUNKS` configurable via env (default `8` until benchmarked against `4`), prevent `GEMINI_API_KEY` crash during import-only tests via lazy client helper if needed, update `backend/.env.example`. | Benchmark `MAX_COMPANION_CHUNKS=8` vs `4` on multi-chapter PDF; verify zero test regressions (`test_api.py` + `test_rag.py`). |
| **2.6** | **Vercel Packaging & Preview Verification** | Split `backend/requirements.txt` (lean production without `chromadb`, adding `pyjwt[crypto]>=2.9.0`) & `backend/requirements-dev.txt` (keeps `chromadb`, `uvicorn`), add `backend/vercel.json` / `pyproject.toml` (`Python 3.12`), deploy **Preview**, and run E2E smoke suite. | Python 3.12 venv bundle size `< 250 MB`, cold start & `/health` (`{"status":"healthy"}`), 12 MB Storage-backed PDF RAG flow, zero `413` errors. |

---

## 3. Dependency & File Change Ledger

### Proposed Dependencies
- **Add to `backend/requirements.txt`:** `pyjwt[crypto]>=2.9.0` (verified asymmetric `ES256`/`RS256` JWKS JWT verification; minimal wheel footprint via existing `cryptography` stack).
- **Retain in `backend/requirements.txt`:** `fastapi>=0.115.0`, `python-multipart>=0.0.12`, `pymupdf>=1.24.0`, `google-genai>=1.0.0`, `python-dotenv>=1.0.0`, `pydantic>=2.9.0`, `httpx>=0.27.0` *(already installed — powers BOTH PostgREST & Storage HTTP without adding `supabase-py` or `psycopg3`)*.
- **Move from production `requirements.txt` -> `backend/requirements-dev.txt` (ONLY after `pgvector` passes parity tests):** `chromadb>=1.5.0`, `uvicorn>=0.32.0` (Vercel manages ASGI serving and removes `~318+ MB` Chroma/Kubernetes/ONNX bloat).

### Complete Modified / Created Files Inventory
- **Create (Backend):** `backend/auth.py`, `backend/storage_service.py`, `backend/rag/pgvector_store.py`, `backend/rate_limit.py`, `backend/requirements-dev.txt`, `backend/vercel.json` (plus additive `docs/deployment/002_phase2_rate_limiting.sql`).
- **Modify (Backend):** `backend/main.py`, `backend/ai_service.py` (configurable `MAX_COMPANION_CHUNKS`, lazy client / error hygiene), `backend/rag/retrieval_service.py` (backend selector factory), `backend/rag/vector_store.py` (export `get_vector_store`), `backend/models/rag_models.py` (optional `storage_path` on `RagIndexRequest` / JSON support cleanly), `backend/requirements.txt`, `backend/.env.example`, `backend/test_api.py`, `backend/test_rag.py` (plus new `backend/test_phase2_cloud.py`).
- **Explicitly Untouched:** All of `mobile/` (Flutter), `docs/deployment/001_initial_learnmate_schema.sql`, and existing Phase 1 Supabase tables.

---

## 4. Environment Configuration Blueprint (`.env.example` Proposal)

```dotenv
# Google Gemini Developer API (Free Tier — keep Cloud Billing unlinked)
GEMINI_API_KEY=your_google_gemini_api_key_here

# Runtime & Vector Backend
APP_ENV=development
VECTOR_BACKEND=chroma          # chroma (local dev/tests) | pgvector (production Vercel)

# Supabase (`learnmate-ai-app`, Mumbai)
SUPABASE_URL=https://your-project-ref.supabase.co
SUPABASE_ANON_KEY=your_supabase_anon_key_here

# Security & Quotas
ALLOWED_ORIGINS=               # Comma-separated explicit web origins if any; empty disables CORS wildcard
MAX_UPLOAD_SIZE_MB=20
MAX_COMPANION_CHUNKS=8
RATE_LIMIT_ENABLED=true
```
*(Note: No `SUPABASE_SERVICE_ROLE_KEY` is required under the recommended user-JWT forwarding architecture.)*
