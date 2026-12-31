import json
import logging
import os
import re
import time
from typing import Callable, Literal, TypeVar

import httpx
from dotenv import load_dotenv
from google import genai
from google.genai import errors as genai_errors
from google.genai import types
from pydantic import BaseModel, Field, ValidationError


# Load environment variables from backend/.env
load_dotenv()

# Read the Gemini API key securely
api_key = os.getenv("GEMINI_API_KEY")

if not api_key:
    raise RuntimeError("GEMINI_API_KEY is missing from .env")

_GEMINI_HTTP_TIMEOUT_MS = 60000
_TRANSIENT_HTTP_STATUS_CODES = {429, 500, 502, 503, 504}
_MAX_GEMINI_RETRIES = 2

# Create the Gemini client with explicit request timeout and no stale pooled keepalive sockets
client = genai.Client(
    api_key=api_key,
    http_options=types.HttpOptions(
        timeout=_GEMINI_HTTP_TIMEOUT_MS,
        client_args={"limits": httpx.Limits(max_keepalive_connections=0)},
    ),
)

MAX_PDF_CONTEXT_CHARS = 60000
_T = TypeVar("_T")


class GeminiRateLimitError(RuntimeError):
    """Raised when Gemini quota or rate limits (HTTP 429) are exhausted."""


def _is_rate_limit_error(error: Exception) -> bool:
    if isinstance(error, genai_errors.APIError) and error.code == 429:
        return True
    message = str(error).lower()
    return "429" in message or "resource_exhausted" in message or "quota" in message


def _is_transient_gemini_error(error: Exception) -> bool:
    if isinstance(error, genai_errors.APIError):
        return error.code in _TRANSIENT_HTTP_STATUS_CODES
    if isinstance(error, (httpx.TimeoutException, httpx.TransportError, TimeoutError, ConnectionError)):
        return True
    message = str(error).lower()
    return any(code in message for code in ("429", "503", "504", "timed out", "timeout", "connection reset"))


def retry_gemini_call(fn: Callable[[], _T], failure_prefix: str) -> _T:
    """Execute a Gemini SDK call with bounded exponential backoff on transient failures."""
    last_error: Exception | None = None
    for attempt in range(_MAX_GEMINI_RETRIES + 1):
        try:
            return fn()
        except Exception as error:
            last_error = error
            if attempt < _MAX_GEMINI_RETRIES and _is_transient_gemini_error(error):
                time.sleep(0.8 * (2 ** attempt))
                continue
            break

    assert last_error is not None
    if _is_rate_limit_error(last_error):
        raise GeminiRateLimitError(
            f"{failure_prefix}: rate limit exceeded. Please wait briefly and try again."
        ) from last_error
    raise RuntimeError(f"{failure_prefix}: {last_error}") from last_error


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
    max_output_tokens: int | None = None,
) -> str:
    """Invoke Gemini model and return non-empty text or raise RuntimeError."""
    config_kwargs: dict = {
        "thinking_config": types.ThinkingConfig(
            thinking_level="low"
        )
    }
    if response_mime_type:
        config_kwargs["response_mime_type"] = response_mime_type
    if max_output_tokens is not None:
        config_kwargs["max_output_tokens"] = max_output_tokens

    def _invoke() -> str:
        response = client.models.generate_content(
            model="gemini-3.1-flash-lite",
            contents=prompt,
            config=types.GenerateContentConfig(**config_kwargs),
        )
        if not response.text:
            raise RuntimeError("Gemini returned an empty response.")
        return response.text

    return retry_gemini_call(_invoke, failure_prefix)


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


MIN_GENERATION_COUNT = 1
MAX_GENERATION_COUNT = 50
_MAX_ITEMS_PER_CALL = 25
_MAX_GENERATION_ATTEMPTS = 4


def _normalize_dedup_key(text: str) -> str:
    return " ".join(text.strip().lower().split())


def _validate_requested_count(count: int, label: str) -> int:
    if not isinstance(count, int) or isinstance(count, bool):
        raise ValueError(f"{label} must be a whole number.")
    if count < MIN_GENERATION_COUNT or count > MAX_GENERATION_COUNT:
        raise ValueError(
            f"{label} must be between {MIN_GENERATION_COUNT} and {MAX_GENERATION_COUNT}."
        )
    return count


