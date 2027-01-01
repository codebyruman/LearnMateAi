# LearnMate AI — Phase 2, Step 2.5: Study Companion Retrieval & Chunk-Limit Benchmark Report

- **Date:** 2027-01-01
- **Baseline:** `main` (`b63f5f6`), unmodified production `MAX_COMPANION_CHUNKS = 8` (`backend/ai_service.py`)
- **Benchmark Mode:** Deterministic offline evaluation (`backend/benchmark_study_companion.py`, `0` live Gemini calls, `₹0` external cost)

---

## 1. Executive Decision

**Recommendation: Preserve `MAX_COMPANION_CHUNKS = 8` as the production default.**

- Short and medium documents (`1–4` chunks, up to `~240,000` chars) exhibit **zero difference** in generation calls, prompt character size, latency, or coverage between `8` and `4`.
- On multi-chapter textbooks (`8–10` chunks, `431,069–538,969` chars), lowering `MAX_COMPANION_CHUNKS` from `8` to `4` halves chapter coverage (**`100% -> 50%`** on 8 chapters; **`80% -> 40%`** on 10 chapters) via sequential prefix truncation (`chunks[:MAX_COMPANION_CHUNKS]`), completely omitting later textbook chapters from generated summaries and topics.
- Keeping `8` preserves full coverage up to `~480,000` chars while projected sequential Flash-Lite execution (`~13.5s–36.0s` estimate) stays well within Vercel's `300s` Fluid Compute timeout, with `ai_heavy` database rate limiting (`6 req / 5 min`, `40 req / day`) guarding burst frequency.

---

## 2. Methodology & Architectural Separation

The benchmark keeps the two Study Companion pipelines strictly separate:

1. **Stage 1 — Study Companion Sequential Chunk Selection (`ai_service.generate_study_companion`)**
   - Unmodified sequential selection: `chunks = split_into_page_chunks(pdf_text, MAX_PDF_CONTEXT_CHARS)` (`60,000` chars/chunk along `--- Page N ---` boundaries) followed by `active_chunks = chunks[:MAX_COMPANION_CHUNKS]`.
   - `1` chunk: single `_call_gemini(...)` synthesis call (`digest_calls = 0`, `generation_calls_total = 1`).
   - `2+` chunks: sequential `_summarize_chunk_digest(...)` calls for each active chunk (`digest_calls = chunks_processed`) plus `1` final synthesis call (`generation_calls_total = chunks_processed + 1`).
   - **Proxy Disclaimer:** Gemini calls are intercepted by `OfflineGeminiProxy`, which emits deterministic section digests and up to `5` spaced topics drawn solely from text present inside each prompt. Therefore **chapter/topic coverage (`chapter_coverage_proxy_pct`) is a deterministic context-completeness proxy, NOT a measurement of real Gemini prose quality or reasoning quality.**

2. **Stage 2 — Separated RAG Topic-to-Page Grounding (`RagService.index_document` + `RagService.resolve_topic_pages`)**
   - Indexed each full PyMuPDF PDF into a temporary local `ChromaVectorStore` (`1,800`-char chunks, `250`-char overlap) using deterministic orthogonal 768-dim chapter keyword embeddings (`BenchmarkEmbeddingService`) and verified citation thresholds (`min_similarity = 0.52`, `top_score - 0.10`, up to `3` pages/topic).
   - Temporary Chroma directories are cleaned up after each run cleanly (`temp_dir.cleanup()`).

---

## 3. Reproducible Offline Evaluation Corpus

Built deterministically in-memory via PyMuPDF (`backend/benchmark_study_companion.py`):

