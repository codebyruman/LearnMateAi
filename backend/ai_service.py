
import json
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


def _call_gemini(
    prompt: str,
    failure_prefix: str,
    response_mime_type: str | None = None,
) -> str:
    """Invoke Gemini model and return non-empty text or raise RuntimeError."""
    try:
        config_kwargs = {
            "thinking_config": types.ThinkingConfig(
                thinking_level="low"
            )
        }
        if response_mime_type:
            config_kwargs["response_mime_type"] = response_mime_type

        response = client.models.generate_content(
            model="gemini-3.1-flash-lite",
            contents=prompt,
            config=types.GenerateContentConfig(**config_kwargs),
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


def _parse_json_payload(raw_text: str) -> object:
    """Strip optional markdown code fences and parse JSON."""
    cleaned = raw_text.strip()
    if cleaned.startswith("```"):
        lines = cleaned.splitlines()
        if lines and lines[0].startswith("```"):
            lines = lines[1:]
        if lines and lines[-1].strip() == "```":
            lines = lines[:-1]
        cleaned = "\n".join(lines).strip()
    return json.loads(cleaned)


def generate_pdf_quiz(
    pdf_text: str,
    num_questions: int = 5,
    difficulty: str = "medium",
) -> list[dict]:
    """
    Generate multiple-choice quiz questions grounded strictly in PDF text.
    """
    context_text = _prepare_pdf_context(pdf_text)
    count = max(3, min(15, num_questions))
    normalized_difficulty = difficulty.strip().lower()
    if normalized_difficulty not in {"easy", "medium", "hard"}:
        normalized_difficulty = "medium"

    prompt = f"""
You are LearnMate AI, an academic assessment generator.

Create exactly {count} multiple-choice quiz questions of "{normalized_difficulty}" difficulty
based ONLY on the PDF content below.

Return valid JSON as an object with a "questions" array. Each item must have:
- "id": string (e.g., "q1")
- "question": clear question text
- "options": array of exactly 4 distinct answer choices
- "correct_index": integer from 0 to 3 indicating the right option
- "explanation": concise explanation citing the concept from the PDF

PDF CONTENT:
{context_text}
"""

    raw = _call_gemini(
        prompt,
        "Gemini quiz generation failed",
        response_mime_type="application/json",
    )

    try:
        payload = _parse_json_payload(raw)
    except json.JSONDecodeError as error:
        raise RuntimeError("AI returned invalid quiz JSON.") from error

    items = payload.get("questions") if isinstance(payload, dict) else payload
    if not isinstance(items, list):
        raise RuntimeError("AI quiz response did not contain a questions list.")

    validated = []
    for idx, item in enumerate(items, start=1):
        if not isinstance(item, dict):
            continue
        question = str(item.get("question", "")).strip()
        options = item.get("options")
        correct_index = item.get("correct_index")
        explanation = str(item.get("explanation", "")).strip()

        if (
            question
            and isinstance(options, list)
            and len(options) == 4
            and isinstance(correct_index, int)
            and 0 <= correct_index < 4
        ):
            validated.append(
                {
                    "id": str(item.get("id") or f"q{idx}"),
                    "question": question,
                    "options": [str(opt).strip() for opt in options],
                    "correct_index": correct_index,
                    "explanation": explanation or "Review this section in the PDF.",
                }
            )

    if not validated:
        raise RuntimeError("No valid quiz questions could be parsed from AI output.")

    return validated


def generate_pdf_flashcards(
    pdf_text: str,
    count: int = 10,
) -> list[dict]:
    """
    Generate front/back revision flashcards grounded strictly in PDF text.
    """
    context_text = _prepare_pdf_context(pdf_text)
    card_count = max(3, min(20, count))

    prompt = f"""
You are LearnMate AI, a study flashcard creator for active recall.

Create exactly {card_count} high-yield flashcards based ONLY on the PDF content below.

Return valid JSON as an object with a "flashcards" array. Each item must have:
- "id": string (e.g., "fc1")
- "front": concise question, term, or prompt (1-2 sentences max)
- "back": clear, memorable answer or explanation grounded in the PDF

PDF CONTENT:
{context_text}
"""

    raw = _call_gemini(
        prompt,
        "Gemini flashcard generation failed",
        response_mime_type="application/json",
    )

    try:
        payload = _parse_json_payload(raw)
    except json.JSONDecodeError as error:
        raise RuntimeError("AI returned invalid flashcards JSON.") from error

    items = payload.get("flashcards") if isinstance(payload, dict) else payload
    if not isinstance(items, list):
        raise RuntimeError("AI response did not contain a flashcards list.")

    validated = []
    for idx, item in enumerate(items, start=1):
        if not isinstance(item, dict):
            continue
        front = str(item.get("front", "")).strip()
        back = str(item.get("back", "")).strip()
        if front and back:
            validated.append(
                {
                    "id": str(item.get("id") or f"fc{idx}"),
                    "front": front,
                    "back": back,
                }
            )

    if not validated:
        raise RuntimeError("No valid flashcards could be parsed from AI output.")

    return validated