def generate_pdf_quiz(
    pdf_text: str,
    num_questions: int = 5,
    difficulty: str = "medium",
) -> list[dict]:
    """
    Generate multiple-choice quiz questions grounded strictly in PDF text.
    Supports dynamic counts from 1 to 50 with deduplication and bounded top-up recovery.
    """
    context_text = _prepare_pdf_context(pdf_text)
    target_count = _validate_requested_count(num_questions, "num_questions")
    normalized_difficulty = difficulty.strip().lower()
    if normalized_difficulty not in {"easy", "medium", "hard"}:
        normalized_difficulty = "medium"

    collected: list[dict] = []
    seen_questions: set[str] = set()
    last_parse_error: str | None = None

    for attempt in range(_MAX_GENERATION_ATTEMPTS):
        remaining = target_count - len(collected)
        if remaining <= 0:
            break

        batch_size = min(remaining, _MAX_ITEMS_PER_CALL)
        exclusion_block = ""
        if collected:
            existing_titles = "\n".join(
                f"- {item['question']}" for item in collected[-40:]
            )
            exclusion_block = (
                "\nDO NOT repeat, paraphrase, or overlap with any of these "
                "already generated questions:\n"
                f"{existing_titles}\n"
            )

        prompt = f"""
You are LearnMate AI, an academic assessment generator.

Create EXACTLY {batch_size} distinct multiple-choice quiz questions of "{normalized_difficulty}" difficulty
based ONLY on the PDF content below.
{exclusion_block}
Requirements:
- Return exactly {batch_size} items in the "questions" array.
- Every question must test a distinct concept or detail from the PDF.
- Every item must have exactly 4 distinct non-empty answer choices in "options".
- "correct_index" must be an integer 0, 1, 2, or 3 matching the right option.
- "explanation" must cite the concept from the PDF.

Return valid JSON as an object with a "questions" array:
{{
  "questions": [
    {{
      "id": "q1",
      "question": "Clear distinct question?",
      "options": ["Option A", "Option B", "Option C", "Option D"],
      "correct_index": 0,
      "explanation": "Concise explanation grounded in the PDF."
    }}
  ]
}}

PDF CONTENT:
{context_text}
"""
        raw = _call_gemini(
            prompt,
            "Gemini quiz generation failed",
            response_mime_type="application/json",
            max_output_tokens=8192,
        )

        try:
            payload = _parse_json_payload(raw)
        except json.JSONDecodeError as error:
            last_parse_error = f"AI returned invalid quiz JSON: {error}"
            if attempt == 0 and not collected:
                continue
            break

        items = payload.get("questions") if isinstance(payload, dict) else payload
        if not isinstance(items, list):
            last_parse_error = "AI quiz response did not contain a questions list."
            if attempt == 0 and not collected:
                continue
            break

        added_this_round = 0
        for item in items:
            if not isinstance(item, dict):
                continue
            question = str(item.get("question", "")).strip()
            options = item.get("options")
            correct_index = item.get("correct_index")
            explanation = str(item.get("explanation", "")).strip()

            if (
                not question
                or not isinstance(options, list)
                or len(options) != 4
                or isinstance(correct_index, bool)
                or not isinstance(correct_index, int)
                or not (0 <= correct_index < 4)
            ):
                continue

            cleaned_options = [str(opt).strip() for opt in options]
            if any(not opt for opt in cleaned_options):
                continue
            if len({_normalize_dedup_key(opt) for opt in cleaned_options}) < 4:
                continue

            dedup_key = _normalize_dedup_key(question)
            if dedup_key in seen_questions:
                continue

            seen_questions.add(dedup_key)
            next_idx = len(collected) + 1
            collected.append(
                {
                    "id": f"q{next_idx}",
                    "question": question,
                    "options": cleaned_options,
                    "correct_index": correct_index,
                    "explanation": explanation or "Review this section in the PDF.",
                }
            )
            added_this_round += 1
            if len(collected) >= target_count:
                break

        if added_this_round == 0 and collected:
            break

    if not collected:
        raise RuntimeError(
            last_parse_error
            or "No valid quiz questions could be parsed from AI output."
        )

    return collected


