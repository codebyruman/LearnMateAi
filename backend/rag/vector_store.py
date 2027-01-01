from abc import ABC, abstractmethod
from datetime import datetime, timezone
import gc
import os
import re
import threading

try:
    import chromadb
except ImportError:  # pragma: no cover - optional when VECTOR_BACKEND=pgvector
    chromadb = None

from rag.embedding_service import EMBEDDING_DIMENSIONS, EMBEDDING_MODEL_NAME
from rag.ingestion_service import TextChunk

_DEV_APP_ENVS = frozenset({"development", "dev", "local", "test"})
_VALID_VECTOR_BACKENDS = frozenset({"chroma", "pgvector"})


def _default_chroma_dir() -> str:
    backend_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    return os.path.join(backend_root, "data", "chroma")


def _sanitize_collection_suffix(value: str) -> str:
    return re.sub(r"[^a-zA-Z0-9._-]", "_", value).strip("._-") or "default"


class VectorStoreError(RuntimeError):
    """Raised when the vector database fails to read, write, or delete records."""


class VectorStore(ABC):
    """Abstract persistent vector storage contract for future backend swaps (e.g. pgvector)."""

    @abstractmethod
    def get_document_status(self, document_id: str, user_id: str) -> dict:
        ...

    @abstractmethod
    def replace_document_chunks(
        self,
        chunks: list[TextChunk],
        embeddings: list[list[float]],
        total_pages: int,
    ) -> int:
        ...

    @abstractmethod
    def query_chunks(
        self,
        document_id: str,
        user_id: str,
        query_embedding: list[float],
        top_k: int = 5,
    ) -> list[dict]:
        ...

    @abstractmethod
    def get_document_chunks(self, document_id: str, user_id: str) -> list[dict]:
        ...

    @abstractmethod
    def delete_document(self, document_id: str, user_id: str) -> int:
        ...


