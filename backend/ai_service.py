
import os

from dotenv import load_dotenv
from google import genai
from google.genai import types


# Load environment variables from backend/.env
load_dotenv()

# Read the Gemini API key securely
api_key = os.getenv("GEMINI_API_KEY")

if not api_key:
    raise RuntimeError("GEMINI_API_KEY is missing from .env")

# Create the Gemini client
client = genai.Client(api_key=api_key)

MAX_PDF_CONTEXT_CHARS = 60000


def _prepare_pdf_context(pdf_text: str) -> str:
    """Validate and bound PDF text length before sending to Gemini."""
    cleaned = pdf_text.strip()
    if not cleaned:
        raise ValueError("PDF text cannot be empty.")
    if len(cleaned) > MAX_PDF_CONTEXT_CHARS:
        return (
            cleaned[:MAX_PDF_CONTEXT_CHARS]
            + "\n\n[Note: Document truncated for context limit.]"
        )
    return cleaned


def _call_gemini(prompt: str, failure_prefix: str) -> str:
    """Invoke Gemini model and return non-empty text or raise RuntimeError."""
    try:
        response = client.models.generate_content(
            model="gemini-3.1-flash-lite",
            contents=prompt,
            config=types.GenerateContentConfig(
                thinking_config=types.ThinkingConfig(
                    thinking_level="low"
                )
            )
        )

        if not response.text:
            raise RuntimeError("Gemini returned an empty response.")

        return response.text

    except Exception as error:
        raise RuntimeError(
            f"{failure_prefix}: {error}"
        ) from error


def generate_pdf_summary(pdf_text: str) -> str:
    """
    Generate a study-friendly summary of extracted PDF text.
    """
    context_text = _prepare_pdf_context(pdf_text)

    prompt = f"""
You are LearnMate AI, an intelligent study assistant.

Analyze the following PDF content and create a detailed,
student-friendly study summary.

Organize the response using these sections:

1. Chapter Overview
2. Important Topics and Headings
3. Key Points
4. Important Definitions
5. Examples and Explanations
6. Quick Revision Notes

Instructions:
- Use simple and understandable English.
- Preserve important technical terms.
- Explain difficult concepts clearly.
- Use bullet points wherever appropriate.
- Do not invent information that is absent from the PDF.
- Focus on information useful for exams and revision.

PDF CONTENT:

{context_text}
"""

    return _call_gemini(prompt, "Gemini summarization failed")


def answer_pdf_question(
    pdf_text: str,
    question: str,
    history: list[dict[str, str]] | None = None,
) -> str:
    """
    Answer a student's question grounded strictly in the provided PDF text.
    """
    context_text = _prepare_pdf_context(pdf_text)

    cleaned_question = question.strip()
    if not cleaned_question:
        raise ValueError("Question cannot be empty.")

    history_lines = []
    for item in (history or [])[-8:]:
        role = "Student" if item.get("role") == "user" else "Tutor"
        text = str(item.get("text", "")).strip()
        if text:
            history_lines.append(f"{role}: {text}")

    history_block = "\n".join(history_lines) if history_lines else "None"

    prompt = f"""
You are LearnMate AI, a helpful personal study tutor.

Answer the student's question using ONLY the PDF content provided below.

Rules:
- Explain concepts clearly in simple, student-friendly language.
- Reference page numbers (e.g., Page 3) when visible in the extracted text.
- If the answer is not present in the PDF content, clearly say that the document does not cover it instead of guessing.
- Keep the answer focused, structured, and easy to read on mobile.

RECENT CONVERSATION:
{history_block}

STUDENT QUESTION:
{cleaned_question}

PDF CONTENT:
{context_text}
"""

    return _call_gemini(prompt, "Gemini chat failed")