def generate_pdf_flashcards(
    pdf_text: str,
    count: int = 10,
) -> list[dict]:
    """
    Generate front/back revision flashcards grounded strictly in PDF text.
    Supports dynamic counts from 1 to 50 with deduplication and bounded top-up recovery.
    """
    context_text = _prepare_pdf_context(pdf_text)
    target_count = _validate_requested_count(count, "count")

    collected: list[dict] = []
    seen_fronts: set[str] = set()
    last_parse_error: str | None = None

    for attempt in range(_MAX_GENERATION_ATTEMPTS):
        remaining = target_count - len(collected)
        if remaining <= 0:
            break

        batch_size = min(remaining, _MAX_ITEMS_PER_CALL)
        exclusion_block = ""
        if collected:
            existing_fronts = "\n".join(
                f"- {item['front']}" for item in collected[-40:]
            )
            exclusion_block = (
                "\nDO NOT repeat, paraphrase, or duplicate any of these "
                "already generated flashcards:\n"
                f"{existing_fronts}\n"
            )

        prompt = f"""
You are LearnMate AI, a study flashcard creator for active recall.

Create EXACTLY {batch_size} distinct high-yield flashcards based ONLY on the PDF content below.
{exclusion_block}
Requirements:
- Return exactly {batch_size} items in the "flashcards" array.
- Each flashcard must cover a distinct concept, term, or mechanism from the PDF.
- "front": concise question, term, or prompt (1-2 sentences max).
- "back": clear, memorable answer or explanation grounded in the PDF.

Return valid JSON as an object with a "flashcards" array:
{{
  "flashcards": [
    {{
      "id": "fc1",
      "front": "Concise distinct prompt?",
      "back": "Clear answer grounded in the PDF."
    }}
  ]
}}

PDF CONTENT:
{context_text}
"""
        raw = _call_gemini(
            prompt,
            "Gemini flashcard generation failed",
            response_mime_type="application/json",
            max_output_tokens=8192,
        )

        try:
            payload = _parse_json_payload(raw)
        except json.JSONDecodeError as error:
            last_parse_error = f"AI returned invalid flashcards JSON: {error}"
            if attempt == 0 and not collected:
                continue
            break

        items = payload.get("flashcards") if isinstance(payload, dict) else payload
        if not isinstance(items, list):
            last_parse_error = "AI response did not contain a flashcards list."
            if attempt == 0 and not collected:
                continue
            break

        added_this_round = 0
        for item in items:
            if not isinstance(item, dict):
                continue
            front = str(item.get("front", "")).strip()
            back = str(item.get("back", "")).strip()
            if not front or not back:
                continue

            dedup_key = _normalize_dedup_key(front)
            if dedup_key in seen_fronts or dedup_key == _normalize_dedup_key(back):
                continue

            seen_fronts.add(dedup_key)
            next_idx = len(collected) + 1
            collected.append(
                {
                    "id": f"fc{next_idx}",
                    "front": front,
                    "back": back,
                }
            )
            added_this_round += 1
            if len(collected) >= target_count:
                break

        if added_this_round == 0 and collected:
            break

    if not collected:
        raise RuntimeError(
            last_parse_error or "No valid flashcards could be parsed from AI output."
        )

    return collected


GEMINI_MODEL_NAME = "gemini-3.1-flash-lite"
MAX_COMPANION_CHUNKS = 8


class StudyConceptItem(BaseModel):
    title: str
    explanation: str


class StudyDefinitionItem(BaseModel):
    term: str
    definition: str


class LearningTopicItem(BaseModel):
    name: str
    description: str
    search_query: str
    level: Literal["Beginner", "Intermediate", "Advanced"] = "Intermediate"
    page_numbers: list[int] = Field(default_factory=list)


class StudyCompanionSummary(BaseModel):
    title: str
    overview: str
    introduction: str
    important_concepts: list[StudyConceptItem] = Field(default_factory=list)
    key_points: list[str] = Field(default_factory=list)
    definitions: list[StudyDefinitionItem] = Field(default_factory=list)
    examples: list[str] = Field(default_factory=list)
    formulas_or_terms: list[str] = Field(default_factory=list)
    revision_notes: list[str] = Field(default_factory=list)
    markdown: str = ""


class StudyCompanionOutput(BaseModel):
    summary: StudyCompanionSummary
    topics: list[LearningTopicItem] = Field(default_factory=list)
    chunks_processed: int = 1
    total_chunks: int = 1


