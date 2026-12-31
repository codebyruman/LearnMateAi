from dataclasses import dataclass
import re

from pdf_service import extract_pdf_pages

DEFAULT_CHUNK_SIZE = 1800
DEFAULT_CHUNK_OVERLAP = 250
DEFAULT_MIN_CHUNK_CHARS = 20
MAX_INDEX_CHUNKS = 1500


@dataclass(frozen=True)
class TextChunk:
    chunk_id: str
    document_id: str
    user_id: str
    filename: str
    content_hash: str
    page_number: int
    page_end: int
    chunk_index: int
    text: str
    char_count: int


@dataclass(frozen=True)
class IngestedDocument:
    document_id: str
    user_id: str
    filename: str
    content_hash: str
    total_pages: int
    chunks: list[TextChunk]


def _find_split_point(text: str, start: int, max_end: int) -> int:
    """Prefer paragraph, newline, sentence, or whitespace boundaries inside the window."""
    if max_end >= len(text):
        return len(text)

    min_split = start + max(1, (max_end - start) // 2)

    for sep in ("\n\n", "\n", ". ", "? ", "! ", " "):
        pos = text.rfind(sep, min_split, max_end)
        if pos != -1:
            return pos + (len(sep) if sep != " " else 0)

    return max_end


def _split_page_text(
    page_text: str,
    chunk_size: int,
    chunk_overlap: int,
    min_chunk_chars: int,
) -> list[str]:
    """Split a single page's cleaned text into bounded overlapping segments."""
    cleaned = page_text.strip()
    if not cleaned:
        return []

    if len(cleaned) <= chunk_size:
        return [cleaned]

    segments: list[str] = []
    start = 0
    text_len = len(cleaned)

    while start < text_len:
        max_end = min(start + chunk_size, text_len)
        end = _find_split_point(cleaned, start, max_end)
        if end <= start:
            end = max_end

        segment = cleaned[start:end].strip()
        if segment:
            segments.append(segment)

        if end >= text_len:
            break

        next_start = max(start + 1, end - chunk_overlap)
        # Align overlap forward to word start to avoid mid-word slicing when convenient.
        if next_start > start and next_start < text_len and not cleaned[next_start - 1].isspace():
            space_after = cleaned.find(" ", next_start, end)
            if space_after != -1 and (end - space_after) >= max(40, chunk_overlap // 2):
                next_start = space_after + 1
        start = next_start

    return segments


def chunk_pdf_pages(
    pages: list[dict],
    document_id: str,
    filename: str,
    content_hash: str,
    user_id: str = "local_default",
    chunk_size: int = DEFAULT_CHUNK_SIZE,
    chunk_overlap: int = DEFAULT_CHUNK_OVERLAP,
    min_chunk_chars: int = DEFAULT_MIN_CHUNK_CHARS,
    max_chunks: int = MAX_INDEX_CHUNKS,
) -> list[TextChunk]:
    """
    Convert extracted page dictionaries into page-attributed overlapping TextChunks.
    Every chunk preserves exact 1-indexed page attribution and skips blank segments.
    """
    if chunk_size < 200:
        raise ValueError("chunk_size must be at least 200 characters.")
    if chunk_overlap < 0 or chunk_overlap >= chunk_size:
        raise ValueError("chunk_overlap must be >= 0 and < chunk_size.")

    raw_pieces: list[tuple[int, int, str]] = []
    pending_tiny: tuple[int, str] | None = None

    for page in pages:
        page_num = int(page["page_number"])
        page_text = re.sub(r"\s+\n", "\n", str(page.get("text", "")).strip())
        if not page_text:
            continue

        if len(page_text) < min_chunk_chars:
            if pending_tiny is None:
                pending_tiny = (page_num, page_text)
            else:
                merged_text = f"{pending_tiny[1]}\n\n{page_text}".strip()
                pending_tiny = (pending_tiny[0], merged_text)
            continue

        if pending_tiny is not None:
            start_page, tiny_text = pending_tiny
            page_text = f"{tiny_text}\n\n{page_text}".strip()
            page_segments = _split_page_text(
                page_text, chunk_size, chunk_overlap, min_chunk_chars
            )
            for idx, seg in enumerate(page_segments):
                raw_pieces.append((start_page if idx == 0 else page_num, page_num, seg))
            pending_tiny = None
        else:
            for seg in _split_page_text(
                page_text, chunk_size, chunk_overlap, min_chunk_chars
            ):
                raw_pieces.append((page_num, page_num, seg))

    if pending_tiny is not None and pending_tiny[1].strip():
        raw_pieces.append((pending_tiny[0], pending_tiny[0], pending_tiny[1].strip()))

    if not raw_pieces:
        raise ValueError("No meaningful text chunks could be created from this PDF.")

    if len(raw_pieces) > max_chunks:
        raise ValueError(
            f"PDF exceeds maximum supported chunk limit ({len(raw_pieces)} > {max_chunks})."
        )

    chunks: list[TextChunk] = []
    for idx, (page_start, page_end, seg) in enumerate(raw_pieces):
        cleaned_seg = seg.strip()
        if not cleaned_seg:
            continue
        chunk_id = f"{user_id}:{document_id}:{content_hash[:12]}:{idx:05d}"
        chunks.append(
            TextChunk(
                chunk_id=chunk_id,
                document_id=document_id,
                user_id=user_id,
                filename=filename,
                content_hash=content_hash,
                page_number=page_start,
                page_end=page_end,
                chunk_index=idx,
                text=cleaned_seg,
                char_count=len(cleaned_seg),
            )
        )

    if not chunks:
        raise ValueError("No non-empty chunks produced from this PDF.")

    return chunks


def ingest_pdf_bytes(
    pdf_bytes: bytes,
    document_id: str,
    filename: str,
    user_id: str = "local_default",
    chunk_size: int = DEFAULT_CHUNK_SIZE,
    chunk_overlap: int = DEFAULT_CHUNK_OVERLAP,
) -> IngestedDocument:
    """Extract PDF pages with PyMuPDF and chunk them with page provenance."""
    extracted = extract_pdf_pages(pdf_bytes)
    chunks = chunk_pdf_pages(
        pages=extracted["pages"],
        document_id=document_id,
        filename=filename,
        content_hash=extracted["content_hash"],
        user_id=user_id,
        chunk_size=chunk_size,
        chunk_overlap=chunk_overlap,
    )
    return IngestedDocument(
        document_id=document_id,
        user_id=user_id,
        filename=filename,
        content_hash=extracted["content_hash"],
        total_pages=extracted["total_pages"],
        chunks=chunks,
    )
