# LearnMate AI — RAG Technology Evaluation

> **Phase:** 1 (Research & Architecture Planning Only)  
> **Verification Note:** Gemini embedding models, SDK methods, deprecation schedules, and Python 3.14 wheel compatibility were checked against current official Google documentation and the active `backend/venv` environment.

---

## 1. PDF Ingestion (`pdf_service.py` + `rag/ingestion_service.py`)

### Recommended Approach
Extend `backend/pdf_service.py` (which already uses `pymupdf>=1.24.0`, installed `2.2`) rather than introducing `pypdf` or `pdfplumber`:
- Keep `extract_pdf_text(pdf_bytes) -> str` unchanged for backward compatibility.
- Add `extract_pdf_pages(pdf_bytes) -> list[PageContent]` returning structured per-page items:
  - `page_number: int` (1-indexed, matching `PdfPreviewScreen` and `PdfControllerPinch` page numbers)
  - `text: str` (normalized whitespace while preserving paragraph breaks)
  - `char_count: int`
- Compute `content_hash = hashlib.sha256(pdf_bytes).hexdigest()` alongside `total_pages` so duplicate re-uploads can be skipped without calling the embedding API.

### Scanned PDFs & OCR Evaluation
- **Current behavior:** `pdf_service.py:29-33` raises `ValueError("No extractable text found. This PDF may contain scanned images.")`, which `main.py` converts into HTTP `422`.
- **Should OCR be in initial RAG release?** **No (defer as optional Phase 5/6 enhancement).** Adding local OCR (`pytesseract` + Tesseract native binaries + Poppler on Windows/Linux) adds significant binary deployment complexity and breaks lightweight Windows/cloud setup.
- **Best future OCR path for LearnMate AI:** Either (a) detect sparse/image-only pages (`len(text) < 30` with embedded images) and return a clear `422` message guiding users to text-based PDFs initially, or (b) add an optional **Gemini multimodal page OCR fallback** (rendering image-only pages via PyMuPDF `page.get_pixmap()` and transcribing with `gemini-3.1-flash-lite`) so no external OS Tesseract binary is ever required.

---

## 2. Text Chunking Strategy

### Parameters Evaluated
- **Target chunk size:** `1,800` characters (`~400–450` tokens), hard max `2,400` characters (`~600` tokens) — safely inside `gemini-embedding-001`'s `2,048`-token input window while remaining small enough for high-precision semantic retrieval.
- **Overlap:** `250` characters (`~50–65` tokens, ~14% overlap) between consecutive chunks *within the same logical section*, preserving context across paragraph splits.
- **Page boundaries & metadata preservation:**
  - Chunk **page-by-page first** (never blindly concatenate the whole PDF and slice across page borders without tracking offsets).
  - Split within each page on `\n\n` (paragraphs) -> `\n` -> sentence punctuation (`. ` / `? ` / `! `) -> whitespace, falling back to fixed windows only for unbroken text.
  - **Short trailing pages (< 300 chars):** May optionally carry `page_number` (start page) + `page_end` metadata if merged with the next page, OR remain standalone chunks tagged with exact `page_number` so citations never misreport pages. **Recommendation:** Keep strict per-page attribution (`page_number` exact integer) as the primary rule; merge tiny header-only fragments only while recording `page_start` and `page_end`.
- **Very long PDFs (100–500+ pages):**
  - Process chunks in bounded batches (e.g., 25–50 chunks per `embed_content` request) with an explicit max-page/chunk safety cap for local portfolio mode (e.g., `MAX_INDEX_CHUNKS = 1500` or configurable limit) and clear `413`/`422` errors before memory or free-tier TPM exhaustion.
- **Chunk Identity:** Deterministic ID: `"{user_id}:{document_id}:{content_hash[:12]}:{chunk_index:05d}"`, plus stored metadata:
  - `document_id: str`
  - `user_id: str` (default `"local_default"` until auth)
  - `filename: str`
  - `content_hash: str`
  - `page_number: int` (and `page_end: int`)
  - `chunk_index: int`
  - `char_count: int`
  - `embedding_model: str`
  - `embedding_dim: int`

---

## 3. Embeddings Model Evaluation (Official Google Gemini Docs Verified)

> **Critical distinction:** `gemini-3.1-flash-lite` (currently used in `backend/ai_service.py`) is a **text generation model**, NOT an embedding model. Calling `generate_content` cannot produce dense retrieval vectors, and calling `embed_content` requires a dedicated embedding model.