def split_into_page_chunks(
    pdf_text: str,
    max_chars: int = MAX_PDF_CONTEXT_CHARS,
) -> list[str]:
    """
    Split extracted PDF text along page boundaries into sequential chunks
    each <= [max_chars] so multi-chapter documents retain full coverage.
    """
    cleaned = pdf_text.strip()
    if not cleaned:
        raise ValueError("PDF text cannot be empty.")

    if len(cleaned) <= max_chars:
        return [cleaned]

    pages = [
        segment.strip()
        for segment in re.split(r"(?=\n*--- Page \d+ ---)", cleaned)
        if segment.strip()
    ]
    if not pages:
        pages = [cleaned]

    chunks: list[str] = []
    current_parts: list[str] = []
    current_len = 0

    for page in pages:
        if len(page) > max_chars:
            if current_parts:
                chunks.append("\n\n".join(current_parts))
                current_parts = []
                current_len = 0
            for start in range(0, len(page), max_chars):
                chunks.append(page[start : start + max_chars])
            continue

        separator_len = 2 if current_parts else 0
        if current_len + separator_len + len(page) > max_chars and current_parts:
            chunks.append("\n\n".join(current_parts))
            current_parts = [page]
            current_len = len(page)
        else:
            current_parts.append(page)
            current_len += separator_len + len(page)

    if current_parts:
        chunks.append("\n\n".join(current_parts))

    return chunks


def _normalize_topic_level(raw_level: object) -> Literal["Beginner", "Intermediate", "Advanced"]:
    normalized = str(raw_level or "").strip().lower()
    if normalized == "beginner":
        return "Beginner"
    if normalized == "advanced":
        return "Advanced"
    return "Intermediate"


def _render_companion_markdown(summary: StudyCompanionSummary) -> str:
    """Build clean Markdown representation for persistence, search, copy, and share."""
    blocks: list[str] = []

    if summary.overview:
        blocks.append(f"## Document Overview\n{summary.overview}")
    if summary.introduction:
        blocks.append(f"## Introduction\n{summary.introduction}")
    if summary.important_concepts:
        concept_lines = "\n".join(
            f"- **{c.title}:** {c.explanation}"
            for c in summary.important_concepts
        )
        blocks.append(f"## Important Concepts\n{concept_lines}")
    if summary.key_points:
        points = "\n".join(f"- {point}" for point in summary.key_points)
        blocks.append(f"## Key Points\n{points}")
    if summary.definitions:
        defs = "\n".join(
            f"- **{d.term}:** {d.definition}" for d in summary.definitions
        )
        blocks.append(f"## Important Definitions\n{defs}")
    if summary.examples:
        ex_lines = "\n".join(f"- {example}" for example in summary.examples)
        blocks.append(f"## Relevant Examples\n{ex_lines}")
    if summary.formulas_or_terms:
        ft_lines = "\n".join(f"- {item}" for item in summary.formulas_or_terms)
        blocks.append(f"## Formulas & Technical Terms\n{ft_lines}")
    if summary.revision_notes:
        rev_lines = "\n".join(f"- {note}" for note in summary.revision_notes)
        blocks.append(f"## Final Revision Points\n{rev_lines}")

    return "\n\n".join(blocks).strip()


def _summarize_chunk_digest(chunk_text: str, index: int, total: int) -> str:
    """Extract a structured digest from one sequential section of a long PDF."""
    prompt = f"""
You are LearnMate AI. This is section {index} of {total} from a longer study PDF.

Extract key study facts ONLY from this section in compact bullet points covering:
- Main section heading / topic
- Key concepts and student-friendly explanations
- Important definitions, formulas, or technical terms
- Concrete examples present in this section

Do not invent facts absent from this text.

SECTION CONTENT:
{chunk_text}
"""
    return _call_gemini(
        prompt,
        f"Gemini chunk summarization failed on section {index}/{total}",
    ).strip()


def _clean_str_list(raw: object) -> list[str]:
    if not isinstance(raw, list):
        return []
    return [str(item).strip() for item in raw if str(item).strip()]


