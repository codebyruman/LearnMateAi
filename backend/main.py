
import asyncio
import json
import logging
import os

from fastapi import Depends, FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

from auth import (
    AuthenticatedUser,
    build_cors_kwargs,
    get_current_user,
    is_development_mode,
    set_current_request_storage_path,
    validate_identifier,
)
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
from rate_limit import require_rate_limit
from storage_service import download_user_pdf

_UPLOAD_CHUNK_BYTES = 1024 * 1024
MAX_UPLOAD_SIZE_BYTES = int(os.getenv("MAX_UPLOAD_SIZE_MB", "20")) * 1024 * 1024
_logger = logging.getLogger(__name__)


def _unexpected_server_error(error: Exception, context: str) -> HTTPException:
    """
    Preserve detailed exception messages only in local development mode.
    In Preview/Production, mask internal exception details cleanly.
    """
    if is_development_mode():
        return HTTPException(
            status_code=500,
            detail=f"An unexpected error occurred: {error}",
        )
    _logger.error("Unhandled internal error in %s (%s)", context, type(error).__name__)
    return HTTPException(
        status_code=500,
        detail="An unexpected server error occurred. Please retry shortly.",
    )

rag_service = RagService()


app = FastAPI(
    title="LearnMate AI",
    description="AI-powered learning assistant",
    version="1.0.0"
)