| Fixture ID | Pages | Extracted Chars | Sequential Chunks (`60k`) | Expected Chapters | Purpose |
| :--- | :---: | :---: | :---: | :---: | :--- |
| `bfs_dfs_1ch` | 2 | 438 | **1** | 1 (`BFS & DFS Traversal`) | Short lecture handout control |
| `synthetic_3ch` | 6 | 161,578 | **3** | 3 (`CPU Scheduling` .. `Database Indexing`) | Multi-chunk digest baseline (`< 4` chunks) |
| `synthetic_8ch` | 16 | 431,069 | **8** | 8 (`CPU Scheduling` .. `Distributed Systems`) | Exact `A=8` full vs `B=4` half-truncation test |
| `synthetic_10ch` | 20 | 538,969 | **10** | 10 (`CPU Scheduling` .. `Quantum Mechanics`) | Over-limit truncation ceiling (`80%` vs `40%`) |

Reproduce exact JSON metrics and automated tests offline with:

```powershell
cd backend
.\venv\Scripts\python.exe benchmark_study_companion.py
.\venv\Scripts\python.exe -m unittest test_study_companion_benchmark.py -v
```

---

## 4. Benchmark Results (`MAX_COMPANION_CHUNKS = 8` vs `4`)

### 4.1 Measured Offline Metrics — Stage 1 (Study Companion Selection)

| Fixture | Config | Chunks Proc / Total | Truncation Notice | Gemini Calls (`Digest + Synth`) | Prompt Chars Sent | Chapter Coverage Proxy | PDF Extract + Split (ms) | Offline Companion CPU (ms) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `bfs_dfs_1ch` | **A (8)** | `1 / 1` | No | `1` (`0 + 1`) | `2,312` | **100.0%** (`1/1`) | `1.13` | `0.32` |
| `bfs_dfs_1ch` | **B (4)** | `1 / 1` | No | `1` (`0 + 1`) | `2,312` | **100.0%** (`1/1`) | `1.25` | `0.25` |
| `synthetic_3ch` | **A (8)** | `3 / 3` | No | `4` (`3 + 1`) | `165,042` | **100.0%** (`3/3`) | `42.24` | `2.02` |
| `synthetic_3ch` | **B (4)** | `3 / 3` | No | `4` (`3 + 1`) | `165,042` | **100.0%** (`3/3`) | `39.75` | `2.13` |
| `synthetic_8ch` | **A (8)** | `8 / 8` | **No** | `9` (`8 + 1`) | `437,151` | **100.0%** (`8/8`) | `101.83` | `5.05` |
| `synthetic_8ch` | **B (4)** | `4 / 8` | **Yes** (`first 4 of 8`) | `5` (`4 + 1`) | `219,587` | **50.0%** (`4/8`) | `125.88` | `6.50` |
| `synthetic_10ch` | **A (8)** | `8 / 10` | **Yes** (`first 8 of 10`) | `9` (`8 + 1`) | `437,203` | **80.0%** (`8/10`) | `150.20` | `7.59` |
| `synthetic_10ch` | **B (4)** | `4 / 10` | **Yes** (`first 4 of 10`) | `5` (`4 + 1`) | `219,589` | **40.0%** (`4/10`) | `140.74` | `5.72` |

### 4.2 Measured Offline Metrics — Stage 2 (Separated RAG Topic-to-Page Grounding)

| Fixture | Config | RAG Chunks Indexed | RAG Index (ms) | Topic Lookup (ms) | Topics Evaluated | Topics Cited Correctly | Citation Accuracy |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `bfs_dfs_1ch` | **A (8)** / **B (4)** | `2` | `30.32` / `24.74` | `4.77` / `5.93` | `1` / `1` | `1` / `1` | **100.0%** |
| `synthetic_3ch` | **A (8)** / **B (4)** | `112` | `135.33` / `143.07` | `33.82` / `29.12` | `3` / `3` | `3` / `3` | **100.0%** |
| `synthetic_8ch` | **A (8)** | `304` | `338.76` | `112.79` | `5` (Ch 1, 3, 5, 6, 8) | `5` | **100.0%** |
| `synthetic_8ch` | **B (4)** | `304` | `404.15` | `77.54` | `4` (Ch 1–4 only) | `4` | **100.0%** (Ch 5–8 absent) |
| `synthetic_10ch` | **A (8)** | `378` | `445.04` | `102.59` | `5` (Ch 1, 3, 5, 6, 8) | `5` | **100.0%** |
| `synthetic_10ch` | **B (4)** | `378` | `472.68` | `103.45` | `4` (Ch 1–4 only) | `4` | **100.0%** (Ch 5–10 absent) |