def generate_study_companion(
    pdf_text: str,
    document_name: str | None = None,
) -> StudyCompanionOutput:
    """
    Generate a structured student-friendly PDF summary plus 3-5 topic-grounded
    YouTube search queries using Gemini structured JSON output.
    Handles long multi-chapter PDFs via sequential page-chunk map-reduce.
    """
    chunks = split_into_page_chunks(pdf_text, MAX_PDF_CONTEXT_CHARS)
    total_chunks = len(chunks)
    active_chunks = chunks[:MAX_COMPANION_CHUNKS]
    chunks_processed = len(active_chunks)

    if chunks_processed == 1:
        source_material = active_chunks[0]
        source_label = "PDF CONTENT"
    else:
        digests = [
            f"### Document Part {idx} of {chunks_processed}\n"
            + _summarize_chunk_digest(chunk, idx, chunks_processed)
            for idx, chunk in enumerate(active_chunks, start=1)
        ]
        source_material = "\n\n".join(digests)
        if total_chunks > chunks_processed:
            source_material += (
                f"\n\n[Note: Synthesized first {chunks_processed} of {total_chunks} document parts.]"
            )
        source_label = "COMBINED DOCUMENT SECTION DIGESTS"

    doc_hint = f'Document filename (for title context only): "{document_name}"\n' if document_name else ""

    prompt = f"""
You are LearnMate AI, an expert academic study companion for students.

Analyze the actual document content below and return ONE valid JSON object matching this exact schema:
{{
  "summary": {{
    "title": "Concise study title grounded in the PDF",
    "overview": "2-4 sentence student-friendly document overview",
    "introduction": "Clear introduction explaining the core subject and why it matters",
    "important_concepts": [
      {{ "title": "Concept name", "explanation": "Clear student-friendly explanation grounded in the PDF" }}
    ],
    "key_points": ["Key takeaway 1", "Key takeaway 2"],
    "definitions": [
      {{ "term": "Technical term", "definition": "Accurate definition from the PDF" }}
    ],
    "examples": ["Relevant example supported by the PDF (omit or leave empty if none)"],
    "formulas_or_terms": ["Formula or specialized term from the PDF (empty list if none)"],
    "revision_notes": ["High-yield final revision point for exams"]
  }},
  "topics": [
    {{
      "name": "Specific learning topic from the PDF",
      "description": "1-sentence explanation of what the student will learn",
      "search_query": "descriptive educational youtube search query e.g. supervised learning explained with examples",
      "level": "Beginner | Intermediate | Advanced"
    }}
  ]
}}

Strict rules:
- Ground EVERY summary point and topic strictly in the content below; never invent facts.
- Identify 3 to 5 genuinely important, distinct learning topics covered in the PDF (fewer only if a very short PDF truly has fewer distinct topics; never pad with unrelated filler).
- Write clear, natural YouTube educational search queries suitable for finding concept lectures or tutorials (no URLs, video IDs, or channel guesses).
- Use simple, accurate language suited for students.

{doc_hint}
{source_label}:
{source_material}
"""

    raw = _call_gemini(
        prompt,
        "Gemini Study Companion generation failed",
        response_mime_type="application/json",
    )

    try:
        payload = _parse_json_payload(raw)
    except json.JSONDecodeError as error:
        raise RuntimeError("AI returned invalid Study Companion JSON.") from error

    if not isinstance(payload, dict) or not isinstance(payload.get("summary"), dict):
        raise RuntimeError("AI response did not include a structured summary object.")

    raw_summary = payload["summary"]
    raw_concepts = [
        StudyConceptItem(
            title=str(item.get("title", "")).strip(),
            explanation=str(item.get("explanation", "")).strip(),
        )
        for item in (raw_summary.get("important_concepts") or [])
        if isinstance(item, dict)
        and str(item.get("title", "")).strip()
        and str(item.get("explanation", "")).strip()
    ]
    raw_definitions = [
        StudyDefinitionItem(
            term=str(item.get("term", "")).strip(),
            definition=str(item.get("definition", "")).strip(),
        )
        for item in (raw_summary.get("definitions") or [])
        if isinstance(item, dict)
        and str(item.get("term", "")).strip()
        and str(item.get("definition", "")).strip()
    ]

    summary_title = str(raw_summary.get("title") or document_name or "Study Companion").strip()
    summary_overview = str(raw_summary.get("overview") or "").strip()
    summary_intro = str(raw_summary.get("introduction") or "").strip()
    if not summary_overview and not raw_concepts and not raw_summary.get("key_points"):
        raise RuntimeError("AI returned an empty Study Companion summary.")

    summary = StudyCompanionSummary(
        title=summary_title,
        overview=summary_overview or summary_intro,
        introduction=summary_intro,
        important_concepts=raw_concepts,
        key_points=_clean_str_list(raw_summary.get("key_points")),
        definitions=raw_definitions,
        examples=_clean_str_list(raw_summary.get("examples")),
        formulas_or_terms=_clean_str_list(raw_summary.get("formulas_or_terms")),
        revision_notes=_clean_str_list(raw_summary.get("revision_notes")),
    )
    summary.markdown = _render_companion_markdown(summary)

    seen_topics: set[str] = set()
    validated_topics: list[LearningTopicItem] = []
    for item in (payload.get("topics") or []):
        if not isinstance(item, dict):
            continue
        name = str(item.get("name", "")).strip()
        description = str(item.get("description", "")).strip()
        search_query = str(item.get("search_query", "")).strip() or f"{name} explained tutorial"
        key = name.lower()
        if name and key not in seen_topics:
            seen_topics.add(key)
            validated_topics.append(
                LearningTopicItem(
                    name=name,
                    description=description or f"Learn the fundamentals of {name}.",
                    search_query=search_query,
                    level=_normalize_topic_level(item.get("level")),
                )
            )
        if len(validated_topics) >= 5:
            break

    try:
        return StudyCompanionOutput(
            summary=summary,
            topics=validated_topics,
            chunks_processed=chunks_processed,
            total_chunks=total_chunks,
        )
    except ValidationError as error:
        raise RuntimeError(f"AI Study Companion validation failed: {error}") from error


