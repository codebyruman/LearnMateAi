"""Authenticated PDF retrieval from Supabase private Storage (`user-pdfs`)."""

from dataclasses import dataclass
import os
import tempfile
from urllib.parse import quote, unquote
import uuid

from fastapi import HTTPException, status
import httpx

from auth import SAFE_IDENTIFIER_PATTERN, get_current_request_jwt

STORAGE_BUCKET_NAME = "user-pdfs"
MAX_PDF_DOWNLOAD_BYTES = int(os.getenv("MAX_UPLOAD_SIZE_MB", "20")) * 1024 * 1024
_STREAM_CHUNK_BYTES = 256 * 1024
_SPOOL_MEMORY_LIMIT_BYTES = 2 * 1024 * 1024
_PDF_MAGIC_SIGNATURE = b"%PDF-"
_STORAGE_TIMEOUT_SECONDS = httpx.Timeout(connect=10.0, read=60.0, write=10.0, pool=10.0)


@dataclass(frozen=True)
class DownloadedStoragePdf:
    """Validated PDF payload retrieved from a caller's private Storage folder."""

    pdf_bytes: bytes
    filename: str
    storage_path: str


def _max_upload_bytes() -> int:
    raw_mb = os.getenv("MAX_UPLOAD_SIZE_MB", "20").strip()
    try:
        mb = max(1, int(raw_mb))
    except ValueError:
        mb = 20
    return mb * 1024 * 1024


def validate_storage_path(
    storage_path: str,
    authenticated_user_id: str,
    expected_document_id: str | None = None,
) -> tuple[str, str]:
    """
    Validate and normalize a Storage object path (`{user_id}/{document_id}.pdf`).
    Returns `(normalized_object_path, safe_filename)` or raises HTTPException.
    """
    if not storage_path or not storage_path.strip():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="storage_path cannot be empty.",
        )

    raw = storage_path.strip()

    # Reject raw traversal, percent-encoding, backslashes, control chars, or query fragments
    if (
        raw.startswith(("/", "\\"))
        or "\\" in raw
        or "%" in raw
        or unquote(raw) != raw
        or ".." in raw
        or "?" in raw
        or "#" in raw
        or any(ord(ch) < 32 for ch in raw)
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid storage_path format or disallowed characters.",
        )

    segments = raw.split("/")
    if len(segments) != 2 or not segments[0] or not segments[1]:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="storage_path must follow '{user_id}/{document_id}.pdf'.",
        )

    folder_user_id, filename = segments

    if folder_user_id != authenticated_user_id:
        # Distinguish cross-user UUID access (403) vs malformed non-UUID folder (400)
        try:
            uuid.UUID(folder_user_id)
        except ValueError as error:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="storage_path folder must be a valid user UUID.",
            ) from error
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Access denied: storage_path does not belong to the authenticated user.",
        )

    if not filename.lower().endswith(".pdf"):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="storage_path must reference a .pdf file.",
        )

    doc_stem = filename[:-4]
    if not SAFE_IDENTIFIER_PATTERN.match(doc_stem):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                "storage_path filename stem must be 1-128 characters using letters, "
                "numbers, underscores, or hyphens."
            ),
        )

    if expected_document_id is not None and doc_stem != expected_document_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="storage_path filename does not match document_id.",
        )

    return f"{folder_user_id}/{filename}", filename


def _build_storage_download_url(supabase_url: str, object_path: str) -> str:
    folder_user_id, filename = object_path.split("/", 1)
    encoded_path = f"{quote(folder_user_id, safe='')}/{quote(filename, safe='')}"
    return (
        f"{supabase_url.rstrip('/')}/storage/v1/object/authenticated/"
        f"{STORAGE_BUCKET_NAME}/{encoded_path}"
    )


def _is_not_found_error(status_code: int, body_text: str) -> bool:
    if status_code == 404:
        return True
    if status_code == 400:
        lower = body_text.lower()
        return "not_found" in lower or "not found" in lower
    return False