app.add_middleware(
    CORSMiddleware,
    **build_cors_kwargs(),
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


async def _resolve_pdf_input(
    *,
    file: UploadFile | None,
    storage_path: str | None,
    user_id: str,
    expected_document_id: str | None = None,
) -> tuple[bytes, str]:
    """
    Resolve PDF bytes and filename from EITHER a local multipart `UploadFile`
    OR an authenticated private Supabase Storage `storage_path`.
    """
    has_file = file is not None
    has_storage_field = storage_path is not None

    if has_file and has_storage_field:
        raise HTTPException(
            status_code=400,
            detail="Provide either a PDF file upload or a storage_path, not both.",
        )

    if has_storage_field:
        downloaded = await download_user_pdf(
            storage_path or "",
            authenticated_user_id=user_id,
            expected_document_id=expected_document_id,
        )
        set_current_request_storage_path(downloaded.storage_path)
        return downloaded.pdf_bytes, downloaded.filename

    if not has_file:
        raise HTTPException(
            status_code=400,
            detail="Please provide either a PDF file upload or a storage_path.",
        )

    assert file is not None
    set_current_request_storage_path(None)
    pdf_bytes = await _read_uploaded_pdf_bytes(file)
    return pdf_bytes, file.filename or "Document.pdf"


def _optional_clean_doc_id(document_id: str | None) -> str | None:
    if document_id is None or not document_id.strip():
        return None
    return validate_identifier(document_id, "document_id")


async def _prepare_generation_context(
    pdf_bytes: bytes,
    source_filename: str,
    document_id: str | None,
    user_id: str,
) -> tuple[str, str]:
    extracted_text = await asyncio.to_thread(extract_pdf_text, pdf_bytes)
    if len(extracted_text) <= MAX_PDF_CONTEXT_CHARS:
        return extracted_text, "full"

    safe_filename = os.path.basename(source_filename or "Document.pdf") or "Document.pdf"
    return await asyncio.to_thread(
        rag_service.build_stratified_context,
        pdf_text=extracted_text,
        pdf_bytes=pdf_bytes,
        filename=safe_filename,
        document_id=document_id,
        user_id=user_id,
        max_chars=MAX_PDF_CONTEXT_CHARS,
    )


@app.post("/summarize-pdf")
async def summarize_pdf(
    file: UploadFile | None = File(default=None),
    storage_path: str | None = Form(default=None),
    document_id: str | None = Form(default=None),
    current_user: AuthenticatedUser = Depends(require_rate_limit("ai_chat")),
):

    try:
        clean_doc_id = _optional_clean_doc_id(document_id)
        pdf_bytes, source_filename = await _resolve_pdf_input(
            file=file,
            storage_path=storage_path,
            user_id=current_user.user_id,
            expected_document_id=clean_doc_id,
        )
        extracted_text = await asyncio.to_thread(extract_pdf_text, pdf_bytes)

        summary = await asyncio.to_thread(generate_pdf_summary, extracted_text)

        return {
            "filename": source_filename,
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
        raise _unexpected_server_error(error, "summarize_pdf")

    finally:
        if file is not None:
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
    file: UploadFile | None = File(default=None),
    storage_path: str | None = Form(default=None),
    document_id: str | None = Form(default=None),
    current_user: AuthenticatedUser = Depends(require_rate_limit("ai_heavy")),
):
    try:
        clean_doc_id = _optional_clean_doc_id(document_id)
        user_id = current_user.user_id
        pdf_bytes, source_filename = await _resolve_pdf_input(
            file=file,
            storage_path=storage_path,
            user_id=user_id,
            expected_document_id=clean_doc_id,
        )
        extracted_text = await asyncio.to_thread(extract_pdf_text, pdf_bytes)
        companion = await asyncio.to_thread(
            generate_study_companion,
            extracted_text,
            source_filename,
        )

        if clean_doc_id and companion.topics:
            safe_filename = (
                os.path.basename(source_filename or "Document.pdf") or "Document.pdf"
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
            document=DocumentMeta(name=source_filename or "Document.pdf"),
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
        raise _unexpected_server_error(error, "study_companion")

    finally:
        if file is not None:
            await file.close()


@app.post("/chat-pdf")
async def chat_pdf(
    file: UploadFile | None = File(default=None),
    storage_path: str | None = Form(default=None),
    document_id: str | None = Form(default=None),
    question: str = Form(...),
    history: str = Form("[]"),
    current_user: AuthenticatedUser = Depends(require_rate_limit("ai_chat")),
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

        clean_doc_id = _optional_clean_doc_id(document_id)
        pdf_bytes, source_filename = await _resolve_pdf_input(
            file=file,
            storage_path=storage_path,
            user_id=current_user.user_id,
            expected_document_id=clean_doc_id,
        )
        extracted_text = await asyncio.to_thread(extract_pdf_text, pdf_bytes)
        answer = await asyncio.to_thread(
            answer_pdf_question,
            pdf_text=extracted_text,
            question=question,
            history=parsed_history,
        )

        return {
            "filename": source_filename,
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
        raise _unexpected_server_error(error, "chat_pdf")

    finally:
        if file is not None:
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
    file: UploadFile | None = File(default=None),
    storage_path: str | None = Form(default=None),
    num_questions: str | None = Form("5"),
    difficulty: str = Form("medium"),
    document_id: str | None = Form(default=None),
    current_user: AuthenticatedUser = Depends(require_rate_limit("ai_heavy")),
):
    try:
        parsed_count = _parse_requested_count(num_questions, "num_questions")
        clean_doc_id = _optional_clean_doc_id(document_id)
        user_id = current_user.user_id

        pdf_bytes, source_filename = await _resolve_pdf_input(
            file=file,
            storage_path=storage_path,
            user_id=user_id,
            expected_document_id=clean_doc_id,
        )
        context_text, coverage_mode = await _prepare_generation_context(
            pdf_bytes,
            source_filename,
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
            "filename": source_filename,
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
        raise _unexpected_server_error(error, "quiz_pdf")

    finally:
        if file is not None:
            await file.close()


@app.post("/flashcards-pdf")
async def flashcards_pdf(
    file: UploadFile | None = File(default=None),
    storage_path: str | None = Form(default=None),
    count: str | None = Form("10"),
    document_id: str | None = Form(default=None),
    current_user: AuthenticatedUser = Depends(require_rate_limit("ai_heavy")),
):
    try:
        parsed_count = _parse_requested_count(count, "count")
        clean_doc_id = _optional_clean_doc_id(document_id)
        user_id = current_user.user_id

        pdf_bytes, source_filename = await _resolve_pdf_input(
            file=file,
            storage_path=storage_path,
            user_id=user_id,
            expected_document_id=clean_doc_id,
        )
        context_text, coverage_mode = await _prepare_generation_context(
            pdf_bytes,
            source_filename,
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
            "filename": source_filename,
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
        raise _unexpected_server_error(error, "flashcards_pdf")

    finally:
        if file is not None:
            await file.close()


@app.post("/rag/documents/index", response_model=RagIndexResponse)
async def rag_index_document(
    file: UploadFile | None = File(default=None),
    storage_path: str | None = Form(default=None),
    document_id: str = Form(...),
    force_reindex: bool = Form(False),
    filename: str | None = Form(default=None),
    current_user: AuthenticatedUser = Depends(require_rate_limit("rag_index")),
):
    try:
        clean_doc_id = validate_identifier(document_id, "document_id")
        user_id = current_user.user_id
        pdf_bytes, source_filename = await _resolve_pdf_input(
            file=file,
            storage_path=storage_path,
            user_id=user_id,
            expected_document_id=clean_doc_id,
        )

        requested_name = (
            os.path.basename(filename.strip())
            if filename and filename.strip()
            else os.path.basename(source_filename or "Document.pdf")
        )
        safe_filename = requested_name or "Document.pdf"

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
        raise _unexpected_server_error(error, "rag_index_document")

    finally:
        if file is not None:
            await file.close()


@app.get("/rag/documents/{document_id}/status", response_model=RagDocumentStatusResponse)
async def rag_document_status(
    document_id: str,
    current_user: AuthenticatedUser = Depends(get_current_user),
):
    try:
        clean_doc_id = validate_identifier(document_id, "document_id")
        user_id = current_user.user_id
        return await asyncio.to_thread(rag_service.get_status, clean_doc_id, user_id)

    except HTTPException:
        raise

    except VectorStoreError as error:
        raise HTTPException(status_code=503, detail=str(error))

    except Exception as error:
        raise _unexpected_server_error(error, "rag_document_status")


@app.post("/rag/ask", response_model=RagAskResponse)
async def rag_ask_document(
    payload: RagAskRequest,
    current_user: AuthenticatedUser = Depends(require_rate_limit("ai_chat")),
):
    try:
        clean_doc_id = validate_identifier(payload.document_id, "document_id")
        user_id = current_user.user_id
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
        raise _unexpected_server_error(error, "rag_ask_document")


@app.delete("/rag/documents/{document_id}", response_model=RagDeleteResponse)
async def rag_delete_document(
    document_id: str,
    current_user: AuthenticatedUser = Depends(get_current_user),
):
    try:
        clean_doc_id = validate_identifier(document_id, "document_id")
        user_id = current_user.user_id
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
        raise _unexpected_server_error(error, "rag_delete_document")
