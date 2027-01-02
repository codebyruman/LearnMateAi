# LearnMate AI — Phase 2 Per-User API Rate Limiting Design

> **Why In-Memory Limiters Fail on Vercel:** Vercel Fluid Compute spins up and recycles isolated Python serverless instances independently; an in-memory `dict` resets on cold start and splits counters across concurrent instances.  
> **Zero-Extra-Infra Goal:** Reuse **Supabase PostgreSQL** (`₹0/month`) instead of adding paid Redis / Upstash tiers.

---

## 1. Phase 1 Schema Check & Proposed Additive Migration (`002_phase2_rate_limiting.sql`)

- **Verified Fact:** `docs/deployment/001_initial_learnmate_schema.sql` contains the 11 domain tables (`profiles`, `documents`, `document_chunks`, `bookmarks`, `study_notes`, `chat_messages`, `quizzes`, `quiz_attempts`, `flashcards`, `study_activities`, `study_tasks`) and does **not** yet contain a rate-limit counter table.
- **Recommended Minimal Addition (Do NOT alter Phase 1 tables):** A tiny standalone SQL migration (`002_phase2_rate_limiting.sql`, executed only upon Phase 2 approval):
  1. Table `public.api_rate_limits (user_id UUID, bucket TEXT, window_start TIMESTAMPTZ, request_count INTEGER, PRIMARY KEY (user_id, bucket, window_start))` with strict RLS (`auth.uid() = user_id`).
  2. `SECURITY INVOKER` atomic RPC `public.consume_rate_limit(p_bucket TEXT, p_max_requests INTEGER, p_window_seconds INTEGER) -> TABLE (allowed BOOLEAN, remaining INTEGER, retry_after_seconds INTEGER)` using fixed epoch-aligned windows + `INSERT ... ON CONFLICT DO UPDATE` (and deleting expired windows `window_start < NOW() - INTERVAL '2 days'` lazily so storage stays `< 1 MB`).

---

## 2. Bucket Design & Justified Personal-Tier Quotas

Limits are tuned to protect Google Gemini Developer API Free Tier (`~5–15 RPM` on `gemini-3.1-flash-lite`; `~100 RPM / 1,000 RPD` on `gemini-embedding-001`) while **never blocking genuine single-student study sessions**:

| Route Group / Bucket | Proposed Limits (Window) | Justification for Personal Student Use & Free Tier Protection |
|---|---|---|
| **`ai_heavy`** (`/study-companion`, `/quiz-pdf`, `/flashcards-pdf`) | **6 req / 5 min** AND **40 req / day** | A single `/study-companion` on a textbook runs up to `MAX_COMPANION_CHUNKS` + synthesis + topic embeddings (up to 15 Gemini calls), and a 50-question quiz runs up to 4 Gemini calls. `6 / 5 min` allows rapid consecutive study generation across several PDFs while stopping loops/abuse before hitting Gemini RPM bans. |
| **`ai_chat`** (`/rag/ask`, `/chat-pdf`, `/summarize-pdf`) | **15 req / 5 min** AND **150 req / day** | Conversational Ask-Your-PDF Q&A uses 1 embedding + 1 generation call (~3s/turn). Allows 3 sustained Q&A messages per minute for interactive studying without triggering Free Tier `429`. |
| **`rag_index`** (`/rag/documents/index`) | **10 req / 10 min** AND **50 req / day** | Cached/duplicate PDFs skip BEFORE rate limit or count lightly? Even better: check `content_hash` cache **before** counting against `rag_index` quota (or check cache first inside FastAPI -> `0` Gemini embedding tokens!). 10 new uploads/10 min covers multi-PDF library imports cleanly. |
| **`read_delete`** (`GET /health`, `GET /rag/documents/{id}/status`, `DELETE /rag/documents/{id}`) | **No strict Gemini limit** (or generous **60 / min** status check; **never block `DELETE`**) | Status polling & document deletion clean up storage and free quotas — blocking deletes would trap user data! |

---

## 3. HTTP `429` Contract & Gemini Exhaustion Behavior

- **Server-Side Limiter Rejection:** Return **HTTP `429 Too Many Requests`** with:
  - Header `Retry-After: <seconds>`
  - JSON `{"detail": "Daily/burst study request limit reached. Please wait <seconds>s before trying again."}` (matching existing Flutter `responseData['detail']` parser cleanly!).
- **Upstream Gemini `429 RESOURCE_EXHAUSTED` (`ai_service.py:GeminiRateLimitError`):**
  - Preserved HTTP `429` mapping with friendly retry message and optional `Retry-After: 30` header.
  - **Strict `₹0` Rule:** Zero automatic fallback to paid models, zero billing tier escalation, and zero silent retry storms (`_MAX_GEMINI_RETRIES = 2` with `0.8s`/`1.6s` backoff remains capped).

---

## 4. `MAX_COMPANION_CHUNKS`: `8` vs `4` Benchmark Comparison (Unchanged Until Measured)

| Dimension | `MAX_COMPANION_CHUNKS = 8` (Current Default, `ai_service.py:678`) | `MAX_COMPANION_CHUNKS = 4` (Proposed Option) |
|---|---|---|
| **Max PDF Coverage (`60,000` chars/chunk)** | Up to **`480,000` chars** (`~160–240` textbook pages before slicing ends) | Up to **`240,000` chars** (`~80–120` pages covered in digest mode) |
| **Worst-Case Gemini API Calls per `/study-companion`** | `8` chunk digests + `1` JSON synthesis + `1` index batch + `5` topic queries = **up to 15 calls** | `4` chunk digests + `1` JSON synthesis + `1` index batch + `5` topic queries = **up to 11 calls** |
| **Latency & Vercel 300s Risk** | Higher sequential latency (`8` digests); higher probability of hitting Gemini Free `5–15 RPM` on back-to-back textbook runs | ~40–50% faster digest phase and lower RPM burst pressure |
| **Quality Tradeoff** | Full coverage of long 150–240 page syllabi | Misses second half of `240k–480k` char textbooks unless digest limit is raised to `120k` chars/chunk |

**Policy Recommendation (Gravitas + Ponytail):** Keep `MAX_COMPANION_CHUNKS` defaulting to `8` (exposed cleanly via env var `os.getenv("MAX_COMPANION_CHUNKS", "8")`) and **do not shrink it to `4` blindly**. During Phase 2 integration testing, measure live latency and Gemini `429` frequency on a 150-page PDF comparing `8` vs `4` before changing defaults.