async def download_user_pdf(
    storage_path: str,
    authenticated_user_id: str,
    expected_document_id: str | None = None,
    *,
    client: httpx.AsyncClient | None = None,
) -> DownloadedStoragePdf:
    """
    Download and validate a caller's PDF from private Supabase Storage bucket `user-pdfs`
    using the caller's verified Bearer JWT (`get_current_request_jwt()`).
    Never uses a service-role key and enforces size + `%PDF-` magic-byte bounds.
    """
    normalized_path, filename = validate_storage_path(
        storage_path,
        authenticated_user_id,
        expected_document_id=expected_document_id,
    )

    user_jwt = get_current_request_jwt()
    if not user_jwt:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Supabase Bearer JWT is required to retrieve PDFs from cloud storage.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    supabase_url = os.getenv("SUPABASE_URL", "").strip().rstrip("/")
    supabase_anon_key = os.getenv("SUPABASE_ANON_KEY", "").strip()
    if not supabase_url or not supabase_anon_key:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Supabase Storage is not configured on the server.",
        )

    max_bytes = _max_upload_bytes()
    max_mb = max(1, max_bytes // (1024 * 1024))
    download_url = _build_storage_download_url(supabase_url, normalized_path)
    headers = {
        "apikey": supabase_anon_key,
        "Authorization": f"Bearer {user_jwt}",
    }

    owned_client = client is None
    active_client = client or httpx.AsyncClient(
        timeout=_STORAGE_TIMEOUT_SECONDS,
        follow_redirects=False,
    )
    spool = tempfile.SpooledTemporaryFile(
        max_size=_SPOOL_MEMORY_LIMIT_BYTES,
        mode="w+b",
        prefix="learnmate_pdf_",
        suffix=".pdf",
    )

    try:
        async with active_client.stream("GET", download_url, headers=headers) as response:
            if response.status_code != 200:
                raw_err = await response.aread()
                err_text = raw_err[:512].decode("utf-8", errors="ignore")
                if _is_not_found_error(response.status_code, err_text):
                    raise HTTPException(
                        status_code=status.HTTP_404_NOT_FOUND,
                        detail="PDF file was not found in cloud storage.",
                    )
                if response.status_code == 401:
                    raise HTTPException(
                        status_code=status.HTTP_401_UNAUTHORIZED,
                        detail="Cloud storage authentication failed or token expired.",
                        headers={"WWW-Authenticate": "Bearer"},
                    )
                if response.status_code == 403:
                    raise HTTPException(
                        status_code=status.HTTP_403_FORBIDDEN,
                        detail="Access denied for the requested cloud PDF.",
                    )
                raise HTTPException(
                    status_code=status.HTTP_502_BAD_GATEWAY,
                    detail=f"Cloud storage returned unexpected status ({response.status_code}).",
                )

            raw_content_length = response.headers.get("content-length")
            if raw_content_length:
                try:
                    if int(raw_content_length) > max_bytes:
                        raise HTTPException(
                            status_code=status.HTTP_413_CONTENT_TOO_LARGE,
                            detail=f"Stored PDF exceeds the {max_mb} MB limit.",
                        )
                except ValueError:
                    pass

            total_bytes = 0
            magic_checked = False
            head_buffer = bytearray()

            async for chunk in response.aiter_bytes(_STREAM_CHUNK_BYTES):
                if not chunk:
                    continue
                total_bytes += len(chunk)
                if total_bytes > max_bytes:
                    raise HTTPException(
                        status_code=status.HTTP_413_CONTENT_TOO_LARGE,
                        detail=f"Stored PDF exceeds the {max_mb} MB limit.",
                    )

                if not magic_checked:
                    head_buffer.extend(chunk[:64])
                    stripped_head = bytes(head_buffer).lstrip()
                    if len(stripped_head) >= len(_PDF_MAGIC_SIGNATURE):
                        if not stripped_head.startswith(_PDF_MAGIC_SIGNATURE):
                            raise HTTPException(
                                status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                                detail="Stored file is not a valid PDF document.",
                            )
                        magic_checked = True

                spool.write(chunk)

        if total_bytes == 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="The stored PDF file is empty.",
            )

        if not magic_checked:
            stripped_head = bytes(head_buffer).lstrip()
            if not stripped_head.startswith(_PDF_MAGIC_SIGNATURE):
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                    detail="Stored file is not a valid PDF document.",
                )

        spool.seek(0)
        pdf_bytes = spool.read()
        return DownloadedStoragePdf(
            pdf_bytes=pdf_bytes,
            filename=filename,
            storage_path=normalized_path,
        )

    except HTTPException:
        raise
    except httpx.TimeoutException as error:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="Timed out while downloading PDF from cloud storage.",
        ) from error
    except (httpx.TransportError, httpx.StreamError) as error:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="Interrupted while downloading PDF from cloud storage.",
        ) from error
    finally:
        spool.close()
        if owned_client:
            await active_client.aclose()
