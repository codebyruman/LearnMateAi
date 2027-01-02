"""Supabase PostgreSQL + pgvector VectorStore adapter via authenticated PostgREST/RPC."""

import math
import os

import httpx

from auth import get_current_request_jwt, get_current_request_storage_path
from rag.embedding_service import EMBEDDING_DIMENSIONS, EMBEDDING_MODEL_NAME
from rag.ingestion_service import TextChunk
from rag.vector_store import VectorStore, VectorStoreError

_PGVECTOR_TIMEOUT = httpx.Timeout(connect=10.0, read=45.0, write=45.0, pool=10.0)
_DEFAULT_PAGE_SIZE = 1000
_MAX_PAGINATION_PAGES = 25


def _is_synthetic_filename(name: str | None, document_id: str) -> bool:
    cleaned = (name or "").strip()
    if not cleaned:
        return True
    lower = cleaned.lower()
    if lower in {"document.pdf", "untitled.pdf", "untitled pdf"}:
        return True
    clean_doc_id = (document_id or "").strip().lower()
    if clean_doc_id and lower in {clean_doc_id, f"{clean_doc_id}.pdf"}:
        return True
    return False


class PgVectorStore(VectorStore):
    """
    Production persistent VectorStore backed by Supabase PostgreSQL + pgvector.
    Uses caller Bearer JWT (`auth.uid()`) on every PostgREST/RPC call so Row Level
    Security isolates user documents and vectors without any service-role key.
    """

    def __init__(
        self,
        supabase_url: str | None = None,
        supabase_anon_key: str | None = None,
        embedding_model: str = EMBEDDING_MODEL_NAME,
        embedding_dimensions: int = EMBEDDING_DIMENSIONS,
        page_size: int = _DEFAULT_PAGE_SIZE,
    ) -> None:
        resolved_url = (
            supabase_url if supabase_url is not None else os.getenv("SUPABASE_URL", "")
        ).strip().rstrip("/")
        resolved_anon = (
            supabase_anon_key
            if supabase_anon_key is not None
            else os.getenv("SUPABASE_ANON_KEY", "")
        ).strip()

        if not resolved_url or not resolved_anon:
            raise VectorStoreError(
                "SUPABASE_URL and SUPABASE_ANON_KEY are required for PgVectorStore."
            )

        if page_size < 1 or page_size > 1000:
            raise ValueError("page_size must be between 1 and 1000.")

        self.supabase_url = resolved_url
        self.supabase_anon_key = resolved_anon
        self.embedding_model = embedding_model
        self.embedding_dimensions = embedding_dimensions
        self.page_size = page_size

    def _auth_headers(self, extra: dict[str, str] | None = None) -> dict[str, str]:
        user_jwt = get_current_request_jwt()
        if not user_jwt or not user_jwt.strip():
            raise VectorStoreError(
                "Authenticated Supabase Bearer JWT is required for vector database access."
            )
        headers = {
            "apikey": self.supabase_anon_key,
            "Authorization": f"Bearer {user_jwt.strip()}",
            "Content-Type": "application/json",
        }
        if extra:
            headers.update(extra)
        return headers

    def _format_vector(self, vector: list[float]) -> str:
        if len(vector) != self.embedding_dimensions:
            raise ValueError(
                f"Embedding dimension mismatch: expected {self.embedding_dimensions}, got {len(vector)}."
            )
        formatted_parts: list[str] = []
        for val in vector:
            num = float(val)
            if not math.isfinite(num):
                raise ValueError("Embedding vector contains non-finite value.")
            formatted_parts.append(f"{num:.7g}")
        return "[" + ",".join(formatted_parts) + "]"

    def _rest_url(self, relative_path: str) -> str:
        return f"{self.supabase_url}/rest/v1/{relative_path.lstrip('/')}"

    def _request(
        self,
        method: str,
        relative_path: str,
        *,
        params: dict[str, str] | None = None,
        json_body: object | None = None,
        extra_headers: dict[str, str] | None = None,
        allow_416: bool = False,
    ) -> httpx.Response:
        url = self._rest_url(relative_path)
        headers = self._auth_headers(extra_headers)
        try:
            with httpx.Client(
                timeout=_PGVECTOR_TIMEOUT,
                follow_redirects=False,
                limits=httpx.Limits(max_keepalive_connections=0),
            ) as client:
                response = client.request(
                    method,
                    url,
                    params=params,
                    json=json_body,
                    headers=headers,
                )
        except httpx.TimeoutException as error:
            raise VectorStoreError("Vector database request timed out.") from error
        except httpx.TransportError as error:
            raise VectorStoreError("Vector database connection failed.") from error

        if allow_416 and response.status_code == 416:
            return response
        if response.status_code in (401, 403):
            raise VectorStoreError(
                f"Vector database rejected caller credentials (HTTP {response.status_code})."
            )
        if response.status_code < 200 or response.status_code >= 300:
            raise VectorStoreError(
                f"Vector database operation failed (HTTP {response.status_code})."
            )
        return response

    @staticmethod
    def _parse_json(response: httpx.Response, context: str):
        try:
            return response.json()
        except ValueError as error:
            raise VectorStoreError(
                f"Vector database returned malformed JSON during {context}."
            ) from error

    def get_document_status(self, document_id: str, user_id: str) -> dict:
        response = self._request(
            "GET",
            "documents",
            params={
                "id": f"eq.{document_id}",
                "user_id": f"eq.{user_id}",
                "select": (
                    "id,title,content_hash,total_pages,chunk_count,"
                    "embedding_model,embedding_dimensions,indexed_at"
                ),
            },
        )
        rows = self._parse_json(response, "get_document_status")
        if not isinstance(rows, list):
            raise VectorStoreError("Malformed document status payload from vector database.")

        unindexed = {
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
        if not rows:
            return unindexed

        row = rows[0]
        if not isinstance(row, dict):
            raise VectorStoreError("Malformed document status row from vector database.")

        chunk_count = int(row.get("chunk_count") or 0)
        content_hash = row.get("content_hash")
        existing_title = row.get("title")
        if chunk_count <= 0 or not content_hash:
            unindexed["filename"] = existing_title
            return unindexed

        stored_model = row.get("embedding_model")
        stored_dim = row.get("embedding_dimensions")
        compatible = (
            stored_model == self.embedding_model
            and stored_dim == self.embedding_dimensions
        )

        return {
            "document_id": document_id,
            "indexed": True,
            "filename": existing_title,
            "content_hash": content_hash,
            "total_pages": int(row.get("total_pages") or 0),
            "chunk_count": chunk_count,
            "embedding_model": stored_model,
            "embedding_dimensions": int(stored_dim) if stored_dim is not None else None,
            "compatible": compatible,
            "indexed_at": row.get("indexed_at"),
        }

    def _lookup_existing_title(self, document_id: str, user_id: str) -> str | None:
        try:
            response = self._request(
                "GET",
                "documents",
                params={
                    "id": f"eq.{document_id}",
                    "user_id": f"eq.{user_id}",
                    "select": "title",
                },
            )
            rows = self._parse_json(response, "lookup_existing_title")
            if isinstance(rows, list) and rows and isinstance(rows[0], dict):
                title = (rows[0].get("title") or "").strip()
                if title and not _is_synthetic_filename(title, document_id):
                    return title
        except Exception:
            # Never fail vector writes if an optional title lookup cannot run.
            return None
        return None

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

        first = chunks[0]
        document_id = first.document_id
        user_id = first.user_id
        storage_path = get_current_request_storage_path() or f"{user_id}/{document_id}.pdf"
        resolved_filename = first.filename
        if _is_synthetic_filename(resolved_filename, document_id):
            existing_title = self._lookup_existing_title(document_id, user_id)
            if existing_title:
                resolved_filename = existing_title

        serialized_chunks = [
            {
                "chunk_uid": chunk.chunk_id,
                "page_number": int(chunk.page_number),
                "page_end": int(chunk.page_end),
                "chunk_index": int(chunk.chunk_index),
                "char_count": int(chunk.char_count),
                "content": chunk.text,
                "embedding": self._format_vector(vec),
            }
            for chunk, vec in zip(chunks, embeddings)
        ]

        payload = {
            "p_document_id": document_id,
            "p_filename": resolved_filename,
            "p_storage_path": storage_path,
            "p_content_hash": first.content_hash,
            "p_total_pages": int(total_pages),
            "p_embedding_model": self.embedding_model,
            "p_embedding_dimensions": int(self.embedding_dimensions),
            "p_chunks": serialized_chunks,
        }

        response = self._request("POST", "rpc/replace_document_chunks", json_body=payload)
        stored_count = self._parse_json(response, "replace_document_chunks")
        if not isinstance(stored_count, int) or isinstance(stored_count, bool) or stored_count < 0:
            raise VectorStoreError(
                "Vector database returned invalid chunk count from replace_document_chunks."
            )
        return stored_count

    def query_chunks(
        self,
        document_id: str,
        user_id: str,
        query_embedding: list[float],
        top_k: int = 5,
    ) -> list[dict]:
        bounded_top_k = min(20, max(1, int(top_k)))
        payload = {
            "p_document_id": document_id,
            "p_query_embedding": self._format_vector(query_embedding),
            "p_match_count": bounded_top_k,
        }
        response = self._request("POST", "rpc/match_document_chunks", json_body=payload)
        rows = self._parse_json(response, "match_document_chunks")
        if not isinstance(rows, list):
            raise VectorStoreError("Malformed search response from match_document_chunks.")

        matches: list[dict] = []
        for row in rows:
            if not isinstance(row, dict):
                raise VectorStoreError("Malformed search result row from match_document_chunks.")
            raw_similarity = float(row.get("similarity") or 0.0)
            similarity = max(0.0, min(1.0, raw_similarity))
            page_num = int(row.get("page_number") or 1)
            page_end = int(row.get("page_end") or page_num)
            matches.append(
                {
                    "document_id": str(row.get("document_id") or document_id),
                    "page_number": page_num,
                    "page_end": page_end,
                    "chunk_index": int(row.get("chunk_index") or 0),
                    "text": str(row.get("content") or ""),
                    "similarity": round(similarity, 4),
                }
            )
        return matches

    @staticmethod
    def _parse_content_range_total(header_value: str | None) -> int | None:
        if not header_value or "/" not in header_value:
            return None
        _, total_str = header_value.rsplit("/", 1)
        total_str = total_str.strip()
        if total_str == "*" or not total_str.isdigit():
            return None
        return int(total_str)

    def get_document_chunks(self, document_id: str, user_id: str) -> list[dict]:
        """Retrieve all chunks for a document across PostgREST Range pages in chunk_index order."""
        chunks: list[dict] = []
        seen_chunk_indices: set[int] = set()
        offset = 0
        expected_total: int | None = None

        for _ in range(_MAX_PAGINATION_PAGES):
            range_end = offset + self.page_size - 1
            response = self._request(
                "GET",
                "document_chunks",
                params={
                    "document_id": f"eq.{document_id}",
                    "user_id": f"eq.{user_id}",
                    "select": "document_id,page_number,page_end,chunk_index,content",
                    "order": "chunk_index.asc",
                },
                extra_headers={
                    "Range-Unit": "items",
                    "Range": f"{offset}-{range_end}",
                    "Prefer": "count=exact",
                },
                allow_416=offset > 0,
            )

            if response.status_code == 416:
                if expected_total is not None and offset < expected_total:
                    raise VectorStoreError(
                        "Unexpected HTTP 416 before reaching expected document chunk count."
                    )
                break

            total_expected = self._parse_content_range_total(
                response.headers.get("content-range")
            )
            if total_expected is not None:
                if expected_total is None:
                    expected_total = total_expected
                elif total_expected != expected_total:
                    raise VectorStoreError(
                        "Document chunk count changed during pagination; please retry."
                    )

            rows = self._parse_json(response, "get_document_chunks")
            if not isinstance(rows, list):
                raise VectorStoreError("Malformed chunk list payload from vector database.")

            if not rows:
                if expected_total is not None and offset < expected_total:
                    raise VectorStoreError(
                        "Document chunk pagination ended before reaching expected total."
                    )
                break

            added_in_page = 0
            for row in rows:
                if not isinstance(row, dict):
                    raise VectorStoreError("Malformed chunk row from vector database.")
                chunk_idx = int(row.get("chunk_index") or 0)
                if chunk_idx in seen_chunk_indices:
                    continue
                seen_chunk_indices.add(chunk_idx)
                page_num = int(row.get("page_number") or 1)
                page_end = int(row.get("page_end") or page_num)
                chunks.append(
                    {
                        "document_id": str(row.get("document_id") or document_id),
                        "page_number": page_num,
                        "page_end": page_end,
                        "chunk_index": chunk_idx,
                        "text": str(row.get("content") or ""),
                    }
                )
                added_in_page += 1

            next_offset = offset + len(rows)
            if expected_total is not None:
                if next_offset >= expected_total:
                    break
                if len(rows) < self.page_size or added_in_page == 0:
                    raise VectorStoreError(
                        "Incomplete or stalled chunk page returned during pagination."
                    )
            elif len(rows) < self.page_size or added_in_page == 0:
                break

            offset = next_offset
        else:
            raise VectorStoreError("Exceeded maximum chunk pagination pages.")

        chunks.sort(key=lambda item: (item["chunk_index"], item["page_number"]))
        return chunks

    def delete_document(self, document_id: str, user_id: str) -> int:
        response = self._request(
            "POST",
            "rpc/delete_document_chunks",
            json_body={"p_document_id": document_id},
        )
        deleted_count = self._parse_json(response, "delete_document_chunks")
        if (
            not isinstance(deleted_count, int)
            or isinstance(deleted_count, bool)
            or deleted_count < 0
        ):
            raise VectorStoreError(
                "Vector database returned invalid deleted count from delete_document_chunks."
            )
        return deleted_count
