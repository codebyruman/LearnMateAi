
import os

from dotenv import load_dotenv
from google import genai
from google.genai import types


# Load environment variables from backend/.env
load_dotenv()

# Read the Gemini API key securely
api_key = os.getenv("GEMINI_API_KEY")

if not api_key:
    raise RuntimeError("GEMINI_API_KEY is missing from .env")

# Create the Gemini client
client = genai.Client(api_key=api_key)


def generate_pdf_summary(pdf_text: str) -> str:
    """
    Generate a study-friendly summary of extracted PDF text.
    """

    if not pdf_text.strip():
        raise ValueError("PDF text cannot be empty.")

    prompt = f"""
You are LearnMate AI, an intelligent study assistant.

Analyze the following PDF content and create a detailed,
student-friendly study summary.

Organize the response using these sections:

1. Chapter Overview
2. Important Topics and Headings
3. Key Points
4. Important Definitions
5. Examples and Explanations
6. Quick Revision Notes

Instructions:
- Use simple and understandable English.
- Preserve important technical terms.
- Explain difficult concepts clearly.
- Use bullet points wherever appropriate.
- Do not invent information that is absent from the PDF.
- Focus on information useful for exams and revision.

PDF CONTENT:

{pdf_text}
"""

    try:
        response = client.models.generate_content(
            model="gemini-3.1-flash-lite",
            contents=prompt,
            config=types.GenerateContentConfig(
                thinking_config=types.ThinkingConfig(
                    thinking_level="low"
                )
            )
        )

        if not response.text:
            raise RuntimeError("Gemini returned an empty response.")

        return response.text

    except Exception as error:
        raise RuntimeError(
            f"Gemini summarization failed: {error}"
        ) from error
