
import asyncio
import json
import os
import re

from fastapi import FastAPI, File, Form, Header, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

from pdf_service import extract_pdf_text
from ai_service import (
    GeminiRateLimitError,
    LearningTopicItem,
    MAX_PDF_CONTEXT_CHARS,
    StudyCompanionSummary,
    answer_pdf_question,
    generate_pdf_flashcards,
    generate_pdf_quiz,
    generate_pdf_summary,
    generate_study_companion,
)
from models.rag_models import (
    RagAskRequest,
    RagAskResponse,
    RagDeleteResponse,
    RagDocumentStatusResponse,
    RagIndexResponse,
)
from rag.retrieval_service import (
    DocumentNotIndexedError,
    IndexCompatibilityError,
    RagService,
)
from rag.vector_store import VectorStoreError

_SAFE_ID_PATTERN = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
_DEV_APP_ENVS = {"development", "dev", "local", "test"}
_UPLOAD_CHUNK_BYTES = 1024 * 1024
MAX_UPLOAD_SIZE_BYTES = int(os.getenv("MAX_UPLOAD_SIZE_MB", "20")) * 1024 * 1024

rag_service = RagService()


app = FastAPI(
    title="LearnMate AI",
    description="AI-powered learning assistant",
    version="1.0.0"
)


app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/")
def home():
    return {
        "message": "Welcome to LearnMate AI!",
        "status": "Backend is running"
    }


@app.get("/health")
def health():
    return {
        "status": "healthy"
    }


