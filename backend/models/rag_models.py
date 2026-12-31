from typing import Literal

from pydantic import BaseModel, Field


class RagSourceReference(BaseModel):
    document_id: str
    page_number: int = Field(ge=1)
    page_end: int | None = Field(default=None, ge=1)
    chunk_index: int = Field(ge=0)
    excerpt: str
    similarity: float = Field(ge=0.0, le=1.0)


class RagIndexResponse(BaseModel):
    success: bool = True
    document_id: str
    filename: str
    status: Literal["indexed", "cached"]
    already_indexed: bool
    content_hash: str
    total_pages: int = Field(ge=1)
    chunk_count: int = Field(ge=1)
    embedding_model: str
    embedding_dimensions: int = Field(ge=1)


class RagDocumentStatusResponse(BaseModel):
    document_id: str
    indexed: bool
    filename: str | None = None
    content_hash: str | None = None
    total_pages: int = Field(default=0, ge=0)
    chunk_count: int = Field(default=0, ge=0)
    embedding_model: str | None = None
    embedding_dimensions: int | None = None
    compatible: bool = False
    indexed_at: str | None = None


class ChatHistoryItem(BaseModel):
    role: Literal["user", "assistant"]
    text: str


class RagAskRequest(BaseModel):
    document_id: str = Field(min_length=1, max_length=128)
    question: str = Field(max_length=2000)
    history: list[ChatHistoryItem] = Field(default_factory=list, max_length=20)
    top_k: int = Field(default=5, ge=1, le=12)


class RagRetrievalStats(BaseModel):
    chunks_retrieved: int = Field(ge=0)
    top_k: int = Field(ge=1)
    model: str
    embedding_model: str


class RagAskResponse(BaseModel):
    success: bool = True
    document_id: str
    answer: str
    grounded: bool
    sources: list[RagSourceReference] = Field(default_factory=list)
    retrieval_stats: RagRetrievalStats


class RagDeleteResponse(BaseModel):
    success: bool = True
    document_id: str
    deleted_chunks: int = Field(ge=0)
