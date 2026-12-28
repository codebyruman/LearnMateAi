# LearnMate AI — API Documentation

- **Base URL (Local):** `http://localhost:8000` (Android Emulator: `http://10.0.2.2:8000`)
- **Interactive Docs:** `/docs` (Swagger UI) and `/redoc`
- **Content Types:** `application/json`, `multipart/form-data` (for PDF uploads)

---

## 1. Health Check

### `GET /health`
Verifies that the FastAPI server is running.

**Response (`200 OK`):**
```json
{
  "status": "ok",
  "service": "LearnMate AI Backend"
}
```

---

## 2. AI Study Notes / Summarization (Core / Working)

### `POST /api/v1/summarize`
Extracts text from an uploaded PDF via PyMuPDF and generates structured study notes using the Google Gemini API.

**Request (`multipart/form-data`):**
- `file`: PDF file (required)
- `document_id`: String identifier (optional)
- `style`: `"concise"` | `"detailed"` | `"exam_focused"` (optional, default: `"exam_focused"`)

**Response (`200 OK`):**
```json
{
  "document_id": "doc_12345",
  "title": "Operating Systems Unit 2.pdf",
  "summary": "High-level overview of the document...",
  "key_points": [
    "Point 1...",
    "Point 2..."
  ],
  "notes_markdown": "## Key Concepts\n..."
}
```

---

## 3. Chat with PDF (Working)

### `POST /chat-pdf` (Portfolio Active) / `POST /api/v1/chat` (Planned Cloud)
Answers user questions grounded in a specific PDF's content.

**Implemented Multipart Request (`POST /chat-pdf`):**
- `file`: PDF file (required)
- `question`: Student question string (required)
- `history`: JSON-encoded array of `{ "role": "user" | "assistant", "text": "..." }` (optional, default `"[]"`)

**Implemented Response (`200 OK`):**
```json
{
  "filename": "Operating Systems Unit 2.pdf",
  "answer": "A process is an independent execution unit with its own memory space..."
}
```

---

## 4. AI Quiz Generator (Working)

### `POST /quiz-pdf` (Portfolio Active) / `POST /api/v1/quiz/generate` (Planned Cloud)
Generates practice multiple-choice questions from a document.

**Implemented Multipart Request (`POST /quiz-pdf`):**
- `file`: PDF file (required)
- `num_questions`: Integer (`1`–`20`, optional, default `5`)
- `difficulty`: `"easy"` | `"medium"` | `"hard"` (optional, default `"medium"`)

**Implemented Response (`200 OK`):**
```json
{
  "filename": "Operating Systems Unit 2.pdf",
  "difficulty": "medium",
  "questions": [
    {
      "id": "q1",
      "question": "Which scheduling algorithm can cause starvation?",
      "options": ["Round Robin", "Priority Scheduling", "FCFS", "None"],
      "correct_index": 1,
      "explanation": "Low-priority processes may wait indefinitely..."
    }
  ]
}
```

---

## 5. AI Flashcards Generator (Working)

### `POST /flashcards-pdf` (Portfolio Active) / `POST /api/v1/flashcards/generate` (Planned Cloud)
Generates front/back flashcards for quick revision.

**Implemented Multipart Request (`POST /flashcards-pdf`):**
- `file`: PDF file (required)
- `count`: Integer (`1`–`25`, optional, default `10`)

**Implemented Response (`200 OK`):**
```json
{
  "filename": "Operating Systems Unit 2.pdf",
  "flashcards": [
    {
      "id": "fc_001",
      "front": "Define Deadlock.",
      "back": "A state where two or more processes wait indefinitely for resources held by each other."
    }
  ]
}
```

---

## 5.1 AI Study Companion (Working)

### `POST /study-companion`
Extracts PDF text via PyMuPDF (handling multi-chapter PDFs through sequential page-chunk map-reduce) and returns both a 9-part structured student summary and 3–5 topic-grounded YouTube educational search queries via Gemini (`gemini-3.1-flash-lite`). Preserves existing `POST /summarize-pdf`.

**Multipart Request:**
- `file`: PDF file (required)

**Implemented Response (`200 OK`):**
```json
{
  "success": true,
  "document": { "name": "Machine Learning.pdf" },
  "summary": {
    "title": "Introduction to Machine Learning",
    "overview": "Student-friendly overview...",
    "introduction": "Why the topic matters...",
    "important_concepts": [
      { "title": "Supervised Learning", "explanation": "..." }
    ],
    "key_points": ["..."],
    "definitions": [{ "term": "Label", "definition": "..." }],
    "examples": ["..."],
    "formulas_or_terms": ["..."],
    "revision_notes": ["..."],
    "markdown": "## Document Overview\n..."
  },
  "topics": [
    {
      "name": "Supervised Learning",
      "description": "Learn how models train using labelled data.",
      "search_query": "supervised learning explained with examples",
      "level": "Intermediate"
    }
  ],
  "metadata": {
    "model": "gemini-3.1-flash-lite",
    "chunks_processed": 1,
    "total_chunks": 1
  }
}
```

---

## 6. Data Retrieval Endpoints (Planned)

- `GET /api/v1/documents` — List user's uploaded PDFs.
- `GET /api/v1/documents/{document_id}/notes` — Retrieve saved AI study notes.
- `GET /api/v1/history` — Retrieve chronological study activities.

---

## 7. Standard Error Format

```json
{
  "detail": "Descriptive error message explaining what went wrong."
}
```
Common status codes: `400` (Invalid file/request), `404` (Document not found), `422` (Validation error), `429` (Rate limit exceeded), `500` (Internal/AI error).