*Note on Stage 1 -> Stage 2 interaction:* Even though RAG indexes the full PDF (`304–378` chunks) in `< 0.5s` locally, any chapter omitted by Stage 1 prefix truncation (`Chapters 5–8` under `B = 4` on `synthetic_8ch`) never appears in `topics`, so those chapters receive zero topic cards or page citations.

### 4.3 Analytical Estimates (Not Measured Live)

Token counts (`chars / 4`) and sequential live Gemini Flash-Lite network latency (`1.5s` optimistic / `2.5s` typical / `4.0s` slow per HTTP call) are **analytical projections**, not live API measurements:

| Fixture | Config | Est. Input Tokens (`chars / 4`) | Projected Latency (`1.5s` / `2.5s` / `4.0s` per call) | Free-Tier `5–15 RPM` Burst Pressure |
| :--- | :---: | :---: | :---: | :---: |
| `bfs_dfs_1ch` | **A (8)** / **B (4)** | `~578` | `1.5s / 2.5s / 4.0s` | `LOW` |
| `synthetic_3ch` | **A (8)** / **B (4)** | `~41,260` | `6.0s / 10.0s / 16.0s` | `MODERATE` |
| `synthetic_8ch` | **A (8)** | `~109,288` | `13.5s / 22.5s / 36.0s` | `HIGH` (`9` calls in one burst) |
| `synthetic_8ch` | **B (4)** | `~54,897` | `7.5s / 12.5s / 20.0s` | `MODERATE` (`5` calls in one burst) |
| `synthetic_10ch` | **A (8)** | `~109,301` | `13.5s / 22.5s / 36.0s` | `HIGH` (`9` calls in one burst) |
| `synthetic_10ch` | **B (4)** | `~54,897` | `7.5s / 12.5s / 20.0s` | `MODERATE` (`5` calls in one burst) |

---

## 5. Trade-Off Analysis & Limitations

1. **Completeness vs. API Call Budget:** Reducing `8 -> 4` saves `4` Gemini calls (`-44.4%`) and `~217k` prompt chars (`-49.8%`) **only** when a PDF exceeds `4` chunks (`~240,000` chars), at the direct cost of cutting covered syllabus chapters in half (`50%` on 8-chunk textbooks, `40%` on 10-chunk textbooks).
2. **Offline Proxy Limitation:** `OfflineGeminiProxy` and `BenchmarkEmbeddingService` measure structural chunking, prompt budgets, call counts, chapter inclusion, and deterministic RAG matching cleanly without spend, but **cannot** evaluate live Gemini synthesis nuance, free-tier `429` throttling probability under concurrent real users, or live Supabase PgVector network RTT.
3. **Why Prefix Truncation Should Not Shrink Before Telemetry:** If real production logs later show Gemini `429 RESOURCE_EXHAUSTED` spikes on multi-chapter PDFs, the recommended future improvement (deferred beyond Step 2.5) is stride/stratified chapter selection rather than shrinking `MAX_COMPANION_CHUNKS` to `4` and silently discarding the second half of textbooks.

---

## 6. Automated Verification

Executed cleanly offline in `backend/test_study_companion_benchmark.py` (`7` test methods covering 1-chunk, 3-chunk, 8-chunk, 10-chunk PDFs, truncation notices, generation call counts, prompt char budgets, chapter coverage proxies, separated RAG citation grounding, and `MAX_COMPANION_CHUNKS = 8` default preservation).
