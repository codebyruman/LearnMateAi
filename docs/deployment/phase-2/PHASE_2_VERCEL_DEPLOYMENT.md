# LearnMate AI — Phase 2 Vercel FastAPI Deployment Configuration

> **Verified Against Current Official Vercel Python Runtime Docs (2026/2027):**  
> - Default Python version: **Python 3.12** (3.13 / 3.14 / 3.15 also supported; pin Python `3.12` cleanly via `pyproject.toml` or Vercel default so native manylinux wheels for `pymupdf` and `cryptography` match production).  
> - Vercel automatically detects FastAPI apps exposing `app = FastAPI(...)` in `main.py` (`app.py` / `api/index.py`), handling ASGI routing without legacy `builds` / `@vercel/python` blocks!

---

## 1. Repository Layout & Vercel Project Settings

Because `LearnMateAI/` contains `mobile/` (Flutter + assets), `docs/`, and `backend/`, set **Vercel Project Root Directory = `backend`** in Vercel Dashboard -> Project Settings -> General.

**Why `Root Directory = backend` Matters:**
1. Excludes `mobile/` (Flutter code, `build/`, Gradle caches, icon assets) from Vercel build upload & bundle packaging.
2. Keeps `backend/main.py`'s existing top-level imports (`from pdf_service import ...`, `from ai_service import ...`, `from rag.retrieval_service import ...`) working **without modifying relative import structure or sys.path hacks**!
3. Auto-detects `backend/main.py` (`app`) and `backend/requirements.txt` natively.

---

## 2. Lean Production Dependencies vs Dev Dependencies

Measured `backend/venv/Lib/site-packages` on disk = **554.97 MB** (over Vercel's **500 MB** uncompressed limit!).

| Dependency Strategy | Contents | Purpose & Estimated Uncompressed Size |
|---|---|---|
| **`backend/requirements.txt` (Production Vercel)** *(applied only AFTER pgvector passes parity tests)* | `fastapi>=0.115.0`, `python-multipart>=0.0.12`, `pymupdf>=1.24.0`, `google-genai>=1.0.0`, `python-dotenv>=1.0.0`, `pydantic>=2.9.0`, `httpx>=0.27.0`, `pyjwt[crypto]>=2.9.0` | **~145–165 MB** (`pymupdf` ~104 MB + `google-genai` ~20 MB + FastAPI/Pydantic/httpx/PyJWT ~25 MB). Comfortably below Vercel's 500 MB limit; drops `~318+ MB` Chroma/K8s/ONNX/NumPy bloat. |
| **`backend/requirements-dev.txt` (Local Windows Dev & Offline CI)** | `-r requirements.txt`, `uvicorn>=0.32.0`, `chromadb>=1.5.0` | Preserves local offline `ChromaVectorStore` tests (`test_rag.py`) and local `uvicorn main:app` runs. |

---

## 3. Proposed `backend/vercel.json` (Fluid Compute & Execution Safety)

Verify exact keys in official Vercel config before committing:
```json
{
  "$schema": "https://openapi.vercel.sh/vercel.json",
  "functions": {
    "main.py": {
      "maxDuration": 300
    }
  }
}
```
*(Note: Keep zero legacy `"builds"` array so Vercel's modern zero-config FastAPI + Fluid Compute builder activates automatically, giving **300s maxDuration** and **2 GB RAM** on Hobby without disabling Fluid Compute! Also confirm during Phase 2 Preview deploy whether Python 3.12 requires `pyproject.toml` `[project] requires-python = ">=3.12,<3.13"` without duplicate `dependencies` — remember Vercel defaults to Python 3.12 natively!)*

---

## 4. Serverless Lifecycle, Cold Starts & Filesystem Hygiene

1. **Zero Persistent Filesystem Reliance:**
   - Local `.env`: `load_dotenv()` (`ai_service.py:16`) safely becomes a no-op when `.env` is absent on Vercel because Vercel injects env vars into `os.environ`.
   - Lazy AI Client Init check: Currently `ai_service.py:19-22` raises `RuntimeError` at module import time if `GEMINI_API_KEY` is missing. Keep fail-fast validation on startup or non-test `APP_ENV=production` while ensuring Vercel builds/healthchecks still report clearly if misconfigured.
   - `RagService`: Only instantiate `ChromaVectorStore` if `VECTOR_BACKEND=chroma`; when `VECTOR_BACKEND=pgvector` (default in production), never import `chromadb` or create `backend/data/chroma/`!
2. **Cold Starts (`~1.5–3s` estimated):**
   - `PyJWKClient` caches JWKS keys in instance memory (`lifespan=3600s`) so warm invocations add `< 1 ms` JWT overhead; cold starts incur 1 fast HTTPS fetch (`< 150 ms` to Supabase Mumbai / Edge cache).
3. **Production Error Handling & Health:**
   - `GET /health` continues returning exact `{"status": "healthy"}` (`200 OK`) — zero dependencies on `test_api.py` broken.
   - Sanitize `500` error strings in `APP_ENV=production` (`main.py` unhandled `except Exception` currently returns `detail=f"An unexpected error occurred: {error}"`, which should log server-side and return generic `An unexpected server error occurred.` in production so internal URLs or traces aren't leaked).
4. **Hobby Free Limits Reminder (`₹0/month`):**
   - 100 GB bandwidth / mo, 1M invocations / mo, 4 active CPU-hours / mo, 360 GB-hours RAM / mo, personal non-commercial use. Overages pause deployments instead of auto-billing.