def format_chat_history(history: list[dict[str, str]] | None, limit: int = 8) -> str:
    """Format recent user/assistant turns into a concise prompt block."""
    history_lines = []
    for item in (history or [])[-limit:]:
        role = "Student" if item.get("role") == "user" else "Tutor"
        text = str(item.get("text", "")).strip()
        if text:
            history_lines.append(f"{role}: {text}")
    return "\n".join(history_lines) if history_lines else "None"


def generate_grounded_rag_answer(
    question: str,
    retrieved_chunks: list[dict],
    history: list[dict[str, str]] | None = None,
) -> dict:
    """
    Generate an answer strictly grounded in retrieved PDF chunks.
    Returns {"grounded": bool, "answer": str}.
    """
    cleaned_question = question.strip()
    if not cleaned_question:
        raise ValueError("Question cannot be empty.")

    if not retrieved_chunks:
        return {
            "grounded": False,
            "answer": (
                "The uploaded PDF does not appear to contain relevant information "
                "to answer this question."
            ),
        }

    context_blocks = []
    for chunk in retrieved_chunks:
        page_num = chunk.get("page_number", "?")
        chunk_idx = chunk.get("chunk_index", 0)
        text = str(chunk.get("text", "")).strip()
        if text:
            context_blocks.append(f"[Source: Page {page_num}, Chunk {chunk_idx}]\n{text}")

    if not context_blocks:
        return {
            "grounded": False,
            "answer": (
                "The uploaded PDF does not appear to contain relevant information "
                "to answer this question."
            ),
        }

    history_block = format_chat_history(history)
    excerpts_text = "\n\n".join(context_blocks)

    prompt = f"""
You are LearnMate AI, a strict document-grounded personal study tutor.

Answer the student's question using ONLY the retrieved PDF excerpts below.
Do NOT use outside knowledge to fill in missing facts.

Return ONE valid JSON object:
{{
  "grounded": true,
  "answer": "Clear student-friendly explanation citing page numbers like (Page 3)."
}}

Rules:
- If the retrieved excerpts contain sufficient evidence to answer the question, set "grounded": true and write a clear, accurate explanation citing the relevant page numbers (e.g., Page 2).
- If the retrieved excerpts do NOT contain the answer or only mention unrelated terms, set "grounded": false and explain clearly that the uploaded PDF does not cover this question.

RECENT CONVERSATION:
{history_block}

STUDENT QUESTION:
{cleaned_question}

RETRIEVED PDF EXCERPTS:
{excerpts_text}
"""

    raw = _call_gemini(
        prompt,
        "Gemini RAG answer generation failed",
        response_mime_type="application/json",
        max_output_tokens=2048,
    )

    try:
        payload = _parse_json_payload(raw)
        if (
            isinstance(payload, dict)
            and isinstance(payload.get("answer"), str)
            and isinstance(payload.get("grounded"), bool)
        ):
            answer_text = payload["answer"].strip()
            if not answer_text:
                raise ValueError("Empty RAG answer")
            return {
                "grounded": payload["grounded"],
                "answer": answer_text,
            }
        logging.getLogger(__name__).warning(
            "Gemini RAG returned unexpected JSON structure (keys=%s); falling back to ungrounded.",
            list(payload.keys()) if isinstance(payload, dict) else type(payload).__name__,
        )
    except (json.JSONDecodeError, ValueError) as error:
        logging.getLogger(__name__).warning(
            "Gemini RAG returned malformed JSON (%s, raw_len=%d); falling back to ungrounded.",
            type(error).__name__,
            len(raw),
        )

    return {
        "grounded": False,
        "answer": (
            "I could not verify a grounded answer from the retrieved PDF excerpts. "
            "Please try rephrasing your question."
        ),
    }

