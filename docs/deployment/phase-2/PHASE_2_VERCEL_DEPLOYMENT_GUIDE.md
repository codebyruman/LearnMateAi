# LearnMate AI — Phase 2, Step 2.6: Vercel Deployment Guide & Preview Readiness

> **Verification Scope Disclaimer:** Everything in this document reflects **locally tested** backend behavior (`Python 3.14.10`) and **verified configuration files**. An actual live deployment to Vercel Preview or Production has **not** yet been executed remotely.

---

## 1. Architecture & Vercel Entrypoint Structure

- **Frontend (unchanged in Phase 2):** Flutter Android mobile app (`mobile/`).
- **Backend Hosting Target:** Vercel serverless FastAPI (Hobby Plan, ₹0/month personal non-commercial tier) with **Root Directory = `backend`**.
- **ASGI Entrypoint:** `backend/main.py` exposing `app = FastAPI(...)`, matching Vercel's official zero-config FastAPI integration ([vercel.com/docs/frameworks/backend/fastapi](https://vercel.com/docs/frameworks/backend/fastapi)) so Vercel runs the ASGI `app` directly without `uvicorn.run()` or legacy `builds` / `routes` config.
- **Database, Vector Store & Storage:** Supabase project `learnmate-ai-app` (PostgreSQL, `pgvector`, private `user-pdfs` Storage bucket, `api_rate_limits` RLS/RPC) accessed exclusively with the caller's verified `Authorization: Bearer <jwt>` + `SUPABASE_ANON_KEY`.

---

## 2. Vercel Project Configuration