class ChromaVectorStore(VectorStore):
    """Persistent local ChromaDB vector store with strict document/user metadata isolation."""

    def __init__(
        self,
        persist_directory: str | None = None,
        embedding_model: str = EMBEDDING_MODEL_NAME,
        embedding_dimensions: int = EMBEDDING_DIMENSIONS,
    ) -> None:
        self.persist_directory = persist_directory or _default_chroma_dir()
        self.embedding_model = embedding_model
        self.embedding_dimensions = embedding_dimensions
        self._registry_lock = threading.Lock()
        self._doc_locks: dict[tuple[str, str], threading.Lock] = {}

        model_slug = _sanitize_collection_suffix(embedding_model)
        self.collection_name = f"learnmate_chunks_{model_slug}_{embedding_dimensions}"

        try:
            if chromadb is None:
                raise VectorStoreError(
                    "chromadb is not installed. Install chromadb or set VECTOR_BACKEND=pgvector."
                )
            os.makedirs(self.persist_directory, exist_ok=True)
            self._client = chromadb.PersistentClient(path=self.persist_directory)
            self._collection = self._client.get_or_create_collection(
                name=self.collection_name,
                metadata={"hnsw:space": "cosine"},
            )
        except Exception as error:
            raise VectorStoreError(
                f"Failed to initialize ChromaDB at '{self.persist_directory}': {error}"
            ) from error

    @staticmethod
    def _doc_filter(document_id: str, user_id: str) -> dict:
        return {
            "$and": [
                {"user_id": user_id},
                {"document_id": document_id},
            ]
        }

    def _get_doc_lock(self, document_id: str, user_id: str) -> threading.Lock:
        """Return a per-(user_id, document_id) lock to serialize document writes safely."""
        key = (user_id, document_id)
        with self._registry_lock:
            lock = self._doc_locks.get(key)
            if lock is None:
                lock = threading.Lock()
                self._doc_locks[key] = lock
            return lock

    def _get_document_status_unlocked(self, document_id: str, user_id: str) -> dict:
        try:
            result = self._collection.get(
                where=self._doc_filter(document_id, user_id),
                include=["metadatas"],
            )
        except Exception as error:
            raise VectorStoreError(f"Unable to read document index status: {error}") from error

        ids = result.get("ids") or []
        metadatas = result.get("metadatas") or []
        if not ids or not metadatas:
            return {
                "document_id": document_id,
                "indexed": False,
                "filename": None,
                "content_hash": None,
                "total_pages": 0,
                "chunk_count": 0,
                "embedding_model": None,
                "embedding_dimensions": None,
                "compatible": False,
                "indexed_at": None,
            }

        first_meta = metadatas[0] or {}
        stored_model = first_meta.get("embedding_model")
        stored_dim = first_meta.get("embedding_dimensions")
        compatible = (
            stored_model == self.embedding_model
            and stored_dim == self.embedding_dimensions
        )

        return {
            "document_id": document_id,
            "indexed": True,
            "filename": first_meta.get("filename"),
            "content_hash": first_meta.get("content_hash"),
            "total_pages": int(first_meta.get("total_pages") or 0),
            "chunk_count": len(ids),
            "embedding_model": stored_model,
            "embedding_dimensions": int(stored_dim) if stored_dim is not None else None,
            "compatible": compatible,
            "indexed_at": first_meta.get("indexed_at"),
        }

    def get_document_status(self, document_id: str, user_id: str) -> dict:
        with self._get_doc_lock(document_id, user_id):
            return self._get_document_status_unlocked(document_id, user_id)

    def replace_document_chunks(
        self,
        chunks: list[TextChunk],
        embeddings: list[list[float]],
        total_pages: int,
    ) -> int:
        if not chunks:
            raise ValueError("Cannot store empty chunk list.")
        if len(chunks) != len(embeddings):
            raise ValueError("Chunks and embeddings length mismatch.")

        document_id = chunks[0].document_id
        user_id = chunks[0].user_id
        indexed_at = datetime.now(timezone.utc).isoformat()

        ids = [chunk.chunk_id for chunk in chunks]
        documents = [chunk.text for chunk in chunks]
        metadatas = [
            {
                "document_id": chunk.document_id,
                "user_id": chunk.user_id,
                "filename": chunk.filename,
                "content_hash": chunk.content_hash,
                "total_pages": int(total_pages),
                "page_number": int(chunk.page_number),
                "page_end": int(chunk.page_end),
                "chunk_index": int(chunk.chunk_index),
                "char_count": int(chunk.char_count),
                "embedding_model": self.embedding_model,
                "embedding_dimensions": int(self.embedding_dimensions),
                "indexed_at": indexed_at,
            }
            for chunk in chunks
        ]

        with self._get_doc_lock(document_id, user_id):
            try:
                existing = self._collection.get(
                    where=self._doc_filter(document_id, user_id),
                    include=[],
                )
                old_ids = set(existing.get("ids") or [])

                # Upsert new versioned chunks first so a write failure never wipes the prior index.
                self._collection.upsert(
                    ids=ids,
                    embeddings=embeddings,
                    documents=documents,
                    metadatas=metadatas,
                )

                stale_ids = list(old_ids - set(ids))
                if stale_ids:
                    self._collection.delete(ids=stale_ids)

                return len(chunks)
            except Exception as error:
                raise VectorStoreError(
                    f"Failed to persist chunks for document '{document_id}': {error}"
                ) from error

    def query_chunks(
        self,
        document_id: str,
        user_id: str,
        query_embedding: list[float],
        top_k: int = 5,
    ) -> list[dict]:
        with self._get_doc_lock(document_id, user_id):
            status = self._get_document_status_unlocked(document_id, user_id)
            if not status["indexed"]:
                return []

            n_results = min(max(1, top_k), int(status["chunk_count"]))
            try:
                result = self._collection.query(
                    query_embeddings=[query_embedding],
                    n_results=n_results,
                    where=self._doc_filter(document_id, user_id),
                    include=["documents", "metadatas", "distances"],
                )
            except Exception as error:
                raise VectorStoreError(f"Vector similarity search failed: {error}") from error

        docs = (result.get("documents") or [[]])[0]
        metas = (result.get("metadatas") or [[]])[0]
        distances = (result.get("distances") or [[]])[0]

        matches: list[dict] = []
        for text, meta, distance in zip(docs, metas, distances):
            meta = meta or {}
            # Cosine distance in Chroma ranges [0, 2]; similarity = max(0, 1 - distance).
            similarity = max(0.0, min(1.0, 1.0 - float(distance)))
            matches.append(
                {
                    "document_id": meta.get("document_id", document_id),
                    "page_number": int(meta.get("page_number", 1)),
                    "page_end": int(meta.get("page_end", meta.get("page_number", 1))),
                    "chunk_index": int(meta.get("chunk_index", 0)),
                    "text": text or "",
                    "similarity": round(similarity, 4),
                }
            )

        return matches

    def get_document_chunks(self, document_id: str, user_id: str) -> list[dict]:
        """Return all stored chunks for a document sorted by (page_number, chunk_index)."""
        with self._get_doc_lock(document_id, user_id):
            try:
                result = self._collection.get(
                    where=self._doc_filter(document_id, user_id),
                    include=["documents", "metadatas"],
                )
            except Exception as error:
                raise VectorStoreError(
                    f"Unable to read chunks for document '{document_id}': {error}"
                ) from error

            docs = result.get("documents") or []
            metas = result.get("metadatas") or []
            chunks = []
            for text, meta in zip(docs, metas):
                meta = meta or {}
                chunks.append(
                    {
                        "document_id": meta.get("document_id", document_id),
                        "page_number": int(meta.get("page_number", 1)),
                        "page_end": int(meta.get("page_end", meta.get("page_number", 1))),
                        "chunk_index": int(meta.get("chunk_index", 0)),
                        "text": text or "",
                    }
                )
            chunks.sort(key=lambda item: (item["page_number"], item["chunk_index"]))
            return chunks

    def delete_document(self, document_id: str, user_id: str) -> int:
        with self._get_doc_lock(document_id, user_id):
            try:
                existing = self._collection.get(
                    where=self._doc_filter(document_id, user_id),
                    include=[],
                )
                existing_ids = existing.get("ids") or []
                if not existing_ids:
                    return 0
                self._collection.delete(ids=existing_ids)
                return len(existing_ids)
            except Exception as error:
                raise VectorStoreError(
                    f"Failed to delete vectors for document '{document_id}': {error}"
                ) from error

    def close(self) -> None:
        """Release underlying SQLite handles (helpful on Windows during test cleanup)."""
        with self._registry_lock:
            self._collection = None
            self._client = None
            self._doc_locks.clear()
        gc.collect()
        if chromadb is not None:
            try:
                chromadb.api.shared_system_client.SharedSystemClient.clear_system_cache()
            except Exception:
                pass


