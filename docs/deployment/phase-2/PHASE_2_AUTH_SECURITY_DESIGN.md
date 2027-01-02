# LearnMate AI — Phase 2 Auth, Authorization & RLS Security Design

> **Key Verified Discovery:** Brand-new Supabase projects (`learnmate-ai-app`) sign JWTs using **`ES256` (ECDSA P-256)** by default (and support `RS256` rotation), exposing public keys via JWKS (`https://<project-ref>.supabase.co/auth/v1/jwks` and `.well-known/jwks.json`). Relying solely on `RS256` or legacy `HS256` fails on new projects.

---

## 1. Existing Endpoint Authentication Audit (`backend/main.py`)

| Endpoint | Line in `main.py` | Current Auth Behavior | Vulnerability in Prod | Phase 2 Target Requirement |
|---|---:|---|---|---|
| `GET /` | `58` | Public | None (static banner) | Keep public |
| `GET /health` | `66` | Public (`{"status":"healthy"}`) | None | Keep public & exact JSON contract (`test_api.py:18`) |
| `POST /summarize-pdf` | `156` | **Unauthenticated** (no `_resolve_user_id` call!) | **CRITICAL:** Anonymous Gemini quota drain | Require verified Supabase JWT (`Depends(get_current_user)`) |
| `POST /study-companion` | `211` | Calls `_resolve_user_id` -> `"local_default"` when header omitted | **CRITICAL:** Anonymous Gemini + DB access | Require verified Supabase JWT |
| `POST /chat-pdf` | `281` | **Unauthenticated** (no `_resolve_user_id` call!) | **CRITICAL:** Anonymous Gemini quota drain | Require verified Supabase JWT |
| `POST /quiz-pdf` | `356` | Calls `_resolve_user_id` -> `"local_default"` | **CRITICAL:** Anonymous Gemini (`1–50` questions) | Require verified Supabase JWT |
| `POST /flashcards-pdf` | `406` | Calls `_resolve_user_id` -> `"local_default"` | **CRITICAL:** Anonymous Gemini (`1–50` cards) | Require verified Supabase JWT |
| `POST /rag/documents/index` | `452` | Calls `_resolve_user_id` -> `"local_default"` | **CRITICAL:** Unauthorized vector writes | Require verified Supabase JWT |
| `GET /rag/documents/{id}/status` | `495` | Calls `_resolve_user_id` -> `"local_default"` | **HIGH:** Status probing | Require verified Supabase JWT |
| `POST /rag/ask` | `517` | Calls `_resolve_user_id` -> `"local_default"` | **CRITICAL:** Cross-tenant RAG read + Gemini drain | Require verified Supabase JWT |
| `DELETE /rag/documents/{id}` | `570` | Calls `_resolve_user_id` -> `"local_default"` | **CRITICAL:** Unauthorized deletion | Require verified Supabase JWT |

> **Verified `_resolve_user_id` Flaw (`main.py:135-153`):** Even when `APP_ENV=production` is set, line 141 executes `if not x_user_id or not x_user_id.strip(): return "local_default"` *before* checking `APP_ENV`! Simply omitting `X-User-Id` bypasses the `403` guard completely.

---

## 2. JWT Verification Specification (`backend/auth.py`)

### Claims & Cryptographic Validation
Using `PyJWT` (`pyjwt[crypto]>=2.9.0`) + `PyJWKClient`:
- **JWKS Endpoint:** `f"{SUPABASE_URL.rstrip('/')}/auth/v1/.well-known/jwks.json"` (fallback `/auth/v1/jwks` configurable via optional env var).
- **Caching & Key Rotation:** Configure `PyJWKClient(jwks_url, cache_jwk_set=True, lifespan=3600, timeout=5.0)`. When Supabase rotates signing keys (`kid` changes), PyJWKClient automatically fetches fresh keys once on unknown `kid` without server restart.
- **Algorithms Allowed:** `["ES256", "RS256"]` (asymmetric keys only; **never accept `"none"` or untrusted `"HS256"`** without explicit secret mode).
- **Validated Standard Claims:**
  - `verify_signature`: `True`
  - `verify_exp`: `True` (tiny `leeway=10` seconds for clock skew)
  - `verify_iss`: `True` -> exact `f"{SUPABASE_URL.rstrip('/')}/auth/v1"`
  - `verify_aud`: `True` -> `"authenticated"`
  - `require`: `["exp", "iss", "aud", "sub"]`