### Model Comparison (Verified Current Status)

| Model | Official Status | Max Input | Dimensions | Multimodal | Recommendation |
|---|---|---|---|---|---|
| **`gemini-embedding-001`** | **Active / Stable GA** | **2,048 tokens** | **3072 default**; Matryoshka (MRL): `768`, `1536`, `3072` | Text (100+ languages) | **RECOMMENDED for LearnMate AI** |
| `gemini-embedding-2` (ex-`gemini-embedding-2-preview`, transitioned Nov 6, 2026) | Active GA | Multimodal | Multimodal unified space | Text, Image, Audio, Video | Overkill for text-chunk PDF RAG; reserve if indexing page images/diagrams later |
| `text-embedding-004` | **Retired / Shut down (Jan 14, 2026)** | — | — | — | **DO NOT USE** (returns `404` / unsupported) |
| `embedding-001` | Legacy | — | — | — | **DO NOT USE** |

### Recommended Configuration
- **Model:** `"gemini-embedding-001"`
- **SDK Method (verified present in installed `google-genai==3.9.0`):**
  `client.models.embed_content(model="gemini-embedding-001", contents=..., config=types.EmbedContentConfig(...))`
  - Verified `types.EmbedContentConfig` fields available in `backend/venv`: `task_type`, `title`, `output_dimensionality`, `mime_type`, `auto_truncate`, `http_options`.
- **Asymmetric Task Types (crucial for RAG accuracy):**
  - Indexing PDF chunks: `task_type="RETRIEVAL_DOCUMENT"` (and optionally `title=filename` when supported for `RETRIEVAL_DOCUMENT`!).
  - Embedding student questions: `task_type="RETRIEVAL_QUERY"`.
- **Recommended Dimension (`output_dimensionality`):** **`768`** (Matryoshka Representation Learning).
  - *Why `768` instead of `3072`?* `768` cuts ChromaDB disk footprint, memory usage, and cosine similarity latency by **4x** while retaining near-peak retrieval accuracy for student study PDFs.
  - **Dimension & Model Compatibility Rule:** Store `embedding_model` and `embedding_dim` in collection/chunk metadata (or embed both into the Chroma collection name, e.g., `learnmate_chunks_gemini_001_768`). Changing either model or dimension requires re-indexing — never mix `768`-dim and `3072`-dim vectors in one collection.

### Cost & Rate-Limit Impact
- **Google AI Studio Free Tier (`gemini-embedding-001`):** $0 cost; typical baseline caps are tightly scoped (~100 RPM / ~30,000 TPM / ~1,000 RPD, subject to AI Studio project dashboard limits).
- **Paid Tier:** **$0.15 per 1M input tokens** standard (**$0.075 per 1M** via Batch API), and prompts/documents are not used to improve Google products.
- **Architectural implications:**
  1. **Batch chunks into fewer API calls** (`contents=[chunk1, chunk2, ...]` bounded by ~8,000–12,000 tokens per request, well under the ~30k TPM free-tier spike).
  2. **Hash-check before embedding:** If `document_id` is already indexed with the same `content_hash`, skip `embed_content` completely (zero API cost).
  3. **Respect 429 / backoff:** Handle `429 RESOURCE_EXHAUSTED` with bounded exponential backoff (`tenacity` is already installed in `backend/venv`) and map exhaustion to HTTP `429` or `503` instead of generic `500`.

---

## 4. Vector Database Evaluation: ChromaDB vs. PostgreSQL + pgvector

| Criterion | **ChromaDB (`chromadb.PersistentClient`)** | **PostgreSQL + `pgvector`** |
|---|---|---|
| **Local Setup & Ops** | Zero external server; embeds directly inside FastAPI process with local folder `./data/chroma/` | Requires running PostgreSQL daemon + `pgvector` extension locally or Docker |
| **Semantic Search** | Native cosine similarity (`hnsw:space: "cosine"`) out of the box | Native cosine distance `<=>` with HNSW/IVFFlat indexes |
| **Metadata Filtering & Tenant Isolation** | `where={"$and": [{"document_id": doc_id}, {"user_id": user_id}]}` | Standard SQL `WHERE user_id = $1 AND document_id = $2` |
| **Restart Persistence** | Persists SQLite + HNSW segment files on disk via `PersistentClient(path=...)` | Full ACID relational durability |
| **Duplicate Prevention & Deletion** | Deterministic IDs / `collection.get(where=...)` check + `collection.delete(where={"document_id": ...})` | Unique constraints (`UNIQUE(document_id, chunk_index)`) + `ON DELETE CASCADE` |
| **Auth / Relational Joins (Future Prod)** | Vector metadata only (needs separate relational DB for users, quotas, quiz history) | **Single source of truth** joining `users`, `documents`, `chunks`, `study_notes`, `quizzes` |
| **Cloud Deployment Fit** | Works on single stateful container/volume (`Chroma Server` or EBS), less ideal for multi-replica serverless scaling | Ideal for multi-replica horizontal production (Supabase, Neon, Cloud SQL, RDS) |

