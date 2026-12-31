# LearnMate AI — RAG Data Flow & Document Lifecycle

> **Phase:** 1 (Architecture Planning Only)

---

## 1. Current State vs. RAG Target Lifecycle

### 1.1 Current Stateless Lifecycle (Baseline)
```text
Flutter App (SharedPreferences + learnmate_pdfs/<id>.pdf)
   |-- [Chat turn 1] --> POST /chat-pdf (full PDF binary + question)
   |                        --> pdf_service.extract_pdf_text()
   |                        --> ai_service._prepare_pdf_context()[:60000]
   |                        --> Gemini generate_content() -> plain text answer
   |-- [Chat turn 2] --> Re-uploads full PDF binary again!
   |-- [Delete PDF]  --> Local files/SharedPreferences wiped (backend has nothing)
```

### 1.2 Target RAG Lifecycle
```mermaid
sequenceDiagram
    autonumber
    participant UI as Flutter App (Library / ChatPdf / Preview)
    participant API as FastAPI (/rag/*)
    participant ING as pdf_service + rag/ingestion_service
    participant EMB as rag/embedding_service (gemini-embedding-001)
    participant VDB as rag/vector_store (ChromaDB PersistentClient)
    participant LLM as ai_service (gemini-3.1-flash-lite)

    Note over UI,VDB: 1. Index Once (On Upload or First Chat Open)
    UI->>API: GET /rag/documents/{doc_id}/status
    API->>VDB: Query metadata (user_id + document_id)
    VDB-->>API: {indexed: false}
    UI->>API: POST /rag/documents/index (file, document_id)
    API->>ING: extract_pdf_pages() + SHA-256 content_hash + chunking
    API->>VDB: Check existing hash for (user_id, document_id)
    alt Hash matches & compatible
        VDB-->>API: Reuse existing chunks (skip embedding API)
    else New or changed PDF
        ING-->>EMB: Batched chunk texts (task_type=RETRIEVAL_DOCUMENT, dim=768)
        EMB-->>API: Dense vectors
        API->>VDB: Replace old doc chunks + upsert new chunks & metadata
    end
    API-->>UI: 200 OK {indexed, total_pages, chunk_count}

    Note over UI,LLM: 2. Ask Your PDF (Fast JSON-Only Q&A)
    UI->>API: POST /rag/ask {document_id, question, history, top_k}
    API->>EMB: Embed question (task_type=RETRIEVAL_QUERY, dim=768)
    API->>VDB: Cosine top-k search WHERE user_id=? AND document_id=?
    VDB-->>API: Top-k chunks + distance scores + page_number metadata
    alt Below relevance floor or 0 hits
        API-->>UI: 200 {grounded: false, answer: "Not found in PDF...", sources: []}
    else Grounded context found
        API->>LLM: Prompt [Source: Page X] chunks + history + question
        LLM-->>API: Grounded explanation with page references
        API-->>UI: 200 {grounded: true, answer, sources: [{page_number, excerpt, similarity}]}
    end
    UI->>UI: Render answer + "Page X" source chips -> tap jumps PdfPreviewScreen to Page X!
```

---

## 2. Document Isolation & Ownership Guardrails

Every vector stored in `backend/rag/vector_store.py` carries mandatory isolation metadata:

| Metadata Key | Type | Example | Purpose |
|---|---|---|---|
| `document_id` | `str` | `"1797355864476264"` | Matches `SavedDocument.id` in Flutter |
| `user_id` | `str` | `"local_default"` (prod: auth `sub`) | Tenant isolation; prevents cross-user ID collisions |
| `content_hash` | `str` | `"e3b0c44298fc..."` (SHA-256) | Duplicate/re-upload detection without re-embedding |
| `filename` | `str` | `"OS_Notes.pdf"` | Human-readable provenance |
| `page_number` | `int` | `4` (1-indexed) | Primary PDF page for clickable source jump |
| `page_end` | `int` | `4` | Supports tiny merged boundary segments cleanly |
| `chunk_index` | `int` | `11` | Deterministic ordering inside document |
| `embedding_model` | `str` | `"gemini-embedding-001"` | Model compatibility verification |
| `embedding_dim` | `int` | `768` | Dimension compatibility verification |
| `indexed_at` | `str` | ISO-8601 UTC timestamp | Audit & status visibility |