- **Identity Extraction (`AuthenticatedUser` dataclass):**
  - `user_id = str(payload["sub"]).strip()` — must parse cleanly as valid UUID (`uuid.UUID(user_id)`); reject non-UUID `sub` claims with HTTP `401`.
  - `access_token = raw_bearer_token` — propagated safely per request via `contextvars.ContextVar` (NOT global state) for PostgREST/Storage RLS.
  - `email = payload.get("email")` (informational only; never used for ownership).

### Strict Mode Separation (`APP_ENV`)
- **Production / Staging (`APP_ENV not in {"development", "dev", "local", "test"}`):**
  1. Startup fails fast (`RuntimeError`) if `SUPABASE_URL` or `SUPABASE_ANON_KEY` is missing.
  2. `Authorization: Bearer <token>` is **mandatory** on all 9 protected routes; missing/malformed headers return `401 Unauthorized` (`WWW-Authenticate: Bearer`).
  3. Any `X-User-Id` header or `"local_default"` fallback is **never used** (if a client supplies `X-User-Id` without valid JWT -> `401`; even with a valid JWT, `X-User-Id` is ignored or rejected with `403` if mismatched).
- **Local Development / Unit Test (`APP_ENV in {"development", "dev", "local", "test"}`):**
  1. If `Authorization: Bearer <jwt>` is present AND `SUPABASE_URL` configured -> verifies the real JWT!
  2. If `Authorization` is omitted AND `ALLOW_DEV_USER_HEADER=true` (or local `VECTOR_BACKEND=chroma` dev default) -> preserves `X-User-Id` / `"local_default"` ONLY for local emulator + `test_api.py` / `test_rag.py` offline tests!

---

## 3. End-to-End RLS Preservation (Avoiding Accidental Bypasses)

1. **Why Forwarding User JWT > `SUPABASE_SERVICE_ROLE_KEY`:**
   - Every table (`documents`, `document_chunks`, `bookmarks`, `study_notes`, `chat_messages`, `quizzes`, `quiz_attempts`, `flashcards`, `study_activities`, `study_tasks`, `profiles`), all 3 RPCs (`match_document_chunks`, `replace_document_chunks`, `delete_document_chunks`), and all 4 `user-pdfs` Storage policies enforce `auth.uid()` natively.
   - Using `SUPABASE_ANON_KEY` (`apikey` header) + `Authorization: Bearer <verified_user_jwt>` means **even if application logic had a bug**, PostgreSQL refuses to return, update, index, or delete another user's rows or Storage files!
   - Zero `service_role` secret needs to live in FastAPI or Vercel at all.
2. **Thread-Safe Token Propagation into `VectorStore` (`contextvars`):**
   - HTTP dependency/cleanup stores `caller_jwt` in `contextvars.ContextVar("_request_user_jwt")` and resets it in `finally:`.
   - `asyncio.to_thread(...)` automatically snapshots `contextvars` in Python 3.12+, isolating concurrent user requests cleanly without mutating shared `RagService` state.
3. **CORS Allowlist (`main.py:48-55` Fix):**
   - Parse `ALLOWED_ORIGINS` from environment (`[o.strip() for o in os.getenv("ALLOWED_ORIGINS", "").split(",") if o.strip()]`).
   - In production, when `ALLOWED_ORIGINS` is empty (pure Flutter Android native HTTP client, zero web frontend), omit wildcard `*` (`allow_origins=[]`); in `development` mode, allow `["*"]` or configured localhost dev tools.
