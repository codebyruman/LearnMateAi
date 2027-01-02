# LearnMate AI — Phase 2 Risks, Safeguards & Rollback Strategy

> **Budget Guardrail (`₹0/month`):** Keep Google AI Studio Cloud Billing unlinked, keep Supabase on Free Tier without auto-upgrade, and keep Vercel on Hobby without Pro billing/overages.

---

## 1. Prioritized Risk Register & Mitigations

| Risk | Likelihood | Impact | Preventive Safeguard & Graceful Handling |
|---|---|---|---|
| **1. Vercel 500 MB Package Limit Overflow** (`554.97 MB` current venv) | **High** (if `chromadb` stays) | **Deploy Fails** | Keep `chromadb` only in `requirements-dev.txt` for Vercel builds once `PgVectorStore` passes parity tests (`~145–165 MB` final size). Guard CI with a pre-deploy site-packages size check. |
| **2. Vercel 4.5 MB Payload Limit (`413`) on PDFs** | **High** (for real textbooks) | **Uploads Blocked** | Flutter uploads PDFs to Supabase Storage (`user-pdfs`, 50 MB limit) and passes tiny JSON/form `storage_path` to FastAPI (`< 1 KB`). Preserve small `file` multipart fallback cleanly for dev/small files. |
| **3. Gemini Free Tier `429` Quota Spike** (especially `/study-companion` up to 15 calls) | **Medium–High** | **Temporary `429` errors** | Per-user Postgres rate limiting (`api_rate_limits`), zero paid fallback models, cache `content_hash` to skip re-embedding, and measure `MAX_COMPANION_CHUNKS=8` vs `4` latency/RPM empirically before adjusting. |
| **4. Supabase Free 7-Day Inactivity Pause** | **Medium** (personal idle breaks) | **503 Unavailable until restored** | Map Storage/PostgREST `5xx`/connect errors in FastAPI to clean HTTP `503` (`"Cloud database is temporarily unavailable or waking up; please retry shortly."`) — never crash with raw tracebacks. Manual 1-click restore in Dashboard restores all data. |
| **5. PostgREST 1,000-Row Default Cap on Long PDFs** | **Medium** (PDFs `1,001–1,500` chunks) | **Truncated stratified context** | Implement deterministic `Range` header pagination inside `PgVectorStore.get_document_chunks()` and test with `1,250` chunks. |
| **6. Dual-Mode Regression (`chroma` tests vs `pgvector` prod)** | **Low–Medium** | **CI/prod drift** | Keep `VectorStore` ABC factory (`VECTOR_BACKEND=chroma\|pgvector`) + run automated tests against **both** adapters, plus live Python 3.12 Vercel Preview smoke test before merge. |
| **7. JWKS Network Glitch or Key Rotation Delay** | **Low** | **Temporary `401`/`503`** | Cache JWKS with `PyJWKClient(lifespan=3600)`, distinguish unreachable Supabase JWKS (`503`) from cryptographically invalid/expired tokens (`401`), and handle unknown `kid` refresh gracefully. |

---

## 2. Reversible Migration & Instant Rollback Strategy

### Safe Pre-Cutover Rollout
1. Implement all Phase 2 changes behind `VECTOR_BACKEND=chroma` locally first so existing **35/35** tests keep passing continuously.
2. Add `PgVectorStore` + Auth + Storage adapter (`VECTOR_BACKEND=pgvector`) and verify against **`learnmate-ai-app`** on a **`deploy/phase2-backend`** git branch + **Vercel Preview URL** before touching `main` or local defaults!
3. Keep Flutter (`mobile/`) pointing at working local backend during Phase 2 until Phase 2 backend preview verification finishes (`Phase 4` wires Flutter).

### 3-Level Rollback Playbook (Zero Data Loss)
1. **Vercel Deployment Rollback (`< 30 seconds`):** In Vercel Dashboard -> **Deployments** -> promote prior green deployment immediately if a runtime regression appears in production.
2. **Backend Vector Store Fallback (Instant Config Flip):** Set `VECTOR_BACKEND=chroma` locally during development if Supabase undergoes maintenance or inactivity pause (`ChromaVectorStore` remains intact in `backend/rag/vector_store.py`).
3. **Database Additive Safety:** Because Phase 2 **does not drop or alter** any Phase 1 table or RPC (`002_phase2_rate_limiting.sql` is purely additive), rolling back backend code leaves `learnmate-ai-app` Phase 1 schema 100% intact and clean.
