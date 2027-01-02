# LearnMate AI — Production Security Checklist

> **Security Verdict (Current Codebase):** **BLOCKED for Public Internet Hosting** until the `X-User-Id` bypass, unauthenticated AI endpoints, wildcard CORS, and Android cleartext flags below are remediated.  
> **Non-Negotiable Rule:** No secrets (`GEMINI_API_KEY`, `SUPABASE_SERVICE_ROLE_KEY`) may ever enter `mobile/`, APK bundles, Git history, or diagnostic logs.

---

## 1. Critical Authentication Bugs Found in Current Source

| Severity | Finding & Exact Location | Exploit Risk in Public Prod | Mandatory Fix |
|---|---|---|---|
| **CRITICAL** | `backend/main.py:141-142` (`_resolve_user_id`): `if not x_user_id or not x_user_id.strip(): return "local_default"` runs **before** checking `APP_ENV`. | Even with `APP_ENV=production`, any unauthenticated caller who simply omits `X-User-Id` acts as `"local_default"` with HTTP `200`, reading/querying/deleting vectors! | Replace `_resolve_user_id` with strict `Depends(get_current_user)` verifying `Authorization: Bearer <supabase_jwt>` via JWKS whenever `APP_ENV != "development"` (reject missing/invalid tokens with `401`). |
| **CRITICAL** | `backend/main.py:156` (`/summarize-pdf`) & `main.py:281` (`/chat-pdf`) do **not** call `_resolve_user_id` at all. | Anyone on the internet can POST PDFs and drain the developer's `GEMINI_API_KEY` quota anonymously. | Protect **every** `/summarize-pdf`, `/chat-pdf`, `/study-companion`, `/quiz-pdf`, `/flashcards-pdf`, and `/rag/*` route with `Depends(get_current_user)` (leave only `/` and `/health` public). |
| **HIGH** | `backend/main.py:48-55` hardcodes `allow_origins=["*"]`, ignoring `ALLOWED_ORIGINS` defined in `backend/.env.example`. | Unintended browser/CSRF-style origin exposure if admin or future web tools hit the API. | Parse `ALLOWED_ORIGINS` from env (`[]` or explicit origins in prod; no wildcard `*` in production). |
| **HIGH** | `mobile/android/app/src/main/AndroidManifest.xml:7`: `android:usesCleartextTraffic="true"` | Permits unencrypted HTTP MITM interception of PDFs & tokens if misconfigured on public Wi-Fi. | Set `android:usesCleartextTraffic="false"` in release `AndroidManifest.xml` (allow HTTP `10.0.2.2` only in `mobile/android/app/src/debug/AndroidManifest.xml`). |
| **MEDIUM** | Zero API rate limiting on `POST` endpoints. | One compromised account or script loop can exhaust Gemini Free RPM/RPD or Vercel 4 CPU-hours within minutes. | Enforce lightweight per-user rate limiting / daily request quotas in FastAPI + PostgreSQL counter before calling Gemini. |

---

## 2. Supabase Auth + FastAPI JWKS Verification Checklist

- [ ] **Asymmetric JWT Verification (JWKS):** Fetch and cache Supabase public keys (`https://<project-ref>.supabase.co/auth/v1/.well-known/jwks.json`, `CACHE_TTL = 3600s`) in FastAPI using `pyjwt[crypto]` (`RS256` / `ES256`, `audience="authenticated"`). Do **not** make a per-request network call to `/auth/v1/user` unless verifying forced revocation on critical delete operations.
- [ ] **User Ownership & RLS Double-Lock:**
  - Verify `user.id` from the JWT `sub` claim in FastAPI.
  - Validate `storage_path` strictly begins with `f"{user.id}/"` and matches `_SAFE_ID_PATTERN` / PDF extension rules before downloading from Supabase Storage (prevents path-traversal or cross-tenant bucket reads even if a service role key were used).
  - Prefer forwarding the caller's Bearer JWT + `SUPABASE_ANON_KEY` to PostgREST / Storage so PostgreSQL RLS (`auth.uid() = user_id`) enforces ownership inside the DB engine itself.
- [ ] **PKCE Deep-Link Auth on Android (`supabase_flutter`):**
  - Replace placeholder `applicationId = "com.example.mobile"` (`mobile/android/app/build.gradle.kts:19`) with final reverse-domain package ID before registering Android deep-link schemes (`<package>://login-callback`) or Google OAuth clients.
  - Strip `X-User-Id: local_default` completely in production builds (`kDebugMode`-gated fallback only when targeting `localhost`/`10.0.2.2` dev mode).

---

## 3. Secrets, File Upload & Quota Protection Checklist

- [ ] **Gemini API Key Isolation:** Store `GEMINI_API_KEY` solely in Vercel Environment Variables (Encrypted) and gitignored `backend/.env`. Never read `.env` assets in Flutter (`mobile/pubspec.yaml` assets must contain only images/UI assets).
- [ ] **Service-Role Key Minimization:** If `SUPABASE_SERVICE_ROLE_KEY` is added to Vercel, isolate it strictly to server-side admin maintenance; never send it to mobile or accept client overrides.
- [ ] **Magic-Byte PDF Validation:** Currently `_read_uploaded_pdf_bytes` (`main.py:72`) checks `.lower().endswith(".pdf")` and PyMuPDF later parses it. Add explicit `%PDF-` header check + `application/pdf` validation + 20 MB cap (`MAX_UPLOAD_SIZE_MB`) on Storage downloads before PyMuPDF parsing to reject spoofed non-PDF blobs early.
- [ ] **Filename & Path Sanitization:** Preserve `os.path.basename` sanitization (`main.py:124`) and `_SAFE_ID_PATTERN` (`^[A-Za-z0-9_-]{1,128}$`) across all new `storage_path` and `document_id` parameters; validate `document_id` matches the prefix `<user_id>/<document_id>.pdf`.
- [ ] **Error Hygiene:** Ensure unhandled exception wrappers (`main.py`) do **not** echo raw stack traces, storage keys, Postgres connection strings, or prompt excerpts back to clients in `APP_ENV=production`.
- [ ] **Free-Tier Billing Guardrails:**
  - Leave GCP Cloud Billing **unlinked** on the AI Studio project during ₹0/month personal deployment so quota spikes yield HTTP `429` rather than charges.
  - Leave credit card unadded / spend caps enabled on Vercel Hobby & Supabase Free.
  - Keep `backend/.gitignore` rules (`backend/.env`, `backend/data/`, `venv/`) intact and scan commits before every push (`git ls-files backend/.env` must return empty).