### Files Added / Updated Under `backend/`
- **`backend/vercel.json`:** Minimal modern config declaring `"maxDuration": 300` on `main.py` (using Fluid Compute defaults; zero legacy `builds` or `routes` keys).
  - *Hobby Plan note ([vercel.com/docs/functions/configuring-functions/duration](https://vercel.com/docs/functions/configuring-functions/duration)):* With Fluid Compute enabled, Vercel Hobby's **default and strict maximum execution duration is 300 seconds**. Setting `maxDuration: 300` explicitly documents the ceiling and does **not** raise or bypass Hobby plan limits.
- **`backend/.python-version`:** Pins Python `3.12` (Vercel's default supported Python runtime). *Note:* Avoid adding a competing `pyproject.toml` alongside `requirements.txt` because Vercel's `uv` pipeline prioritizes `pyproject.toml` over `requirements.txt`.
- **`backend/requirements.txt` (Production Vercel Dependencies):**
  Contains only runtime dependencies required on Vercel (`fastapi`, `python-multipart`, `pymupdf`, `google-genai`, `python-dotenv`, `pydantic`, `httpx`, `pyjwt[crypto]`). Both `chromadb` and `uvicorn` are moved out to `backend/requirements-dev.txt` (`-r requirements.txt`, `uvicorn>=0.32.0`, `chromadb>=1.5.0`) so production stays well below Vercel's 500 MB uncompressed bundle cap (`pymupdf` `104.45 MB` + `google` `20.05 MB` + core libraries vs `> 330 MB` Chroma/Kubernetes/ONNX stack).
- **`backend/.vercelignore`:** Excludes `.env`, `.env.*` (except `!.env.example`), `venv/`, `.venv/`, `data/`, `__pycache__/`, and `*.pyc` from CLI uploads.
- **`backend/main.py`:** Masks unexpected `HTTP 500` exception strings in Preview/Production (`"An unexpected server error occurred. Please retry shortly."`) while retaining full diagnostics in `is_development_mode()`; logs only route name and exception class (`type(error).__name__`).

---

## 3. Environment Variables Checklist (Preview vs Production)

Configure these in **Vercel Dashboard -> Project Settings -> Environment Variables** (never commit secrets or real `.env` files to Git):

| Variable | Required | Secret? | Preview Value | Production Value | Notes |
| :--- | :---: | :---: | :--- | :--- | :--- |
| `SUPABASE_URL` | **Yes** | No | `https://<project-ref>.supabase.co` | `https://<project-ref>.supabase.co` | Used for JWKS URL (`<url>/auth/v1/.well-known/jwks.json`), PostgREST, and Storage. |
| `SUPABASE_ANON_KEY` | **Yes** | No (public anon) | Supabase `anon` public key | Supabase `anon` public key | Paired with caller Bearer JWT for RLS-scoped Storage, pgvector, and rate limiting. |
| `GEMINI_API_KEY` | **Yes** | **YES (Encrypt)** | Google AI Studio key | Google AI Studio key | Checked at `ai_service.py` import; keep Google Cloud billing unlinked for `₹0/mo`. |
| `APP_ENV` | **Yes** | No | `production` (or omitted; `VERCEL_ENV=preview` also locks down) | `production` | Disables `X-User-Id` and `local_default` fallback; masks unexpected `500` details. |
| `VECTOR_BACKEND` | Optional (Recommended) | No | `pgvector` | `pgvector` | Vercel/Production defaults to `pgvector` automatically and rejects `chroma`. |
| `ALLOWED_ORIGINS` | Optional | No | `""` (empty) or explicit staging origin | `""` (empty for native Android) or explicit origin(s) | Wildcard `*` raises startup `ValueError` outside development mode. |
| `RATE_LIMIT_ENABLED` | Optional | No | `true` | `true` | Always forced **ON** in Preview/Production even if omitted or set `false`. |
| `SUPABASE_SERVICE_ROLE_KEY` | **DO NOT SET** | **Critical Secret** | *Not used / Do not add* | *Not used / Do not add* | Zero code reads `SUPABASE_SERVICE_ROLE_KEY`; user RLS enforces isolation. |

---

## 4. Security Verification Matrix

| # | Security Requirement | Implementation / Verification Status |
| :---: | :--- | :--- |
| 1 | Prod & Preview cannot enable dev auth (`X-User-Id` / `local_default`) | **Locally Tested** (`auth.is_development_mode()` returns `False` on `APP_ENV=production`, `VERCEL_ENV=preview/production`, or `VERCEL=1` even with `ALLOW_DEV_AUTH=true`). |
| 2 | Missing Supabase config fails closed | **Locally Tested** (`auth.py` & `rate_limit.py` return `503`; `PgVectorStore` raises `VectorStoreError`). |
| 3 | Invalid / expired / forged JWT returns `401` | **Locally Tested** (`test_auth_cors.py` + `test_vercel_readiness.py`). |
| 4 | Unreachable Supabase JWKS returns safe `503` | **Locally Tested** (never falls back to unverified token decode). |
| 5 | Rate limiting cannot be disabled in Prod/Preview | **Locally Tested** (`RATE_LIMIT_ENABLED=false` ignored whenever `not is_development_mode()`). |
| 6 | Missing rate-limit DB config or errors fail closed (`503`/`401`) | **Locally Tested** (`test_rate_limit.py`). |
| 7 | Production cannot select ChromaDB | **Locally Tested** (`resolve_vector_backend()` rejects `chroma` with `VectorStoreError`). |
| 8 | CORS rejects wildcard `*` in production | **Locally Tested** (`build_cors_kwargs()` raises `ValueError`). |
| 9 | Storage & PostgREST forward caller JWT | **Locally Tested** (mocked HTTP inspections in `test_storage_integration.py`, `test_pgvector_store.py`, `test_rate_limit.py`). |
| 10 | No service-role key required or referenced | **Verified by Test & Code Inspection** (`SUPABASE_SERVICE_ROLE_KEY` absent across all runtime files). |
| 11 | No secrets or raw internal exceptions logged / leaked | **Locally Tested** (`_unexpected_server_error` masks `500` details and logs only endpoint + exception class name). |
| 12 | No sensitive env vars exposed on public routes | **Locally Tested** (`GET /` and `GET /health` inspected in `test_vercel_readiness.py`). |

---

## 5. Reproducible Vercel Preview Validation Procedure

*Do not promote to Production until every Preview verification step succeeds on a live Preview URL:*

1. **Connect GitHub Repository:**
   - Open Vercel Dashboard -> **Add New... -> Project** -> import `https://github.com/codebyruman/LearnMateAi`.
   - Set **Root Directory** to `backend`.
   - Leave Build Command / Output Directory blank (Framework Preset auto-detects **FastAPI** or **Other** Python zero-config).
2. **Configure Preview Environment Variables:**
   - Add `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `GEMINI_API_KEY`, `APP_ENV=production`, `VECTOR_BACKEND=pgvector`, `ALLOWED_ORIGINS=` (empty), and `RATE_LIMIT_ENABLED=true` scoped to **Preview** environment only.
3. **Deploy Preview Build:**
   - Trigger a Preview deployment from a non-production branch or PR (do **not** trigger Production deployment yet).
4. **Validate Live Preview Endpoints (`https://<preview-url>.vercel.app`):**
   - `GET /health` -> verify HTTP `200` and exact body `{"status": "healthy"}`.
   - `GET /rag/documents/doc_check/status` (no `Authorization` header) -> verify HTTP `401`.
   - `GET /rag/documents/doc_check/status` with `X-User-Id: dev_user` (no JWT) -> verify HTTP `401`.
   - Authenticated smoke check (with a real Supabase test user JWT): `GET /rag/documents/doc_smoke/status` -> verify `200`, then confirm **Rate Limiting** counter updates in `public.api_rate_limits` / returns `429` + `Retry-After` if burst limit (`ai_heavy`: `6 / 300s`) is exceeded.
5. **Inspect Vercel Runtime & Build Logs:**
   - Confirm Python `3.12` build completed cleanly under `500 MB` without importing `chromadb`, zero missing-dependency `ImportError`, zero `GEMINI_API_KEY` crash, and zero printed secrets/JWTs.

---

## 6. Verification Status Distinction

| Category | Status | Scope Notes |
| :--- | :--- | :--- |
| **Locally Tested** | **PASSED** | `py_compile`, full `unittest discover` suite (`test_api.py`, `test_rag.py`, `test_auth_cors.py`, `test_storage_integration.py`, `test_pgvector_store.py`, `test_rate_limit.py`, `test_study_companion_benchmark.py`, `test_vercel_readiness.py`), `chromadb=None` simulation, `500` error masking, and `git diff --check` — executed on local Windows `Python 3.14.10`. |
| **Configuration Verified** | **VERIFIED** | `backend/vercel.json`, `backend/.python-version`, `backend/.vercelignore`, `backend/requirements.txt`, and `backend/requirements-dev.txt` validated against current Vercel Python/FastAPI docs (`2026/2027`). *(Note: Python `3.12` could not be executed locally because only `Python 3.14.10` is installed on the workstation.)* |
| **Actual Vercel Preview Deployment Tested** | **NOT YET EXECUTED** | No live push-triggered Vercel Preview build or remote HTTPS request has been run yet; complete Section 5 first. |

---

## 7. Troubleshooting & Rollback Procedure

### Common Preview Issues
- **`500` at startup / `RuntimeError: GEMINI_API_KEY is missing from .env`:** `ai_service.py` checks `GEMINI_API_KEY` at import time. Ensure `GEMINI_API_KEY` is added to the **Preview** scope in Vercel Environment Variables and redeploy.
- **Bundle exceeds 500 MB:** Verify Vercel **Root Directory** is set strictly to `backend` (excluding `mobile/`) and that Vercel installed `requirements.txt` (not `requirements-dev.txt` or a stale `pyproject.toml`).
- **Missing deps if `pyproject.toml` is ever added:** Vercel's `uv` pipeline prioritizes `pyproject.toml` over `requirements.txt`; keep `pyproject.toml` absent unless all runtime deps move into `[project].dependencies`.
- **`503` on auth or database:** Verify `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and that Supabase project `learnmate-ai-app` is unpaused.

### Instant Rollback (`₹0` Impact)
1. **Vercel Instant Rollback:** In Vercel Dashboard -> **Deployments**, promote the previous healthy deployment (`< 30s`, zero rebuild).
2. **Git Revert:** Revert commit on `main` if config changes need withdrawal; `001` & `002` Supabase migrations remain unaffected and local `requirements-dev.txt` (`chromadb`, `uvicorn`) keeps offline local development working immediately.
