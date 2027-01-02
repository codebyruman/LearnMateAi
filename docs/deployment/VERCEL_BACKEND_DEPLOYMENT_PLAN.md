# LearnMate AI — Vercel FastAPI Backend Deployment Plan

> **Verdict:** **READY WITH CHANGES** (Blocked Today by 4 Specific Runtime/Architecture Gaps)  
> **Target Plan:** Vercel **Hobby** (₹0/month, personal non-commercial use) with Python **3.12** Runtime + Fluid Compute.

---

## 1. Vercel Compatibility Audit Matrix

| Check | Vercel Hobby Limit / Spec | Current Backend State (`backend/`) | Status & Required Action |
|---|---|---|---|
| **Python Runtime** | Defaults to **Python 3.12** | Dev `venv` uses **Python 3.14.10** (`backend/venv`) | **Action:** Declare Python `3.12` in `pyproject.toml` / `.python-version`; validate dependencies cleanly on Python `3.12` before deploy. |
| **Bundle Size** | **500 MB** max uncompressed function size | `backend/venv/Lib/site-packages` = **554.97 MB** (`chromadb` stack = `~318+ MB`) | **BLOCKER -> Fix:** Remove `chromadb` from Vercel `requirements.txt` (migrate to `pgvector` over `httpx`). Remaining footprint (`pymupdf` `104.45 MB` + `google` `20.05 MB` + FastAPI/Pydantic/PyJWT) ≈ **`~145–165 MB`**. |
| **Request Body Limit** | **4.5 MB** default hard cap (`413 FUNCTION_PAYLOAD_TOO_LARGE`) | `MAX_UPLOAD_SIZE_MB=20` multipart uploads on all 6 PDF routes | **BLOCKER -> Fix:** Have Flutter upload PDFs > 4 MB directly to **Supabase Storage** (`user-pdfs` bucket, 50 MB limit) and send `storage_path` + `document_id` to FastAPI; FastAPI downloads bytes server-side from Supabase Storage. Keep `file` optional for small payloads / tests. |
| **Execution Timeout** | Up to **300 seconds (5 min)** with Fluid Compute | No `vercel.json` / `maxDuration` configured; Gemini calls have `60s` per-call HTTP timeout (`ai_service.py`) | **Action:** Configure `maxDuration: 300` in `vercel.json` / `pyproject.toml` and cap sequential Gemini chunk digests on Free Tier so Study Companion never hits timeout or RPM starvation. |
| **Memory & Compute** | **2 GB RAM** / invocation; **4 CPU-hrs/mo** active CPU; **360 GB-hrs/mo** provisioned memory | Uvicorn `--workers 1` local process; PyMuPDF opens PDF stream in RAM | **Action:** 2 GB RAM easily handles 20 MB PyMuPDF extraction + async Gemini I/O (`await asyncio.to_thread` avoids CPU spin during HTTP waits under Fluid Compute). |
| **Bandwidth & Volume** | **100 GB/mo** Fast Data Transfer; **1,000,000** invocations/mo | Personal study traffic (`< 1 GB/mo`, `< 5k invocations/mo`) | **OK:** Vastly within Hobby limits. |
| **Local Disk Persistence** | Read-only `/var/task`; ephemeral `/tmp` wiped between invocations | `ChromaVectorStore` writes to `backend/data/chroma/` | **BLOCKER -> Fix:** Disable disk-backed ChromaDB in production (`VECTOR_BACKEND=pgvector`); keep zero disk persistence on Vercel. |
| **Background Tasks** | Stateless request/response (do not rely on lingering post-response tasks) | Routes `await` completion cleanly; Study Companion runs topic lookup synchronously before response | **OK:** Preserve synchronous `await` within request lifecycle (avoid FastAPI `BackgroundTasks` for critical indexing). |
| **Entrypoint Discovery** | Root/subpath `vercel.json` or `app.py` / `pyproject.toml` `[tool.vercel]` | Backend lives in subfolder `backend/main.py` alongside `mobile/` and `docs/` | **Action:** Set Vercel project **Root Directory** to `backend` (cleanest! ignores `mobile/` APK assets & Flutter SDK) and add thin `vercel.json` + ASGI `app` export + import path setup. |

---

## 2. Recommended Vercel Project Layout (`Root Directory = backend`)

Setting Vercel **Root Directory = `backend`** in Vercel Dashboard avoids uploading `mobile/` (hundreds of MB of Flutter/Android build files) on git pushes and triggers zero-config Python FastAPI detection cleanly:

- Keep `backend/main.py` exposing `app = FastAPI(...)`.
- Add `backend/requirements.txt` (production lean list, **without `chromadb`**:
  - `fastapi>=0.115.0`
  - `python-multipart>=0.0.12`
  - `pymupdf>=1.24.0`
  - `google-genai>=1.0.0`
  - `python-dotenv>=1.0.0`
  - `pydantic>=2.9.0`
  - `httpx>=0.27.0`
  - `pyjwt[crypto]>=2.9.0` (verified asymmetric JWKS decoding)
- Keep `backend/requirements-dev.txt` referencing `-r requirements.txt` plus `chromadb>=1.5.0` and `uvicorn>=0.32.0` for offline local dev/testing.
- Add `backend/vercel.json`:
  - Configure Fluid Compute `maxDuration: 300` for `main.py` (or `api/index.py` wrapper routing all paths to `main.app`).
- Guard `load_dotenv()` cleanly so production never fails if `.env` file is absent (Vercel injects env vars directly into `os.environ`).

---

## 3. Environment Variables (Vercel Dashboard — Production & Preview)

| Variable Name | Secret? | Example / Purpose |
|---|---|---|
| `GEMINI_API_KEY` | **YES (Encrypted)** | Google AI Studio / Gemini key (never commit or expose in logs/Flutter). |
| `APP_ENV` | No | `production` (strictly disables `X-User-Id` header and `"local_default"` fallback). |
| `VECTOR_BACKEND` | No | `pgvector` (`chroma` for local fallback only). |
| `SUPABASE_URL` | No | `https://<project-ref>.supabase.co` |
| `SUPABASE_ANON_KEY` | No (public anon) | Used with user Bearer JWT to make RLS-scoped PostgREST/Storage requests. |
| `SUPABASE_SERVICE_ROLE_KEY` | **YES (Critical Secret)** | **Optional / Minimize use** — only if backend needs admin storage signing/cleanup; **prefer forwarding user JWT (`SUPABASE_ANON_KEY` + user JWT) so RLS stays enforced even on backend calls!** |
| `ALLOWED_ORIGINS` | No | Exact allowed web/admin origins if any (empty or strict list; native Android doesn't require wildcard CORS). |
| `MAX_UPLOAD_SIZE_MB` | No | `20` (for Supabase Storage fetches; direct Vercel multipart uploads capped `<= 4 MB`). |

---

## 4. Handling Long-Running Gemini Requests & Concurrency on Free Tier

1. **Sequential Calls in `/study-companion`:** `generate_study_companion` currently slices up to `MAX_COMPANION_CHUNKS = 8` sequential calls + JSON synthesis + RAG topic lookup. Under Gemini Free Tier (`5–15 RPM`), a massive multi-chapter PDF can hit `429` inside 10 seconds!
   - **Recommended Tuning:** Dynamically batch larger chunks or bound default `MAX_COMPANION_CHUNKS` under Free Tier (`4–6` larger digests cleanly under Gemini's 1M token window? Note: keeping existing `MAX_PDF_CONTEXT_CHARS = 60,000` allows `1` chunk per ~25-page textbook chapter — `4` chunks covers ~240,000 chars / ~120 pages in just **4+1 = 5 Gemini calls** instead of 9!).
2. **Cold Starts & PyMuPDF:** Cold start for FastAPI + PyMuPDF + `google-genai` on Python 3.12 typically runs `~1.5–3s`. Returning `/health` checks keeps warm instances alive during active study sessions; `ApiConstants` client timeouts in Flutter (`2–4 min`) accommodate cold start + Gemini generation without premature timeouts.

---

## 5. Deployment & Instant Rollback Workflow

1. **Preview Deployments First:** Connect GitHub repo (`codebyruman/LearnMateAi`) to Vercel with **Root Directory = `backend`**. Push feature work to a `staging`/`deploy-prep` branch -> test preview URL `https://learnmate-backend-git-deploy-prep.vercel.app/health`.
2. **Production Promotion:** Merge to `main` after preview integration checks pass -> live stable domain `https://<app>.vercel.app`.
3. **Zero-Downtime Rollback:**
   - **Code Rollback:** In Vercel Dashboard -> **Deployments** -> select previous green commit -> **Promote to Production (Instant Rollback)** (`< 30s`, zero re-build).
   - **Flutter Emergency Endpoint Switch:** Because `ProfileStorageService` + `ApiConstants.baseUrl` already allow changing backend URL cleanly, rollback/hotfix testing can verify any Vercel Preview URL immediately from debug builds without rebuilding APKs.
