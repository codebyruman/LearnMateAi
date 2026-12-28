
import asyncio
import json

from fastapi import FastAPI, UploadFile, File, Form, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

from pdf_service import extract_pdf_text
from ai_service import (
    LearningTopicItem,
    StudyCompanionSummary,
    answer_pdf_question,
    generate_pdf_flashcards,
    generate_pdf_quiz,
    generate_pdf_summary,
    generate_study_companion,
)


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


async def _read_uploaded_pdf_text(file: UploadFile) -> str:
    if not file.filename or not file.filename.lower().endswith(".pdf"):
        raise HTTPException(
            status_code=400,
            detail="Please upload a valid PDF file."
        )

    pdf_bytes = await file.read()

    if not pdf_bytes:
        raise HTTPException(
            status_code=400,
            detail="The uploaded PDF is empty."
        )

    return extract_pdf_text(pdf_bytes)


@app.post("/summarize-pdf")
async def summarize_pdf(file: UploadFile = File(...)):

    try:
        extracted_text = await _read_uploaded_pdf_text(file)

        summary = generate_pdf_summary(extracted_text)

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
async def study_companion(file: UploadFile = File(...)):
    try:
        extracted_text = await _read_uploaded_pdf_text(file)
        companion = await asyncio.to_thread(
            generate_study_companion,
            extracted_text,
            file.filename,
        )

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
        answer = answer_pdf_question(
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


@app.post("/quiz-pdf")
async def quiz_pdf(
    file: UploadFile = File(...),
    num_questions: int = Form(5),
    difficulty: str = Form("medium"),
):
    try:
        if num_questions < 1 or num_questions > 20:
            raise HTTPException(
                status_code=400,
                detail="num_questions must be between 1 and 20."
            )

        extracted_text = await _read_uploaded_pdf_text(file)
        questions = generate_pdf_quiz(
            pdf_text=extracted_text,
            num_questions=num_questions,
            difficulty=difficulty,
        )

        return {
            "filename": file.filename,
            "difficulty": difficulty.strip().lower() or "medium",
            "questions": questions,
        }

    except HTTPException:
        raise

    except ValueError as error:
        raise HTTPException(
            status_code=422,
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
    count: int = Form(10),
):
    try:
        if count < 1 or count > 25:
            raise HTTPException(
                status_code=400,
                detail="count must be between 1 and 25."
            )

        extracted_text = await _read_uploaded_pdf_text(file)
        flashcards = generate_pdf_flashcards(
            pdf_text=extracted_text,
            count=count,
        )

        return {
            "filename": file.filename,
            "flashcards": flashcards,
        }

    except HTTPException:
        raise

    except ValueError as error:
        raise HTTPException(
            status_code=422,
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
