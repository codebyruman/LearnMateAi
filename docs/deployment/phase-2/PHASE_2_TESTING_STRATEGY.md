# LearnMate AI — Phase 2 Testing, Parity & Verification Strategy

> **Rule (Gravitas Invariant #3 & #5):** No component moves to production (`pgvector` cutover or removing `chromadb` from Vercel `requirements.txt`) until mocked unit tests, live `learnmate-ai-app` integration tests, Chroma-vs-pgvector parity checks, and Vercel Preview smoke tests all report **PASS**.

---

## 1. Automated Unit & Security Test Matrix (Offline CI)

Add a dedicated `backend/test_phase2_cloud.py` alongside preserved `backend/test_api.py` (18 tests) and `backend/test_rag.py` (17 tests):

### A. JWT Authentication (`backend/auth.py`)
1. Valid `ES256` & `RS256` signed test JWTs (generated dynamically via ephemeral EC/RSA test keypairs + mocked `PyJWKClient`) -> extracts `user_id` (`sub`) accurately.
2. Key rotation test (`kid` mismatch -> automatic JWKS refresh -> valid verify).
3. Missing `Authorization` header in `APP_ENV=production` -> HTTP `401` on **every** protected route (`/summarize-pdf`, `/study-companion`, `/chat-pdf`, `/quiz-pdf`, `/flashcards-pdf`, `/rag/documents/index`, `/rag/documents/{id}/status`, `/rag/ask`, `/rag/documents/{id}`), while `GET /` & `GET /health` stay `200`.
4. Expired JWT -> `401`.
5. Forged signature / tampered `sub` -> `401`.
6. Wrong `iss` (`https://evil.example/auth/v1`) or wrong `aud` -> `401`.
7. `X-User-Id: other_user` in `APP_ENV=production` (with missing JWT -> `401`; with User A JWT -> ignores/rejects spoof and scopes strictly to `user_a`).
8. Preserved `APP_ENV=test` / `development` fallback still keeps all 35 existing tests in `test_api.py` + `test_rag.py` passing!

### B. Storage Path & Download Adapter (`backend/storage_service.py`)
1. Valid `<user_uuid>/<doc_id>.pdf` returning `%PDF-` stream -> passes extracted bytes straight to `extract_pdf_pages`.
2. Traversal (`../etc/passwd`, `<user_uuid>/../<other_uuid>/doc.pdf`) -> HTTP `400`/`403` before outbound HTTP call.
3. Cross-user path (`<other_uuid>/doc.pdf` while authenticated as `user_a`) -> HTTP `403`.
4. Missing storage object (`404` from Supabase Storage) -> HTTP `404`.
5. Oversized stream (`> MAX_UPLOAD_SIZE_BYTES`) -> aborts early with HTTP `413`.
6. Non-PDF magic bytes (`PK\x03\x04` or plaintext renamed `.pdf`) -> HTTP `400`.
7. Deleted document in Storage -> HTTP `404`; local `UploadFile` fallback still passes in dev mode.

### C. `PgVectorStore` Contract & Rate Limiter
1. `replace_document_chunks` -> verifies chunk JSON serialization (`VECTOR(768)` string), storage path forwarding, and atomic return count.
2. `get_document_status` -> maps empty result to `indexed: False`, incompatible model/dim to `compatible: False`, valid indexed doc to `indexed: True, compatible: True`.
3. `query_chunks` -> converts PostgREST float similarity cleanly, preserves `(page_number, page_end, chunk_index, text)`.
4. `get_document_chunks` pagination -> mocks `1,250` chunks (> PostgREST 1,000 limit) and verifies `Range: 0-999` + `Range: 1000-1499` fetches all `1,250` chunks in order!
5. `delete_document` -> verifies `delete_document_chunks` count return.
6. Rate limiter -> verifies burst `> limit` returns HTTP `429` + `Retry-After` header + `ALLOWED_ORIGINS` CORS enforcement.

---

## 2. Live `learnmate-ai-app` Integration & ChromaDB vs. `pgvector` Parity Benchmark

Before deleting `chromadb` from Vercel `requirements.txt`, run an opt-in live integration harness (`RUN_LIVE_SUPABASE_TESTS=1`) using two real test accounts in `learnmate-ai-app` (`User A` and `User B`):

1. **Chroma vs `pgvector` Calibration Parity Test:**
   - Index the identical Phase 2.1 5-page benchmark PDF into both `ChromaVectorStore` and `PgVectorStore` (`learnmate-ai-app`).
   - Run all 10 calibration queries (`Page 1`..`Page 5`, multi-page OS, 4 off-topic queries).
   - **Pass Criteria:** Top-1 cosine similarity difference `|sim_chroma - sim_pgvector| <= 0.002`; identical `grounded` boolean & identical cited `page_numbers` on every query.
2. **Real Multi-User Cross-Tenant Test:**
   - User A uploads & indexes a PDF (`user-pdfs/<user_a>/doc_1.pdf`) -> asks RAG question -> gets grounded answer + page citations.
   - User B calls `/rag/documents/doc_1/status`, `/rag/ask`, `DELETE /rag/documents/doc_1`, and `/study-companion` with `storage_path="<user_a>/doc_1.pdf"` -> **every attempt returns `404`/`403` and 0 vectors touched**.
3. **Full Feature Regression Suite (Cloud Mode):**
   - `/summarize-pdf` (via Storage path)
   - `/rag/ask` (grounded + unrelated `grounded=False` + citation metadata)
   - `/quiz-pdf` (`num_questions=15`, difficulty `"medium"`)
   - `/flashcards-pdf` (`count=12`)
   - `/study-companion` (`MAX_COMPANION_CHUNKS=8` vs `4` latency + `429` + coverage comparison on a long multi-page PDF!)
   - `DELETE /rag/documents/{id}` (removes chunks + resets doc status cleanly).

---

## 3. Vercel Preview Deployment Verification

1. Verify fresh Python `3.12` local venv installed from production `backend/requirements.txt` measures **< 250 MB** (`py_compile` + `unittest` with `chromadb` absent!).
2. Deploy staging branch to **Vercel Preview URL** (`Root Directory = backend`).
3. Measure cold-start `GET /health` (`200`, `{"status":"healthy"}`), check Vercel logs for zero secret leaks, test Storage-backed **12 MB PDF** (`> 4.5 MB` payload proof), and verify `401` on unauthenticated calls before approving cutover!
