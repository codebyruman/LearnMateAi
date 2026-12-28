import json
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient

import ai_service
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

    def test_split_into_page_chunks_handles_long_multipage_pdf(self) -> None:
        pages = [f"--- Page {i} ---\n" + ("A" * 50) for i in range(1, 6)]
        joined = "\n\n".join(pages)
        chunks = ai_service.split_into_page_chunks(joined, max_chars=140)
        self.assertGreater(len(chunks), 1)
        combined = "\n".join(chunks)
        for i in range(1, 6):
            self.assertIn(f"--- Page {i} ---", combined)

    def test_generate_study_companion_validates_structured_json(self) -> None:
        mock_json = json.dumps(
            {
                "summary": {
                    "title": "Operating Systems Processes",
                    "overview": "Explains processes, states, and context switching.",
                    "introduction": "Processes are the core execution units of an OS.",
                    "important_concepts": [
                        {
                            "title": "Process Control Block",
                            "explanation": "Stores CPU registers, PID, and scheduling state.",
                        }
                    ],
                    "key_points": ["Isolation prevents memory corruption."],
                    "definitions": [
                        {"term": "PCB", "definition": "Kernel structure representing a process."}
                    ],
                    "examples": ["Switching from browser process to music player."],
                    "formulas_or_terms": ["Context Switch"],
                    "revision_notes": ["Review the 5-state process lifecycle."],
                },
                "topics": [
                    {
                        "name": "Process States",
                        "description": "Ready, running, waiting, and terminated states.",
                        "search_query": "operating system process states explained",
                        "level": "beginner",
                    },
                    {
                        "name": "Process States",
                        "description": "Duplicate should be deduped.",
                        "search_query": "duplicate",
                        "level": "Beginner",
                    },
                    {
                        "name": "Context Switching",
                        "description": "How the CPU swaps process execution context.",
                        "search_query": "context switching in operating system tutorial",
                        "level": "Intermediate",
                    },
                ],
            }
        )

        with patch("ai_service._call_gemini", return_value=mock_json):
            result = ai_service.generate_study_companion(
                "--- Page 1 ---\nProcesses and PCB details.",
                document_name="os.pdf",
            )

        self.assertEqual(result.summary.title, "Operating Systems Processes")
        self.assertIn("## Document Overview", result.summary.markdown)
        self.assertEqual(len(result.topics), 2)
        self.assertEqual(result.topics[0].level, "Beginner")
        self.assertEqual(
            result.topics[0].search_query,
            "operating system process states explained",
        )

    def test_generate_study_companion_rejects_invalid_json(self) -> None:
        with patch("ai_service._call_gemini", return_value="not json"):
            with self.assertRaises(RuntimeError):
                ai_service.generate_study_companion("--- Page 1 ---\nText")

    def test_study_companion_endpoint_rejects_non_pdf(self) -> None:
        response = self.client.post(
            "/study-companion",
            files={"file": ("notes.txt", b"hello", "text/plain")},
        )
        self.assertEqual(response.status_code, 400)

    def test_study_companion_endpoint_handles_invalid_pdf(self) -> None:
        response = self.client.post(
            "/study-companion",
            files={"file": ("bad.pdf", b"not a valid pdf", "application/pdf")},
        )
        self.assertEqual(response.status_code, 422)

    @patch("main.extract_pdf_text", return_value="--- Page 1 ---\nML basics")
    def test_study_companion_endpoint_success(self, mock_extract) -> None:
        mock_output = ai_service.StudyCompanionOutput(
            summary=ai_service.StudyCompanionSummary(
                title="Machine Learning Basics",
                overview="Covers supervised and unsupervised learning.",
                introduction="Intro to ML.",
                important_concepts=[
                    ai_service.StudyConceptItem(
                        title="Supervised Learning",
                        explanation="Learns from labelled examples.",
                    )
                ],
                key_points=["Requires labelled datasets."],
                definitions=[],
                examples=[],
                formulas_or_terms=[],
                revision_notes=["Compare regression and classification."],
                markdown="## Document Overview\nCovers supervised and unsupervised learning.",
            ),
            topics=[
                ai_service.LearningTopicItem(
                    name="Supervised Learning",
                    description="Learn with labelled data.",
                    search_query="supervised learning explained with examples",
                    level="Beginner",
                )
            ],
            chunks_processed=1,
            total_chunks=1,
        )

        with patch("main.generate_study_companion", return_value=mock_output):
            response = self.client.post(
                "/study-companion",
                files={"file": ("ml.pdf", b"%PDF-1.4 content", "application/pdf")},
            )

        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertTrue(body["success"])
        self.assertEqual(body["document"]["name"], "ml.pdf")
        self.assertEqual(body["summary"]["title"], "Machine Learning Basics")
        self.assertEqual(len(body["topics"]), 1)
        self.assertEqual(body["topics"][0]["level"], "Beginner")
        mock_extract.assert_called_once()

    @patch("main.generate_pdf_summary", return_value="## Legacy summary")
    @patch("main.extract_pdf_text", return_value="--- Page 1 ---\nLegacy")
    def test_legacy_summarize_pdf_preserved(self, mock_extract, mock_sum) -> None:
        response = self.client.post(
            "/summarize-pdf",
            files={"file": ("old.pdf", b"%PDF-1.4", "application/pdf")},
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            response.json(),
            {"filename": "old.pdf", "summary": "## Legacy summary"},
        )
        mock_extract.assert_called_once()
        mock_sum.assert_called_once()


if __name__ == "__main__":
    unittest.main()
