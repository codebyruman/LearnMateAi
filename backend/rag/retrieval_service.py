import logging
import os
import threading

from ai_service import (
    GEMINI_MODEL_NAME,
    MAX_PDF_CONTEXT_CHARS,
    generate_grounded_rag_answer,
    split_into_page_chunks,
)
from models.rag_models import (
    RagAskResponse,
    RagDeleteResponse,
    RagDocumentStatusResponse,
    RagIndexResponse,
    RagRetrievalStats,
    RagSourceReference,
)
from rag.embedding_service import GeminiEmbeddingService
from rag.ingestion_service import ingest_pdf_bytes
from rag.vector_store import VectorStore, create_vector_store, resolve_vector_backend

# Calibrated against live gemini-embedding-001 (768 dims):
# - Matched/paraphrased PDF answers scored 0.6140..0.7533
# - Off-topic / unrelated queries scored 0.4346..0.5336
# - Sibling off-topic pages scored >= 0.05..0.15 below true match top score
DEFAULT_MIN_SIMILARITY = 0.52
DEFAULT_MIN_TOP_SIMILARITY = 0.56
DEFAULT_SCORE_MARGIN = 0.07
MAX_CONTEXT_CHARS = 12000
EXCERPT_PREVIEW_CHARS = 240


class DocumentNotIndexedError(LookupError):
    """Raised when querying a document that has not yet been indexed."""


class IndexCompatibilityError(ValueError):
    """Raised when an existing document index uses an incompatible embedding model/dim."""


def _make_excerpt(text: str, max_chars: int = EXCERPT_PREVIEW_CHARS) -> str:
    compact = " ".join(text.split())
    if len(compact) <= max_chars:
        return compact
    return compact[: max_chars - 3].rstrip() + "..."