### Isolation Rules
1. **Strict Composite Filter:** All vector queries and deletions enforce `where={"$and": [{"user_id": user_id}, {"document_id": document_id}]}`. Never run an unfiltered similarity search across the collection in user-facing features.
2. **Duplicate Re-upload Prevention:** Because `SavedDocument.id` in `DocumentStorageService.savePdf()` uses a microsecond timestamp (`DateTime.now().microsecondsSinceEpoch`), re-importing the exact same file creates a new `document_id`.
   - For the **same `document_id`**: matching `content_hash` returns cached status immediately.
   - Optional lightweight cache lookup: if the same `(user_id, content_hash)` already exists under another document? **Decision (`/ponytail`):** Do NOT share vectors across distinct `document_id`s (deleting one copy must never break the other copy's retrieval!). Checking `content_hash` per `(user_id, document_id)` is clean, bug-free, and safe against delete races.
3. **Atomic Re-indexing (Avoid Empty Window):** When `force_reindex=true` or `content_hash` changes:
   - Embed the new chunks **first** before deleting old vectors for `document_id`.
   - If Gemini embedding fails, the previous valid index remains intact!
   - Once new vectors are computed, write new versioned chunk IDs (or delete old `content_hash != new_hash` chunks after upsert) so partial failure never leaves orphaned half-indexed state.

---

## 3. Deletion Synchronization (Flutter + Backend)

When the user deletes a PDF in `LibraryScreen` -> `DocumentStorageService.deleteDocument(documentId)`:
1. Local deletion runs first as today (file on disk + `SharedPreferences` bookmarks, study notes, chat history, quizzes, flashcards, and study history).
2. `AiChatService` (or `RagService`) triggers `DELETE /rag/documents/{document_id}` in a `try/catch`.
3. **Offline Delete Resilience:** If the backend is unreachable during offline deletion on Android:
   - Local deletion **must succeed immediately** (never block local cleanup on network).
   - Store `documentId` in a tiny `SharedPreferences` pending-cleanup list (`pending_rag_deletes`), and flush `DELETE /rag/documents/{id}` opportunistically on the next successful backend call (`/status`, `/index`, `/ask`).

---

## 4. Feature-by-Feature Integration Data Flow

| LearnMate AI Feature | Retrieval Strategy | Why | Source Data Returned |
|---|---|---|---|
| **Ask Your PDF (`ChatPdfScreen`)** | **Direct Top-k RAG** (`top_k = 5`, similarity threshold, conversation history) | Answers pinpoint questions across PDFs of any length (50–500 pages) without hitting 60k truncation | `answer`, `grounded`, `sources` (`page_number`, `excerpt`, `similarity`) |
| **AI Study Companion (`/study-companion`)** | **Document-wide Map-Reduce** (`split_into_page_chunks`, NOT top-k RAG) | Whole-document summary + 3–5 syllabus topics require global coverage across every chapter; top-k misses unqueried chapters | Structured `StudyCompanionSummary` + `topics` (can optionally enrich topics with matching page numbers from vector index) |
| **AI Quiz (`/quiz-pdf`, 1–50)** | **Adaptive:** Direct `< 60k` chars; **Stratified Index Sampling** for `>= 60k` chars | Prevents truncation at char 60,000 while keeping distinct, diverse questions across all chapters | `questions` (`id`, `question`, `options`, `correct_index`, `explanation` with optional page hint) |
| **AI Flashcards (`/flashcards-pdf`, 1–50)** | **Adaptive:** Direct `< 60k` chars; **Stratified Index Sampling** for `>= 60k` chars | Ensures 20–50 cards cover the whole textbook instead of just Chapter 1 | `flashcards` (`id`, `front`, `back`) |

---

## 5. Flutter Persistence Compatibility

- **`ChatMessage` (`mobile/lib/models/chat_message.dart`):**
  - Currently stores `{id, documentId, role, text, createdAt}`.
  - Extend cleanly with an optional nullable/defaulted field: `final List<RagSourceReference> sources;` (defaults to `const []`).
  - Existing stored messages in `SharedPreferences` (`chat_history_<docId>`) lacking `'sources'` deserialize seamlessly with `sources: const []`.
- **Zero Impact on Existing Keys:** `'saved_documents'`, `'bookmarks_<docId>'`, `'study_note_<docId>'`, `'quiz_questions_<docId>'`, `'quiz_attempts_<docId>'`, `'flashcards_<docId>'`, `'study_activities'`, and `'user_profile_settings'` require zero breaking schema changes.
