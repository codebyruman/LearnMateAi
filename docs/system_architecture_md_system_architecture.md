# LearnMate AI — System Architecture

## 1. High-Level Architecture Overview

LearnMate AI follows a decoupled **Client–Server Architecture** to keep mobile rendering fast while protecting AI credentials and isolating heavy document processing on the backend.

```text
+-----------------------------------+
|      Flutter Mobile App           |
|  (Android / Material 3 Dark UI)   |
|  - PDF Library & Reader           |
|  - Local Search & Bookmarks       |
|  - AI Notes / Chat / Quiz UI      |
+-----------------+-----------------+
                  |
                  |  HTTPS / REST (JSON / Multipart)
                  v
+-----------------------------------+
|         FastAPI Backend           |
|           (Python 3.x)            |
|  - REST API Routers               |
|  - Request Validation (Pydantic)  |
|  - Rate Limiting & Auth (Prod)    |
+-------+-------------------+-------+
        |                   |
        v                   v
+---------------+   +---------------+
|   PyMuPDF     |   | Google Gemini |
|   (fitz)      |   |      API      |
| Text Extract  |   |  AI Content   |
+---------------+   +---------------+
        |
        v
+-----------------------------------+
|   Persistence / Storage Layer     |
|  - Portfolio: Local Storage / DB  |
|  - Production: Cloud DB & Blob    |
+-----------------------------------+
```

---

## 2. Core Components

### 2.1 Flutter Mobile Application (Frontend)
- Handles all user interaction, PDF rendering, local search, and persistent bookmarks.
- Maintains a clean separation between presentation (`screens`/`widgets`), state management, domain models, and API services.
- Never stores or calls the Google Gemini API key directly.

### 2.2 FastAPI Backend (Application Server)
- Exposes RESTful endpoints for PDF summarization, Q&A, quiz generation, flashcard creation, and data retrieval.
- Orchestrates text extraction via PyMuPDF before constructing structured prompts for Gemini.
- Handles validation, error formatting, timeouts, and (in production) authentication, authorization, and rate limiting.

### 2.3 PyMuPDF (`fitz`) Service
- Extracts clean, structured text page-by-page from uploaded PDF files.
- Sanitizes whitespace and prepares page-referenced chunks so AI outputs stay grounded in the source document.

### 2.4 Google Gemini API Integration
- Dedicated backend service module responsible for prompt templating, model invocation, retry/error handling, and parsing structured JSON/Markdown responses.

---

## 3. Architectural Principles

1. **Separation of Concerns:** Keep UI, business logic, data access, and external AI calls strictly separated.
2. **Backend-Only Secrets:** All API keys (including `GEMINI_API_KEY`) live exclusively in backend environment variables.
3. **Service-Oriented Modules:** Isolate PDF parsing, Gemini prompting, and persistence into focused services so each can be tested and swapped independently.
4. **Cloud-Migration Readiness:** Every core entity carries a `document_id` and (for production) a `user_id` so local storage can migrate cleanly to PostgreSQL/cloud storage.
5. **Portfolio-First Simplicity:** Avoid unnecessary infrastructure overhead during local development while keeping clean interfaces for production hardening.