def _is_production_runtime() -> bool:
    vercel_env = os.getenv("VERCEL_ENV", "").strip().lower()
    if vercel_env in {"production", "preview"}:
        return True
    if os.getenv("VERCEL", "").strip() and vercel_env != "development":
        return True
    app_env = os.getenv("APP_ENV", "development").strip().lower()
    return app_env not in _DEV_APP_ENVS


def resolve_vector_backend(explicit_backend: str | None = None) -> str:
    """
    Resolve active vector backend (`chroma` for local dev, `pgvector` for production).
    Prohibits ChromaDB in Vercel/production runtimes and rejects unknown backends.
    """
    raw = (
        explicit_backend
        if explicit_backend is not None
        else os.getenv("VECTOR_BACKEND", "")
    ).strip().lower()

    if raw and raw not in _VALID_VECTOR_BACKENDS:
        raise VectorStoreError(
            f"Unsupported VECTOR_BACKEND '{raw}'. Expected 'chroma' or 'pgvector'."
        )

    is_prod = _is_production_runtime()
    if is_prod:
        if raw == "chroma":
            raise VectorStoreError(
                "ChromaDB vector backend is disabled in production/Vercel runtimes. "
                "Use VECTOR_BACKEND=pgvector with Supabase configuration."
            )
        return "pgvector"

    return raw or "chroma"


def create_vector_store(
    *,
    vector_backend: str | None = None,
    persist_directory: str | None = None,
    embedding_model: str = EMBEDDING_MODEL_NAME,
    embedding_dimensions: int = EMBEDDING_DIMENSIONS,
) -> VectorStore:
    """Instantiate the configured persistent VectorStore implementation."""
    backend = resolve_vector_backend(vector_backend)
    if backend == "pgvector":
        from rag.pgvector_store import PgVectorStore

        return PgVectorStore(
            embedding_model=embedding_model,
            embedding_dimensions=embedding_dimensions,
        )

    return ChromaVectorStore(
        persist_directory=persist_directory,
        embedding_model=embedding_model,
        embedding_dimensions=embedding_dimensions,
    )
