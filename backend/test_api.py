import json
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient

import main


class BackendApiTests(unittest.TestCase):
    def setUp(self) -> None:
        self.client = TestClient(main.app)

    def test_health_endpoint(self) -> None:
        response = self.client.get("/health")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {"status": "healthy"})

    def test_chat_pdf_rejects_empty_question(self) -> None:
        response = self.client.post(
            "/chat-pdf",
            files={"file": ("notes.pdf", b"%PDF-1.4", "application/pdf")},
            data={"question": "   ", "history": "[]"},
        )
        self.assertEqual(response.status_code, 400)
        self.assertIn("question", response.json()["detail"].lower())

    def test_chat_pdf_rejects_non_pdf(self) -> None:
        response = self.client.post(
            "/chat-pdf",
            files={"file": ("notes.txt", b"hello", "text/plain")},
            data={"question": "What is this?", "history": "[]"},
        )
        self.assertEqual(response.status_code, 400)

    @patch("main.answer_pdf_question", return_value="A process has its own memory.")
    @patch("main.extract_pdf_text", return_value="--- Page 1 ---\nProcesses and threads")
    def test_chat_pdf_success(self, mock_extract, mock_answer) -> None:
        history = json.dumps([{"role": "user", "text": "Hi"}])
        response = self.client.post(
            "/chat-pdf",
            files={"file": ("os.pdf", b"%PDF-1.4 content", "application/pdf")},
            data={"question": "What is a process?", "history": history},
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            response.json(),
            {
                "filename": "os.pdf",
                "answer": "A process has its own memory.",
            },
        )
        mock_extract.assert_called_once()
        mock_answer.assert_called_once()

    def test_quiz_pdf_rejects_invalid_count(self) -> None:
        response = self.client.post(
            "/quiz-pdf",
            files={"file": ("os.pdf", b"%PDF-1.4", "application/pdf")},
            data={"num_questions": "0", "difficulty": "medium"},
        )
        self.assertEqual(response.status_code, 400)

    @patch(
        "main.generate_pdf_quiz",
        return_value=[
            {
                "id": "q1",
                "question": "Which algorithm can cause starvation?",
                "options": ["Round Robin", "Priority Scheduling", "FCFS", "None"],
                "correct_index": 1,
                "explanation": "Low-priority tasks may wait indefinitely.",
            }
        ],
    )
    @patch("main.extract_pdf_text", return_value="--- Page 1 ---\nScheduling")
    def test_quiz_pdf_success(self, mock_extract, mock_quiz) -> None:
        response = self.client.post(
            "/quiz-pdf",
            files={"file": ("os.pdf", b"%PDF-1.4", "application/pdf")},
            data={"num_questions": "5", "difficulty": "medium"},
        )
        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body["filename"], "os.pdf")
        self.assertEqual(len(body["questions"]), 1)
        self.assertEqual(body["questions"][0]["correct_index"], 1)
        mock_extract.assert_called_once()
        mock_quiz.assert_called_once()

    def test_flashcards_pdf_rejects_invalid_count(self) -> None:
        response = self.client.post(
            "/flashcards-pdf",
            files={"file": ("os.pdf", b"%PDF-1.4", "application/pdf")},
            data={"count": "0"},
        )
        self.assertEqual(response.status_code, 400)

    @patch(
        "main.generate_pdf_flashcards",
        return_value=[
            {
                "id": "fc1",
                "front": "Define Deadlock.",
                "back": "Processes waiting indefinitely for resources held by each other.",
            }
        ],
    )
    @patch("main.extract_pdf_text", return_value="--- Page 1 ---\nDeadlocks")
    def test_flashcards_pdf_success(self, mock_extract, mock_cards) -> None:
        response = self.client.post(
            "/flashcards-pdf",
            files={"file": ("os.pdf", b"%PDF-1.4", "application/pdf")},
            data={"count": "10"},
        )
        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body["filename"], "os.pdf")
        self.assertEqual(len(body["flashcards"]), 1)
        self.assertEqual(body["flashcards"][0]["front"], "Define Deadlock.")
        mock_extract.assert_called_once()
        mock_cards.assert_called_once()


if __name__ == "__main__":
    unittest.main()