async def _read_uploaded_pdf_bytes(file: UploadFile) -> bytes:
    if not file.filename or not file.filename.lower().endswith(".pdf"):
        raise HTTPException(
            status_code=400,
            detail="Please upload a valid PDF file."
        )

    chunks: list[bytes] = []
    total_bytes = 0
    while True:
        chunk = await file.read(_UPLOAD_CHUNK_BYTES)
        if not chunk:
            break
        total_bytes += len(chunk)
        if total_bytes > MAX_UPLOAD_SIZE_BYTES:
            max_mb = max(1, MAX_UPLOAD_SIZE_BYTES // (1024 * 1024))
            raise HTTPException(
                status_code=413,
                detail=f"Uploaded PDF exceeds the {max_mb} MB limit."
            )
        chunks.append(chunk)

    pdf_bytes = b"".join(chunks)

    if not pdf_bytes:
        raise HTTPException(
            status_code=400,
            detail="The uploaded PDF is empty."
        )

    return pdf_bytes


async def _read_uploaded_pdf_text(file: UploadFile) -> str:
    pdf_bytes = await _read_uploaded_pdf_bytes(file)
    return await asyncio.to_thread(extract_pdf_text, pdf_bytes)


def _optional_clean_doc_id(document_id: str | None) -> str | None:
    if document_id is None or not document_id.strip():
        return None
    return _validate_identifier(document_id, "document_id")


async def _prepare_generation_context(
    file: UploadFile,
    document_id: str | None,
    user_id: str,
) -> tuple[str, str]:
    pdf_bytes = await _read_uploaded_pdf_bytes(file)
    extracted_text = await asyncio.to_thread(extract_pdf_text, pdf_bytes)
    if len(extracted_text) <= MAX_PDF_CONTEXT_CHARS:
        return extracted_text, "full"

    safe_filename = os.path.basename(file.filename or "Document.pdf") or "Document.pdf"
    return await asyncio.to_thread(
        rag_service.build_stratified_context,
        pdf_text=extracted_text,
        pdf_bytes=pdf_bytes,
        filename=safe_filename,
        document_id=document_id,
        user_id=user_id,
        max_chars=MAX_PDF_CONTEXT_CHARS,
    )


def _validate_identifier(value: str, field_name: str) -> str:
    cleaned = value.strip()
    if not _SAFE_ID_PATTERN.match(cleaned):
        raise HTTPException(
            status_code=400,
            detail=(
                f"{field_name} must be 1-128 characters using letters, numbers, "
                "underscores, or hyphens."
            ),
        )
    return cleaned


def _resolve_user_id(x_user_id: str | None) -> str:
    """
    Resolve caller identity for vector isolation.
    NOTE: Client-supplied X-User-Id is strictly restricted to development/test modes;
    production deployments MUST replace this with verified JWT / Firebase Auth claims.
    """
    if not x_user_id or not x_user_id.strip():
        return "local_default"

    app_env = os.getenv("APP_ENV", "development").strip().lower()
    if app_env not in _DEV_APP_ENVS:
        raise HTTPException(
            status_code=403,
            detail=(
                "Client-supplied X-User-Id header is disabled outside development mode. "
                "Production deployments must verify user identity via Firebase Auth or JWT."
            ),
        )
    return _validate_identifier(x_user_id, "X-User-Id")


@app.post("/summarize-pdf")
async def summarize_pdf(file: UploadFile = File(...)):

    try:
        extracted_text = await _read_uploaded_pdf_text(file)

        summary = await asyncio.to_thread(generate_pdf_summary, extracted_text)

        return {
            "filename": file.filename,
            "summary": summary
        }

    except HTTPException:
        raise

    except ValueError as error:
        raise HTTPException(
            status_code=422,
            detail=str(error)
        )

    except GeminiRateLimitError as error:
        raise HTTPException(
            status_code=429,
            detail=str(error)
        )

    except RuntimeError as error:
        raise HTTPException(
            status_code=502,
            detail=str(error)
        )

    except Exception as error:
        raise HTTPException(
            status_code=500,
            detail=f"An unexpected error occurred: {error}"
        )

    finally:
        await file.close()


class DocumentMeta(BaseModel):
    name: str


class CompanionMetadata(BaseModel):
    model: str
    chunks_processed: int
    total_chunks: int


class StudyCompanionResponse(BaseModel):
    success: bool = True
    document: DocumentMeta
    summary: StudyCompanionSummary
    topics: list[LearningTopicItem] = Field(default_factory=list)
    metadata: CompanionMetadata


@app.post("/study-companion", response_model=StudyCompanionResponse)
async def study_companion(
    file: UploadFile = File(...),
    document_id: str | None = Form(default=None),
    x_user_id: str | None = Header(default=None, alias="X-User-Id"),
):
    try:
        clean_doc_id = _optional_clean_doc_id(document_id)
        user_id = _resolve_user_id(x_user_id)
        pdf_bytes = await _read_uploaded_pdf_bytes(file)
        extracted_text = await asyncio.to_thread(extract_pdf_text, pdf_bytes)
        companion = await asyncio.to_thread(
            generate_study_companion,
            extracted_text,
            file.filename,
        )

        if clean_doc_id and companion.topics:
            safe_filename = (
                os.path.basename(file.filename or "Document.pdf") or "Document.pdf"
            )
            page_lists = await asyncio.to_thread(
                rag_service.resolve_topic_pages,
                topics=companion.topics,
                document_id=clean_doc_id,
                pdf_bytes=pdf_bytes,
                filename=safe_filename,
                user_id=user_id,
            )
            companion.topics = [
                topic.model_copy(update={"page_numbers": pages})
                for topic, pages in zip(companion.topics, page_lists)
            ]

        return StudyCompanionResponse(
            success=True,
            document=DocumentMeta(name=file.filename or "Document.pdf"),
            summary=companion.summary,
            topics=companion.topics,
            metadata=CompanionMetadata(
                model="gemini-3.1-flash-lite",
                chunks_processed=companion.chunks_processed,
                total_chunks=companion.total_chunks,
            ),
        )

    except HTTPException:
        raise

    except ValueError as error:
        raise HTTPException(
            status_code=422,
            detail=str(error)
        )

    except GeminiRateLimitError as error:
        raise HTTPException(
            status_code=429,
            detail=str(error)
        )

    except RuntimeError as error:
        raise HTTPException(
            status_code=502,
            detail=str(error)
        )

    except Exception as error:
        raise HTTPException(
            status_code=500,
            detail=f"An unexpected error occurred: {error}"
        )

    finally:
        await file.close()


@app.post("/chat-pdf")
async def chat_pdf(
    file: UploadFile = File(...),
    question: str = Form(...),
    history: str = Form("[]"),
):
    try:
        if not question.strip():
            raise HTTPException(
                status_code=400,
                detail="Please enter a question."
            )

        try:
            parsed_history = json.loads(history)
            if not isinstance(parsed_history, list):
                parsed_history = []
        except json.JSONDecodeError:
            parsed_history = []

        extracted_text = await _read_uploaded_pdf_text(file)
        answer = await asyncio.to_thread(
            answer_pdf_question,
            pdf_text=extracted_text,
            question=question,
            history=parsed_history,
        )

        return {
            "filename": file.filename,
            "answer": answer,
        }

    except HTTPException:
        raise

    except ValueError as error:
        raise HTTPException(
            status_code=422,
            detail=str(error)
        )

    except GeminiRateLimitError as error:
        raise HTTPException(
            status_code=429,
            detail=str(error)
        )

    except RuntimeError as error:
        raise HTTPException(
            status_code=502,
            detail=str(error)
        )

    except Exception as error:
        raise HTTPException(
            status_code=500,
            detail=f"An unexpected error occurred: {error}"
        )

    finally:
        await file.close()


def _parse_requested_count(
    raw_value: str | None,
    field_name: str,
    min_value: int = 1,
    max_value: int = 50,
) -> int:
    cleaned = (raw_value or "").strip()
    if not cleaned:
        raise HTTPException(
            status_code=400,
            detail=f"{field_name} is required and must be between {min_value} and {max_value}.",
        )
    try:
        parsed = int(cleaned)
    except ValueError:
        raise HTTPException(
            status_code=400,
            detail=f"{field_name} must be a whole number between {min_value} and {max_value}.",
        )
    if parsed < min_value or parsed > max_value:
        raise HTTPException(
            status_code=400,
            detail=f"{field_name} must be between {min_value} and {max_value}.",
        )
    return parsed


@app.post("/quiz-pdf")
async def quiz_pdf(
    file: UploadFile = File(...),
    num_questions: str | None = Form("5"),
    difficulty: str = Form("medium"),
    document_id: str | None = Form(default=None),
    x_user_id: str | None = Header(default=None, alias="X-User-Id"),
):
    try:
        parsed_count = _parse_requested_count(num_questions, "num_questions")
        clean_doc_id = _optional_clean_doc_id(document_id)
        user_id = _resolve_user_id(x_user_id)

        context_text, coverage_mode = await _prepare_generation_context(
            file,
            clean_doc_id,
            user_id,
        )
        questions = await asyncio.to_thread(
            generate_pdf_quiz,
            pdf_text=context_text,
            num_questions=parsed_count,
            difficulty=difficulty,
        )
        generated_count = len(questions)

        return {
            "filename": file.filename,
            "difficulty": difficulty.strip().lower() or "medium",
            "requested_count": parsed_count,
            "generated_count": generated_count,
            "complete": generated_count == parsed_count,
            "document_coverage": coverage_mode,
            "questions": questions,
        }

    except HTTPException:
        raise

    except ValueError as error:
        raise HTTPException(
            status_code=422,
            detail=str(error)
        )

    except GeminiRateLimitError as error:
        raise HTTPException(
            status_code=429,
            detail=str(error)
        )

    except RuntimeError as error:
        raise HTTPException(
            status_code=502,
            detail=str(error)
        )

    except Exception as error:
        raise HTTPException(
            status_code=500,
            detail=f"An unexpected error occurred: {error}"
        )

    finally:
        await file.close()


@app.post("/flashcards-pdf")
async def flashcards_pdf(
    file: UploadFile = File(...),
    count: str | None = Form("10"),
    document_id: str | None = Form(default=None),
    x_user_id: str | None = Header(default=None, alias="X-User-Id"),
):
    try:
        parsed_count = _parse_requested_count(count, "count")
        clean_doc_id = _optional_clean_doc_id(document_id)
        user_id = _resolve_user_id(x_user_id)

        context_text, coverage_mode = await _prepare_generation_context(
            file,
            clean_doc_id,
            user_id,
        )
        flashcards = await asyncio.to_thread(
            generate_pdf_flashcards,
            pdf_text=context_text,
            count=parsed_count,
        )
        generated_count = len(flashcards)

        return {
            "filename": file.filename,
            "requested_count": parsed_count,
            "generated_count": generated_count,
            "complete": generated_count == parsed_count,
            "document_coverage": coverage_mode,
            "flashcards": flashcards,
        }

    except HTTPException:
        raise

    except ValueError as error:
        raise HTTPException(
            status_code=422,
            detail=str(error)
        )

    except GeminiRateLimitError as error:
        raise HTTPException(
            status_code=429,
            detail=str(error)
        )

    except RuntimeError as error:
        raise HTTPException(
            status_code=502,
            detail=str(error)
        )

    except Exception as error:
        raise HTTPException(
            status_code=500,
            detail=f"An unexpected error occurred: {error}"
        )

    finally:
        await file.close()


@app.post("/rag/documents/index", response_model=RagIndexResponse)
async def rag_index_document(
    file: UploadFile = File(...),
    document_id: str = Form(...),
    force_reindex: bool = Form(False),
    x_user_id: str | None = Header(default=None, alias="X-User-Id"),
):
    try:
        clean_doc_id = _validate_identifier(document_id, "document_id")
        user_id = _resolve_user_id(x_user_id)
        pdf_bytes = await _read_uploaded_pdf_bytes(file)

        safe_filename = os.path.basename(file.filename or "Document.pdf") or "Document.pdf"

        return await asyncio.to_thread(
            rag_service.index_document,
            pdf_bytes=pdf_bytes,
            filename=safe_filename,
            document_id=clean_doc_id,
            user_id=user_id,
            force_reindex=force_reindex,
        )

    except HTTPException:
        raise

    except ValueError as error:
        raise HTTPException(status_code=422, detail=str(error))

    except GeminiRateLimitError as error:
        raise HTTPException(status_code=429, detail=str(error))

    except VectorStoreError as error:
        raise HTTPException(status_code=503, detail=str(error))

    except RuntimeError as error:
        raise HTTPException(status_code=502, detail=str(error))

    except Exception as error:
        raise HTTPException(
            status_code=500,
            detail=f"An unexpected error occurred: {error}",
        )

    finally:
        await file.close()


@app.get("/rag/documents/{document_id}/status", response_model=RagDocumentStatusResponse)
async def rag_document_status(
    document_id: str,
    x_user_id: str | None = Header(default=None, alias="X-User-Id"),
):
    try:
        clean_doc_id = _validate_identifier(document_id, "document_id")
        user_id = _resolve_user_id(x_user_id)
        return await asyncio.to_thread(rag_service.get_status, clean_doc_id, user_id)

    except HTTPException:
        raise

    except VectorStoreError as error:
        raise HTTPException(status_code=503, detail=str(error))

    except Exception as error:
        raise HTTPException(
            status_code=500,
            detail=f"An unexpected error occurred: {error}",
        )


@app.post("/rag/ask", response_model=RagAskResponse)
async def rag_ask_document(
    payload: RagAskRequest,
    x_user_id: str | None = Header(default=None, alias="X-User-Id"),
):
    try:
        clean_doc_id = _validate_identifier(payload.document_id, "document_id")
        user_id = _resolve_user_id(x_user_id)
        cleaned_question = payload.question.strip()
        if not cleaned_question:
            raise HTTPException(status_code=400, detail="Please enter a question.")

        history = [item.model_dump() for item in payload.history]
        return await asyncio.to_thread(
            rag_service.ask_document,
            document_id=clean_doc_id,
            question=cleaned_question,
            history=history,
            top_k=payload.top_k,
            user_id=user_id,
        )

    except HTTPException:
        raise

    except DocumentNotIndexedError as error:
        raise HTTPException(status_code=404, detail=str(error))

    except IndexCompatibilityError as error:
        raise HTTPException(status_code=422, detail=str(error))

    except ValueError as error:
        raise HTTPException(status_code=400, detail=str(error))

    except GeminiRateLimitError as error:
        raise HTTPException(status_code=429, detail=str(error))

    except VectorStoreError as error:
        raise HTTPException(status_code=503, detail=str(error))

    except RuntimeError as error:
        raise HTTPException(status_code=502, detail=str(error))

    except Exception as error:
        raise HTTPException(
            status_code=500,
            detail=f"An unexpected error occurred: {error}",
        )


@app.delete("/rag/documents/{document_id}", response_model=RagDeleteResponse)
async def rag_delete_document(
    document_id: str,
    x_user_id: str | None = Header(default=None, alias="X-User-Id"),
):
    try:
        clean_doc_id = _validate_identifier(document_id, "document_id")
        user_id = _resolve_user_id(x_user_id)
        return await asyncio.to_thread(
            rag_service.delete_document,
            clean_doc_id,
            user_id,
        )

    except HTTPException:
        raise

    except VectorStoreError as error:
        raise HTTPException(status_code=503, detail=str(error))

    except Exception as error:
        raise HTTPException(
            status_code=500,
            detail=f"An unexpected error occurred: {error}",
        )
