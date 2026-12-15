
import pymupdf


def extract_pdf_text(pdf_bytes: bytes) -> str:
    """
    Extract text from every page of an uploaded PDF.
    """

    try:
        with pymupdf.open(
            stream=pdf_bytes,
            filetype="pdf"
        ) as document:

            extracted_pages = []

            for page_number, page in enumerate(document, start=1):
                page_text = page.get_text("text").strip()

                if page_text:
                    extracted_pages.append(
                        f"--- Page {page_number} ---\n{page_text}"
                    )

            extracted_text = "\n\n".join(extracted_pages)

            if not extracted_text:
                raise ValueError(
                    "No extractable text found. "
                    "This PDF may contain scanned images."
                )

            return extracted_text

    except ValueError:
        raise

    except Exception as error:
        raise ValueError(
            f"Unable to read PDF: {error}"
        ) from error
