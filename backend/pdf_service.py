import hashlib
import re

import pymupdf


def _clean_page_text(raw_text: str) -> str:
    """Normalize horizontal spacing and excessive blank lines while keeping paragraphs."""
    normalized = raw_text.replace("\r\n", "\n").replace("\r", "\n")
    lines = [re.sub(r"[ \t]+", " ", line).strip() for line in normalized.split("\n")]
    cleaned = "\n".join(lines)
    cleaned = re.sub(r"\n{3,}", "\n\n", cleaned)
    return cleaned.strip()


def extract_pdf_pages(pdf_bytes: bytes) -> dict:
    """
    Extract normalized text page-by-page alongside page count and SHA-256 content hash.
    Returns {"content_hash": str, "total_pages": int, "pages": [{"page_number": int, "text": str, "char_count": int}]}.
    """
    if not pdf_bytes:
        raise ValueError("The uploaded PDF is empty.")

    content_hash = hashlib.sha256(pdf_bytes).hexdigest()

    try:
        with pymupdf.open(stream=pdf_bytes, filetype="pdf") as document:
            total_pages = len(document)
            pages = []

            for page_number, page in enumerate(document, start=1):
                page_text = _clean_page_text(page.get_text("text"))
                if page_text:
                    pages.append(
                        {
                            "page_number": page_number,
                            "text": page_text,
                            "char_count": len(page_text),
                        }
                    )

            if not pages:
                raise ValueError(
                    "No extractable text found. "
                    "This PDF may contain scanned images."
                )

            return {
                "content_hash": content_hash,
                "total_pages": total_pages,
                "pages": pages,
            }

    except ValueError:
        raise

    except Exception as error:
        raise ValueError(
            f"Unable to read PDF: {error}"
        ) from error


def extract_pdf_text(pdf_bytes: bytes) -> str:
    """
    Extract text from every page of an uploaded PDF.
    """
    extracted = extract_pdf_pages(pdf_bytes)
    extracted_pages = [
        f"--- Page {page['page_number']} ---\n{page['text']}"
        for page in extracted["pages"]
    ]
    return "\n\n".join(extracted_pages)

