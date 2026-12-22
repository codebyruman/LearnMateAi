# LearnMate AI — Gemini AI Integration

## 1. Security Rule
- **Never** embed the `GEMINI_API_KEY` in the Flutter mobile app.
- All calls to the Google Gemini API **must** originate from the FastAPI backend using environment variables.

---

## 2. Backend Processing Pipeline

```text
PDF Upload -> PyMuPDF Text Extraction -> Clean & Truncate/Chunk -> Prompt Builder -> Gemini API -> Parse & Validate -> JSON Response
```

1. **Text Extraction (`pdf_service.py`):** Use `fitz.open()` from PyMuPDF to extract text page by page.
2. **Context Preparation:** Remove excessive whitespace. For very large PDFs, truncate safely or chunk by page range to stay within token limits and maintain response speed.
3. **Prompting (`gemini_service.py`):** Use clear system instructions that anchor Gemini strictly to the provided study text to minimize hallucinations.
4. **Structured Output:** Request clean Markdown for study notes and strict JSON schemas for quizzes and flashcards so the Flutter client can render them reliably.

---

## 3. Prompt Guidelines by Feature

- **AI Study Notes:** Request a concise overview, bulleted key concepts, definitions, and exam-relevant takeaways formatted in clean Markdown.
- **Chat with PDF:** Instruct the model to answer *only* using the provided PDF text, explain concepts clearly for a college student, and say so honestly if the answer is not in the document.
- **Quiz Generator:** Request valid JSON with `question`, `options` (4 items), `correct_index`, and a brief `explanation`.
- **Flashcards:** Request valid JSON with `front` (concise term/question) and `back` (clear, memorable answer).

---

## 4. Resilience & Error Handling
- Handle API timeouts, quota/rate-limit errors (`429`), and malformed JSON responses gracefully.
- Return clean, user-friendly HTTP error messages to the Flutter app rather than raw stack traces.