class RagService:
    """Reusable orchestrator for PDF indexing, semantic retrieval, and grounded answers."""

    def __init__(
        self,
        vector_store: VectorStore | None = None,
        embedding_service: GeminiEmbeddingService | None = None,
        answer_generator=generate_grounded_rag_answer,
        min_similarity: float = DEFAULT_MIN_SIMILARITY,
        min_top_similarity: float = DEFAULT_MIN_TOP_SIMILARITY,
        score_margin: float = DEFAULT_SCORE_MARGIN,
    ) -> None:
        self._init_lock = threading.RLock()
        self._injected_vector_store = vector_store is not None
        self._vector_store = vector_store
        self._resolved_backend: str | None = None
        self._embedding_service = embedding_service
        self._answer_generator = answer_generator
        self.min_similarity = min_similarity
        self.min_top_similarity = min_top_similarity
        self.score_margin = score_margin

    @property
    def embedding_service(self) -> GeminiEmbeddingService:
        if self._embedding_service is None:
            with self._init_lock:
                if self._embedding_service is None:
                    self._embedding_service = GeminiEmbeddingService()
        return self._embedding_service

    @property
    def vector_store(self) -> VectorStore:
        if self._injected_vector_store and self._vector_store is not None:
            return self._vector_store

        target_backend = resolve_vector_backend()
        if self._vector_store is not None and self._resolved_backend == target_backend:
            return self._vector_store

        embed_svc = self.embedding_service
        with self._init_lock:
            target_backend = resolve_vector_backend()
            if self._vector_store is None or self._resolved_backend != target_backend:
                old_store = self._vector_store
                persist_dir = os.getenv("CHROMA_PERSIST_DIR") or None
                new_store = create_vector_store(
                    vector_backend=target_backend,
                    persist_directory=persist_dir,
                    embedding_model=embed_svc.model_name,
                    embedding_dimensions=embed_svc.dimensions,
                )
                if old_store is not None and hasattr(old_store, "close"):
                    try:
                        old_store.close()
                    except Exception:
                        pass
                self._vector_store = new_store
                self._resolved_backend = target_backend
        return self._vector_store

    def index_document(
        self,
        pdf_bytes: bytes,
        filename: str,
        document_id: str,
        user_id: str = "local_default",
        force_reindex: bool = False,
    ) -> RagIndexResponse:
        existing = self.vector_store.get_document_status(document_id, user_id)
        existing_title = (existing.get("filename") or "").strip()
        clean_filename = (filename or "").strip()
        is_synthetic = clean_filename.lower() in {
            "",
            "document.pdf",
            document_id.lower(),
            f"{document_id.lower()}.pdf",
        }
        effective_filename = (
            existing_title
            if is_synthetic
            and existing_title
            and existing_title.lower()
            not in {"document.pdf", document_id.lower(), f"{document_id.lower()}.pdf"}
            else (clean_filename or "Document.pdf")
        )

        ingested = ingest_pdf_bytes(
            pdf_bytes=pdf_bytes,
            document_id=document_id,
            filename=effective_filename,
            user_id=user_id,
        )

        if (
            not force_reindex
            and existing["indexed"]
            and existing["compatible"]
            and existing["content_hash"] == ingested.content_hash
            and existing["chunk_count"] == len(ingested.chunks)
        ):
            return RagIndexResponse(
                success=True,
                document_id=document_id,
                filename=existing_title or effective_filename,
                status="cached",
                already_indexed=True,
                content_hash=ingested.content_hash,
                total_pages=existing["total_pages"] or ingested.total_pages,
                chunk_count=existing["chunk_count"],
                embedding_model=self.embedding_service.model_name,
                embedding_dimensions=self.embedding_service.dimensions,
            )

        chunk_texts = [chunk.text for chunk in ingested.chunks]
        embeddings = self.embedding_service.embed_documents(
            chunk_texts,
            title=effective_filename,
        )
        stored_count = self.vector_store.replace_document_chunks(
            chunks=ingested.chunks,
            embeddings=embeddings,
            total_pages=ingested.total_pages,
        )

        return RagIndexResponse(
            success=True,
            document_id=document_id,
            filename=effective_filename,
            status="indexed",
            already_indexed=False,
            content_hash=ingested.content_hash,
            total_pages=ingested.total_pages,
            chunk_count=stored_count,
            embedding_model=self.embedding_service.model_name,
            embedding_dimensions=self.embedding_service.dimensions,
        )

    def get_status(
        self,
        document_id: str,
        user_id: str = "local_default",
    ) -> RagDocumentStatusResponse:
        raw = self.vector_store.get_document_status(document_id, user_id)
        return RagDocumentStatusResponse(**raw)

    def ask_document(
        self,
        document_id: str,
        question: str,
        history: list[dict[str, str]] | None = None,
        top_k: int = 5,
        user_id: str = "local_default",
    ) -> RagAskResponse:
        cleaned_question = question.strip()
        if not cleaned_question:
            raise ValueError("Please enter a question.")

        status = self.vector_store.get_document_status(document_id, user_id)
        if not status["indexed"]:
            raise DocumentNotIndexedError(
                "Document has not been indexed yet. Please index the PDF first."
            )
        if not status["compatible"]:
            raise IndexCompatibilityError(
                "Document index uses an older embedding model or dimension. Please re-index the PDF."
            )

        query_vector = self.embedding_service.embed_query(cleaned_question)
        raw_matches = self.vector_store.query_chunks(
            document_id=document_id,
            user_id=user_id,
            query_embedding=query_vector,
            top_k=top_k,
        )

        top_score = max((item["similarity"] for item in raw_matches), default=0.0)
        if not raw_matches or top_score < self.min_top_similarity:
            relevant = []
        else:
            cutoff = max(self.min_similarity, top_score - self.score_margin)
            relevant = [item for item in raw_matches if item["similarity"] >= cutoff]

        if not relevant:
            return RagAskResponse(
                success=True,
                document_id=document_id,
                answer=(
                    "Your uploaded PDF does not appear to contain relevant information "
                    "to answer this question."
                ),
                grounded=False,
                sources=[],
                retrieval_stats=RagRetrievalStats(
                    chunks_retrieved=0,
                    top_k=top_k,
                    model=GEMINI_MODEL_NAME,
                    embedding_model=self.embedding_service.model_name,
                ),
            )

        # Sort selected context in reading order and enforce context budget.
        ordered = sorted(relevant, key=lambda c: (c["page_number"], c["chunk_index"]))
        selected: list[dict] = []
        used_chars = 0
        for item in ordered:
            item_len = len(item["text"])
            if selected and used_chars + item_len > MAX_CONTEXT_CHARS:
                continue
            selected.append(item)
            used_chars += item_len

        generated = self._answer_generator(
            question=cleaned_question,
            retrieved_chunks=selected,
            history=history,
        )

        is_grounded = bool(generated.get("grounded", True))
        answer_text = str(generated.get("answer", "")).strip()

        sources = (
            [
                RagSourceReference(
                    document_id=document_id,
                    page_number=item["page_number"],
                    page_end=item.get("page_end"),
                    chunk_index=item["chunk_index"],
                    excerpt=_make_excerpt(item["text"]),
                    similarity=item["similarity"],
                )
                for item in selected
            ]
            if is_grounded
            else []
        )

        return RagAskResponse(
            success=True,
            document_id=document_id,
            answer=answer_text,
            grounded=is_grounded,
            sources=sources,
            retrieval_stats=RagRetrievalStats(
                chunks_retrieved=len(selected),
                top_k=top_k,
                model=GEMINI_MODEL_NAME,
                embedding_model=self.embedding_service.model_name,
            ),
        )

    def delete_document(
        self,
        document_id: str,
        user_id: str = "local_default",
    ) -> RagDeleteResponse:
        deleted_count = self.vector_store.delete_document(document_id, user_id)
        return RagDeleteResponse(
            success=True,
            document_id=document_id,
            deleted_chunks=deleted_count,
        )

    @staticmethod
    def _sample_evenly_within_budget(
        items: list[dict],
        max_chars: int,
    ) -> str:
        """Select an evenly spread cross-document sample preserving reading order."""
        if not items:
            return ""

        total = len(items)
        blocks = [
            f"--- Page {item['page_number']} ---\n{item['text'].strip()}"
            for item in items
        ]
        avg_len = max(120, sum(len(b) for b in blocks) // total)
        target_slots = max(2, min(total, max_chars // avg_len))

        stride_indices: list[int] = []
        if target_slots >= total:
            stride_indices = list(range(total))
        else:
            step = (total - 1) / max(1, target_slots - 1)
            seen_idx: set[int] = set()
            for slot in range(target_slots):
                idx = min(total - 1, round(slot * step))
                if idx not in seen_idx:
                    seen_idx.add(idx)
                    stride_indices.append(idx)

        chosen: list[tuple[int, str]] = []
        used_chars = 0
        for idx in stride_indices:
            block = blocks[idx]
            sep = 2 if chosen else 0
            if used_chars + sep + len(block) > max_chars:
                continue
            chosen.append((idx, block))
            used_chars += sep + len(block)

        if not chosen:
            return blocks[0][:max_chars]

        chosen.sort(key=lambda pair: pair[0])
        return "\n\n".join(block for _, block in chosen)

    def build_stratified_context(
        self,
        *,
        pdf_text: str,
        pdf_bytes: bytes | None = None,
        filename: str | None = None,
        document_id: str | None = None,
        user_id: str = "local_default",
        max_chars: int = MAX_PDF_CONTEXT_CHARS,
    ) -> tuple[str, str]:
        """
        Return full text for short/medium PDFs, or an evenly distributed multi-chapter
        context sample backed by RAG chunks (when indexed/document_id available) or page chunks.
        Returns (context_text, coverage_mode).
        """
        cleaned = pdf_text.strip()
        if len(cleaned) <= max_chars:
            return cleaned, "full"

        if document_id:
            try:
                status = self.vector_store.get_document_status(document_id, user_id)
                if (not status["indexed"] or not status["compatible"]) and pdf_bytes:
                    self.index_document(
                        pdf_bytes=pdf_bytes,
                        filename=filename or "Document.pdf",
                        document_id=document_id,
                        user_id=user_id,
                        force_reindex=status["indexed"] and not status["compatible"],
                    )
                stored_chunks = self.vector_store.get_document_chunks(document_id, user_id)
                if stored_chunks:
                    sampled = self._sample_evenly_within_budget(stored_chunks, max_chars)
                    if sampled:
                        return sampled, "stratified_rag"
            except Exception as error:
                logging.getLogger(__name__).warning(
                    "Falling back to page-chunk stratification for document '%s': %s",
                    document_id,
                    type(error).__name__,
                )

        raw_chunks = split_into_page_chunks(cleaned, max_chars=2400)
        page_items = [
            {"page_number": idx + 1, "chunk_index": idx, "text": chunk}
            for idx, chunk in enumerate(raw_chunks)
        ]
        return self._sample_evenly_within_budget(page_items, max_chars), "stratified_pages"

    def resolve_topic_pages(
        self,
        *,
        topics: list,
        document_id: str,
        pdf_bytes: bytes | None = None,
        filename: str | None = None,
        user_id: str = "local_default",
        max_pages_per_topic: int = 3,
    ) -> list[list[int]]:
        """
        Attach verified PDF page numbers to Study Companion topics using the reusable RAG index.
        Never raises to callers: returns empty lists if indexing or embedding fails.
        """
        if not topics:
            return []

        try:
            status = self.vector_store.get_document_status(document_id, user_id)
            if (not status["indexed"] or not status["compatible"]) and pdf_bytes:
                self.index_document(
                    pdf_bytes=pdf_bytes,
                    filename=filename or "Document.pdf",
                    document_id=document_id,
                    user_id=user_id,
                    force_reindex=status["indexed"] and not status["compatible"],
                )
                status = self.vector_store.get_document_status(document_id, user_id)

            if not status["indexed"] or not status["compatible"]:
                return [[] for _ in topics]

            topic_queries = [
                f"{getattr(t, 'name', '')}. {getattr(t, 'description', '')}".strip(". ")
                for t in topics
            ]
            # Batch-embed all 3-5 topic queries using RETRIEVAL_QUERY-compatible vectors or single batch.
            query_vectors = [self.embedding_service.embed_query(q) for q in topic_queries]

            results: list[list[int]] = []
            for q_vec in query_vectors:
                hits = self.vector_store.query_chunks(
                    document_id=document_id,
                    user_id=user_id,
                    query_embedding=q_vec,
                    top_k=4,
                )
                top_score = max((h["similarity"] for h in hits), default=0.0)
                if not hits or top_score < self.min_similarity:
                    results.append([])
                    continue
                cutoff = max(self.min_similarity, top_score - 0.10)
                pages = sorted(
                    {
                        int(h["page_number"])
                        for h in hits
                        if h["similarity"] >= cutoff and int(h["page_number"]) >= 1
                    }
                )[:max_pages_per_topic]
                results.append(pages)
            return results
        except Exception as error:
            logging.getLogger(__name__).warning(
                "Topic-to-page lookup skipped for '%s': %s",
                document_id,
                type(error).__name__,
            )
            return [[] for _ in topics]
