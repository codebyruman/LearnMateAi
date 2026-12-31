import logging

from google import genai
from google.genai import errors as genai_errors
from google.genai import types

from ai_service import client as default_genai_client
from ai_service import retry_gemini_call

EMBEDDING_MODEL_NAME = "gemini-embedding-001"
EMBEDDING_DIMENSIONS = 768
_EMBED_BATCH_SIZE = 20
_SAFE_TOKEN_RETRY_CHARS = 900
_logger = logging.getLogger(__name__)


class GeminiEmbeddingService:
    """Generate dense text embeddings using Google Gemini's gemini-embedding-001 model."""

    def __init__(
        self,
        genai_client: genai.Client | None = None,
        model_name: str = EMBEDDING_MODEL_NAME,
        dimensions: int = EMBEDDING_DIMENSIONS,
        batch_size: int = _EMBED_BATCH_SIZE,
    ) -> None:
        self.client = genai_client or default_genai_client
        self.model_name = model_name
        self.dimensions = dimensions
        self.batch_size = max(1, batch_size)

    @staticmethod
    def _is_token_limit_error(error: Exception) -> bool:
        if isinstance(error, genai_errors.APIError) and error.code == 400:
            msg = str(error).lower()
            return "token" in msg or "payload" in msg or "size" in msg or "length" in msg
        return False

    def _embed_batch(
        self,
        contents: list[str],
        task_type: str,
        title: str | None = None,
    ) -> list[list[float]]:
        config_kwargs: dict = {
            "task_type": task_type,
            "output_dimensionality": self.dimensions,
        }
        if title and task_type == "RETRIEVAL_DOCUMENT":
            config_kwargs["title"] = title[:120]

        def _call_with(items: list[str]) -> list[list[float]]:
            def _invoke() -> list[list[float]]:
                response = self.client.models.embed_content(
                    model=self.model_name,
                    contents=items,
                    config=types.EmbedContentConfig(**config_kwargs),
                )
                embeddings = getattr(response, "embeddings", None) or []
                vectors = [list(item.values) for item in embeddings if getattr(item, "values", None)]
                if len(vectors) != len(items):
                    raise RuntimeError(
                        f"Expected {len(items)} embeddings from {self.model_name}, got {len(vectors)}."
                    )
                for vec in vectors:
                    if len(vec) != self.dimensions:
                        raise RuntimeError(
                            f"Embedding dimension mismatch: expected {self.dimensions}, got {len(vec)}."
                        )
                return vectors

            return retry_gemini_call(_invoke, "Gemini embedding request failed")

        try:
            return _call_with(contents)
        except RuntimeError as error:
            cause = error.__cause__
            if cause is not None and self._is_token_limit_error(cause):
                _logger.warning(
                    "Embedding batch exceeded token limit (count=%d); retrying with bounded %d-char prefixes.",
                    len(contents),
                    _SAFE_TOKEN_RETRY_CHARS,
                )
                bounded = [
                    text[:_SAFE_TOKEN_RETRY_CHARS].strip() or text[:200]
                    for text in contents
                ]
                return _call_with(bounded)
            raise

    def embed_documents(
        self,
        texts: list[str],
        title: str | None = None,
    ) -> list[list[float]]:
        """Embed document chunks in bounded batches with RETRIEVAL_DOCUMENT task alignment."""
        if not texts:
            return []

        cleaned_texts = [t.strip() for t in texts]
        if any(not t for t in cleaned_texts):
            raise ValueError("Cannot embed empty chunk text.")

        all_vectors: list[list[float]] = []
        for start in range(0, len(cleaned_texts), self.batch_size):
            batch = cleaned_texts[start : start + self.batch_size]
            all_vectors.extend(
                self._embed_batch(batch, task_type="RETRIEVAL_DOCUMENT", title=title)
            )
        return all_vectors

    def embed_query(self, question: str) -> list[float]:
        """Embed a student question with RETRIEVAL_QUERY task alignment."""
        cleaned = question.strip()
        if not cleaned:
            raise ValueError("Question cannot be empty.")

        vectors = self._embed_batch([cleaned], task_type="RETRIEVAL_QUERY")
        return vectors[0]