### Initial Recommendation & Critical Environment Caveat
- **Initial Recommendation:** **ChromaDB (`PersistentClient`)**, wrapped behind an abstract `VectorStore` interface in `backend/rag/vector_store.py` so `main.py` and `retrieval_service.py` never import `chromadb` internals directly.
  - *Why ChromaDB initially?* Matches LearnMate AI's current zero-database portfolio setup (no Docker/Postgres required for a student running `uvicorn main:app` on Windows 11), persists across restarts in `backend/data/chroma/`, supports fast cosine search + exact `document_id`/`user_id` metadata filtering, and keeps future migration to PostgreSQL + `pgvector` isolated to one adapter file.
- **IMPORTANT Python 3.14 Environment Constraint Found During Inspection:**
  - The current virtual environment (`backend/venv`) runs **Python 3.14.10**, and `chromadb` binary wheel dependencies (`chroma-hnswlib`, tokenizers/pydantic v1 shims) historically lag behind Python 3.14 on Windows PyPI (`onnxruntime 1.32.0` is already present, but `chromadb` itself must be verified).
  - **Phase 2 Gate 0 (Before writing RAG DB code):** Run a dry-run install check (`pip install --dry-run chromadb`) inside `backend/venv`.
    - **Plan A (Preferred):** If `chromadb` installs cleanly with prebuilt wheels on Python 3.14, proceed directly.
    - **Plan B (Contingency):** Use a **Python 3.12 or 3.13** virtual environment for `backend/venv` (where `chromadb` wheels are officially supported) **OR** use SQLite + `numpy` cosine index (`numpy 2.5.5` is already installed in `backend/venv`!) behind the same `VectorStore` interface for local development until `pgvector` in production.

---

## 5. Grounded Retrieval Pipeline & Hallucination Safeguards

1. **Receive question:** Validate non-empty `question`, `document_id`, and `user_id` (`"local_default"` initially).
2. **Verify index presence:** Check vector store count for `(user_id, document_id)`. If missing, return `404` (`"Document not indexed yet"`).
3. **Query embedding:** Call `gemini-embedding-001` with `task_type="RETRIEVAL_QUERY"` and `output_dimensionality=768`.
4. **Metadata-filtered search:** Query `top_k = 6` chunks filtered strictly by `{"$and": [{"document_id": document_id}, {"user_id": user_id}]}`.
5. **Relevance threshold & deduplication:** Discard chunks whose cosine distance exceeds a conservative similarity cutoff (e.g., `similarity < 0.35`, tuned during Phase 3 evaluation), ensure at least top-1/top-2 fallback check, and cap total context characters (`~10,000–12,000` chars) ordered by `(page_number, chunk_index)`.
6. **Grounded prompt construction (`gemini-3.1-flash-lite`):**
   - Wrap each retrieved chunk with explicit provenance: `[Source: Page {page_number}, Chunk {chunk_index}]\n{text}`.
   - Enforce strict system rules: answer **only** from retrieved excerpts, cite page numbers (`Page X`), include conversation history (last ~6–8 turns for follow-up coreference like `"explain that formula"`), and **explicitly refuse/state gaps** (`"The uploaded PDF does not appear to contain information about..."`) when evidence is insufficient.
   - Note: Fix the live-tested `genai.Client` reliability gap in `ai_service.py` by configuring explicit `types.HttpOptions(timeout=60000)` + disabling stale idle keepalive sockets + running blocking Gemini calls via `asyncio.to_thread(...)`.
7. **Return structured answer + verifiable sources:** Return `answer`, `grounded: bool`, and `sources: [{page_number, chunk_index, excerpt, score}]` so the student can tap a source pill and inspect the exact PDF page in `PdfPreviewScreen`.
