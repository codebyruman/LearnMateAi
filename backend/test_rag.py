from concurrent.futures import ThreadPoolExecutor
import hashlib
import math
import os
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

import pymupdf
from fastapi.testclient import TestClient
from google.genai import errors as genai_errors

import ai_service
import main
import pdf_service
from rag.embedding_service import EMBEDDING_DIMENSIONS, GeminiEmbeddingService
from rag.ingestion_service import chunk_pdf_pages, ingest_pdf_bytes
from rag.retrieval_service import RagService
from rag.vector_store import ChromaVectorStore


def _build_pdf_bytes(page_texts: list[str]) -> bytes:
    """Create a real multi-page in-memory PDF via PyMuPDF for deterministic testing."""
    doc = pymupdf.open()
    for text in page_texts:
        page = doc.new_page()
        if text:
            page.insert_text((72, 72), text)
    return doc.tobytes()


def _deterministic_vector(text: str, dim: int = EMBEDDING_DIMENSIONS) -> list[float]:
    """
    Create a deterministic normalized vector anchored to semantic topic keywords
    so ChromaDB cosine search cleanly separates distinct concepts in offline tests.
    """
    lower = text.lower()
    vec = [0.0] * dim
    topics = [
        ("cpu", "scheduling", "process", "thread", "round robin"),
        ("mitochondria", "atp", "cellular", "respiration", "glycolysis"),
        ("neural", "gradient", "backpropagation", "epoch", "loss"),
        ("photosynthesis", "chloroplast", "sunlight", "glucose"),
    ]
    matched = False
    for idx, keywords in enumerate(topics):
        score = sum(1 for kw in keywords if kw in lower)
        if score > 0:
            vec[idx] = float(score)
            matched = True

    if not matched:
        # Fallback orthogonal hash bucket past topic slots so unrelated queries have near-0 cosine similarity.
        digest = hashlib.sha256(lower.encode("utf-8")).digest()
        slot = 20 + (digest[0] % (dim - 20))
        vec[slot] = 1.0

    norm = math.sqrt(sum(v * v for v in vec)) or 1.0
    return [v / norm for v in vec]


class FakeEmbeddingService:
    model_name = "gemini-embedding-001"
    dimensions = EMBEDDING_DIMENSIONS

    def __init__(self) -> None:
        self.doc_calls = 0
        self.query_calls = 0
        self.raise_error: Exception | None = None

    def embed_documents(self, texts: list[str], title: str | None = None) -> list[list[float]]:
        if self.raise_error is not None:
            raise self.raise_error
        self.doc_calls += 1
        return [_deterministic_vector(t, self.dimensions) for t in texts]

    def embed_query(self, question: str) -> list[float]:
        if self.raise_error is not None:
            raise self.raise_error
        self.query_calls += 1
        return _deterministic_vector(question, self.dimensions)


class RagPipelineTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp_dir = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.vector_store = ChromaVectorStore(persist_directory=self.temp_dir.name)
        self.embedder = FakeEmbeddingService()

        def fake_answer_generator(question, retrieved_chunks, history=None):
            top = retrieved_chunks[0]
            return {
                "grounded": True,
                "answer": f"Grounded answer from Page {top['page_number']}: {top['text'][:80]}",
            }

        self.rag = RagService(
            vector_store=self.vector_store,
            embedding_service=self.embedder,
            answer_generator=fake_answer_generator,
        )

    def tearDown(self) -> None:
        self.vector_store.close()
        self.temp_dir.cleanup()

    def test_pdf_extraction_preserves_page_numbers_and_rejects_empty(self) -> None:
        pdf_bytes = _build_pdf_bytes(["First page content", "", "Third page notes"])
        extracted = pdf_service.extract_pdf_pages(pdf_bytes)

        self.assertEqual(extracted["total_pages"], 3)
        self.assertEqual(len(extracted["pages"]), 2)
        self.assertEqual(extracted["pages"][0]["page_number"], 1)
        self.assertEqual(extracted["pages"][1]["page_number"], 3)

        blank_pdf = _build_pdf_bytes(["   "])
        with self.assertRaises(ValueError):
            pdf_service.extract_pdf_pages(blank_pdf)

        with self.assertRaises(ValueError):
            pdf_service.extract_pdf_pages(b"not-a-pdf")

    def test_chunking_with_overlap_and_page_provenance(self) -> None:
        long_page_1 = ("CPU scheduling allocates processor time among ready processes. " * 25).strip()
        page_2 = "Mitochondria produce ATP through cellular respiration and oxidative phosphorylation."
        pages = [
            {"page_number": 1, "text": long_page_1, "char_count": len(long_page_1)},
            {"page_number": 2, "text": page_2, "char_count": len(page_2)},
        ]

        chunks = chunk_pdf_pages(
            pages=pages,
            document_id="doc_chunk_test",
            filename="notes.pdf",
            content_hash="a" * 64,
            chunk_size=500,
            chunk_overlap=100,
        )

        self.assertGreaterEqual(len(chunks), 3)
        self.assertTrue(all(chunk.text.strip() for chunk in chunks))
        self.assertEqual(chunks[0].page_number, 1)
        self.assertEqual(chunks[-1].page_number, 2)
        # Verify overlap continuity between consecutive page-1 chunks.
        self.assertTrue(chunks[0].text[-30:].strip() in chunks[1].text)

    def test_embedding_service_batches_aligns_tasks_and_retries_transient(self) -> None:
        mock_client = MagicMock()
        call_counter = {"count": 0}

        def fake_embed_content(*, model, contents, config):
            call_counter["count"] += 1
            if call_counter["count"] == 1:
                raise TimeoutError("transient timeout")
            return SimpleNamespace(
                embeddings=[SimpleNamespace(values=[0.1] * EMBEDDING_DIMENSIONS) for _ in contents]
            )

        mock_client.models.embed_content.side_effect = fake_embed_content
        svc = GeminiEmbeddingService(genai_client=mock_client, batch_size=2)

        with patch("ai_service.time.sleep", return_value=None):
            doc_vecs = svc.embed_documents(["chunk 1", "chunk 2", "chunk 3"], title="OS.pdf")
        self.assertEqual(len(doc_vecs), 3)
        self.assertEqual(len(doc_vecs[0]), EMBEDDING_DIMENSIONS)

        query_vec = svc.embed_query("What is CPU scheduling?")
        self.assertEqual(len(query_vec), EMBEDDING_DIMENSIONS)

        last_config = mock_client.models.embed_content.call_args.kwargs["config"]
        self.assertEqual(last_config.task_type, "RETRIEVAL_QUERY")
        self.assertEqual(last_config.output_dimensionality, EMBEDDING_DIMENSIONS)

    def test_persistent_storage_across_restart_and_document_isolation(self) -> None:
        os_pdf = _build_pdf_bytes([
            "Operating system CPU scheduling uses round robin queues for process fairness.",
            "Page two discusses thread synchronization and mutexes.",
        ])
        bio_pdf = _build_pdf_bytes([
            "Mitochondria generate cellular ATP during aerobic respiration and glycolysis.",
        ])

        idx_os = self.rag.index_document(os_pdf, "os.pdf", "doc_os", user_id="student_1")
        idx_bio = self.rag.index_document(bio_pdf, "bio.pdf", "doc_bio", user_id="student_1")
        self.assertEqual(idx_os.status, "indexed")
        self.assertEqual(idx_bio.status, "indexed")

        # Close and re-open ChromaVectorStore to prove persistence across backend restarts.
        self.vector_store.close()
        reopened_store = ChromaVectorStore(persist_directory=self.temp_dir.name)
        self.vector_store = reopened_store
        restarted_rag = RagService(
            vector_store=reopened_store,
            embedding_service=self.embedder,
            answer_generator=lambda question, retrieved_chunks, history=None: {
                "grounded": True,
                "answer": f"From Page {retrieved_chunks[0]['page_number']}",
            },
        )

        # Querying doc_os must never leak chunks from doc_bio.
        res = restarted_rag.ask_document(
            document_id="doc_os",
            question="How does CPU scheduling handle threads and processes?",
            user_id="student_1",
        )
        self.assertTrue(res.grounded)
        self.assertTrue(all(src.document_id == "doc_os" for src in res.sources))
        self.assertEqual(res.sources[0].page_number, 1)

        # Different user_id cannot see student_1's document.
        other_status = restarted_rag.get_status("doc_os", user_id="student_2")
        self.assertFalse(other_status.indexed)

    def test_duplicate_upload_skips_reembedding_and_reindex_replaces_stale(self) -> None:
        pdf_v1 = _build_pdf_bytes(["CPU scheduling basics in version one."])
        first = self.rag.index_document(pdf_v1, "notes.pdf", "doc_dup")
        self.assertFalse(first.already_indexed)
        self.assertEqual(self.embedder.doc_calls, 1)

        # Re-upload identical PDF -> cached without calling embedding API again.
        second = self.rag.index_document(pdf_v1, "notes.pdf", "doc_dup")
        self.assertTrue(second.already_indexed)
        self.assertEqual(second.status, "cached")
        self.assertEqual(self.embedder.doc_calls, 1)

        # Failed re-index keeps previous valid vectors intact!
        pdf_v2 = _build_pdf_bytes(["Backpropagation neural gradient descent in version two."])
        self.embedder.raise_error = RuntimeError("Temporary Gemini outage")
        with self.assertRaises(RuntimeError):
            self.rag.index_document(pdf_v2, "notes.pdf", "doc_dup", force_reindex=True)
        self.embedder.raise_error = None
        still_v1 = self.rag.get_status("doc_dup")
        self.assertTrue(still_v1.indexed)
        self.assertEqual(still_v1.content_hash, first.content_hash)

        # Successful re-index replaces old chunks completely.
        third = self.rag.index_document(pdf_v2, "notes.pdf", "doc_dup")
        self.assertFalse(third.already_indexed)
        self.assertNotEqual(third.content_hash, first.content_hash)

    def test_unsupported_question_returns_honest_ungrounded_response(self) -> None:
        bio_pdf = _build_pdf_bytes([
            "Photosynthesis converts sunlight into chemical glucose inside chloroplast organelles."
        ])
        self.rag.index_document(bio_pdf, "bio.pdf", "doc_bio")

        res = self.rag.ask_document(
            document_id="doc_bio",
            question="What is the quarterly revenue of Acme Robotics in 1998?",
        )
        self.assertFalse(res.grounded)
        self.assertEqual(res.sources, [])
        self.assertIn("does not appear", res.answer.lower())

    def test_delete_removes_vectors_cleanly(self) -> None:
        pdf = _build_pdf_bytes(["Neural networks optimize loss using backpropagation."])
        self.rag.index_document(pdf, "dl.pdf", "doc_del")
        self.assertTrue(self.rag.get_status("doc_del").indexed)

        deleted = self.rag.delete_document("doc_del")
        self.assertGreater(deleted.deleted_chunks, 0)
        self.assertFalse(self.rag.get_status("doc_del").indexed)

        # Idempotent second delete.
        deleted_again = self.rag.delete_document("doc_del")
        self.assertEqual(deleted_again.deleted_chunks, 0)


class RagApiEndpointTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp_dir = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.vector_store = ChromaVectorStore(persist_directory=self.temp_dir.name)
        self.embedder = FakeEmbeddingService()

        def fake_answer_generator(question, retrieved_chunks, history=None):
            top = retrieved_chunks[0]
            return {
                "grounded": True,
                "answer": f"Based on Page {top['page_number']}, {top['text']}",
            }

        self.test_rag = RagService(
            vector_store=self.vector_store,
            embedding_service=self.embedder,
            answer_generator=fake_answer_generator,
        )
        self.patcher = patch.object(main, "rag_service", self.test_rag)
        self.patcher.start()
        self.client = TestClient(main.app)

    def tearDown(self) -> None:
        self.patcher.stop()
        self.vector_store.close()
        self.temp_dir.cleanup()

    def test_rag_api_full_lifecycle_and_validation(self) -> None:
        # Bad document_id rejected.
        bad_status = self.client.get("/rag/documents/bad id!/status")
        self.assertEqual(bad_status.status_code, 400)

        # Ask before indexing returns 404.
        unindexed_ask = self.client.post(
            "/rag/ask",
            json={"document_id": "doc_101", "question": "What is CPU scheduling?"},
        )
        self.assertEqual(unindexed_ask.status_code, 404)

        # Reject non-PDF and empty/scanned PDF.
        non_pdf = self.client.post(
            "/rag/documents/index",
            files={"file": ("notes.txt", b"hello", "text/plain")},
            data={"document_id": "doc_101"},
        )
        self.assertEqual(non_pdf.status_code, 400)

        blank_pdf = _build_pdf_bytes(["   "])
        scanned_res = self.client.post(
            "/rag/documents/index",
            files={"file": ("scan.pdf", blank_pdf, "application/pdf")},
            data={"document_id": "doc_101"},
        )
        self.assertEqual(scanned_res.status_code, 422)

        # Valid index.
        valid_pdf = _build_pdf_bytes([
            "CPU scheduling manages process execution queues in modern kernels.",
            "Mitochondria synthesize ATP during respiration.",
        ])
        idx_res = self.client.post(
            "/rag/documents/index",
            files={"file": ("study.pdf", valid_pdf, "application/pdf")},
            data={"document_id": "doc_101"},
        )
        self.assertEqual(idx_res.status_code, 200)
        self.assertEqual(idx_res.json()["status"], "indexed")
        self.assertEqual(idx_res.json()["total_pages"], 2)

        # Status check.
        status_res = self.client.get("/rag/documents/doc_101/status")
        self.assertEqual(status_res.status_code, 200)
        self.assertTrue(status_res.json()["indexed"])
        self.assertTrue(status_res.json()["compatible"])

        # Ask grounded question.
        ask_res = self.client.post(
            "/rag/ask",
            json={
                "document_id": "doc_101",
                "question": "Explain CPU scheduling and process execution.",
                "history": [{"role": "user", "text": "Hi"}],
                "top_k": 3,
            },
        )
        self.assertEqual(ask_res.status_code, 200)
        body = ask_res.json()
        self.assertTrue(body["grounded"])
        self.assertGreaterEqual(len(body["sources"]), 1)
        self.assertEqual(body["sources"][0]["document_id"], "doc_101")
        self.assertEqual(body["sources"][0]["page_number"], 1)

        # Delete removes records.
        del_res = self.client.delete("/rag/documents/doc_101")
        self.assertEqual(del_res.status_code, 200)
        self.assertGreater(del_res.json()["deleted_chunks"], 0)

        after_status = self.client.get("/rag/documents/doc_101/status")
        self.assertFalse(after_status.json()["indexed"])

    def test_rag_api_handles_rate_limit_and_oversized_upload(self) -> None:
        valid_pdf = _build_pdf_bytes(["Neural gradient backpropagation example."])

        # Rate limit (429).
        self.embedder.raise_error = ai_service.GeminiRateLimitError("429 quota exceeded")
        rate_res = self.client.post(
            "/rag/documents/index",
            files={"file": ("ml.pdf", valid_pdf, "application/pdf")},
            data={"document_id": "doc_rl"},
        )
        self.assertEqual(rate_res.status_code, 429)
        self.embedder.raise_error = None

        # Upload limit (413).
        with patch.object(main, "MAX_UPLOAD_SIZE_BYTES", 10):
            too_big = self.client.post(
                "/rag/documents/index",
                files={"file": ("big.pdf", valid_pdf, "application/pdf")},
                data={"document_id": "doc_big"},
            )
        self.assertEqual(too_big.status_code, 413)

    def test_ai_service_retry_maps_rate_limit_without_crashing(self) -> None:
        with patch("ai_service.time.sleep", return_value=None):
            with self.assertRaises(ai_service.GeminiRateLimitError):
                ai_service.retry_gemini_call(
                    lambda: (_ for _ in ()).throw(RuntimeError("429 RESOURCE_EXHAUSTED")),
                    "Gemini failed",
                )

    def test_x_user_id_blocked_outside_development_mode(self) -> None:
        pdf = _build_pdf_bytes(["CPU scheduling basics."])
        with patch.dict(os.environ, {"APP_ENV": "development"}):
            dev_res = self.client.post(
                "/rag/documents/index",
                files={"file": ("os.pdf", pdf, "application/pdf")},
                data={"document_id": "doc_dev_user"},
                headers={"X-User-Id": "student_alpha"},
            )
        self.assertEqual(dev_res.status_code, 200)

        with patch.dict(os.environ, {"APP_ENV": "production"}):
            prod_header_res = self.client.get(
                "/rag/documents/doc_dev_user/status",
                headers={"X-User-Id": "student_alpha"},
            )
            prod_default_res = self.client.get("/rag/documents/doc_dev_user/status")
        self.assertEqual(prod_header_res.status_code, 403)
        self.assertEqual(prod_default_res.status_code, 200)
        self.assertFalse(prod_default_res.json()["indexed"])

    def test_empty_and_whitespace_questions_both_return_400_and_history_bounded(self) -> None:
        empty_res = self.client.post(
            "/rag/ask",
            json={"document_id": "doc_101", "question": ""},
        )
        ws_res = self.client.post(
            "/rag/ask",
            json={"document_id": "doc_101", "question": "   "},
        )
        self.assertEqual(empty_res.status_code, 400)
        self.assertEqual(ws_res.status_code, 400)

        long_history = [{"role": "user", "text": "hi"} for _ in range(21)]
        hist_res = self.client.post(
            "/rag/ask",
            json={"document_id": "doc_101", "question": "hi", "history": long_history},
        )
        self.assertEqual(hist_res.status_code, 422)

    def test_malformed_json_in_rag_answer_fails_closed_as_ungrounded(self) -> None:
        chunks = [{"page_number": 2, "chunk_index": 0, "text": "TLB speeds up paging."}]
        with patch("ai_service._call_gemini", return_value="Not valid JSON response"):
            res = ai_service.generate_grounded_rag_answer("What is TLB?", chunks)
        self.assertFalse(res["grounded"])
        self.assertIn("could not verify", res["answer"].lower())

        with patch("ai_service._call_gemini", return_value='{"grounded": "yes", "answer": "abc"}'):
            res_bad_schema = ai_service.generate_grounded_rag_answer("What is TLB?", chunks)
        self.assertFalse(res_bad_schema["grounded"])

    def test_similarity_gate_filters_weak_top_hits_and_distant_siblings(self) -> None:
        store = MagicMock()
        store.get_document_status.return_value = {"indexed": True, "compatible": True}
        embedder = MagicMock()
        embedder.model_name = "gemini-embedding-001"
        embedder.embed_query.return_value = [0.1] * EMBEDDING_DIMENSIONS
        answer_gen = MagicMock(return_value={"grounded": True, "answer": "Page 2 answer"})

        rag = RagService(
            vector_store=store,
            embedding_service=embedder,
            answer_generator=answer_gen,
        )

        # Case 1: top score 0.53 < min_top_similarity (0.56) short-circuits without calling LLM.
        store.query_chunks.return_value = [
            {"document_id": "d1", "page_number": 1, "page_end": 1, "chunk_index": 0, "text": "weak", "similarity": 0.53}
        ]
        weak = rag.ask_document("d1", "unrelated question")
        self.assertFalse(weak.grounded)
        self.assertEqual(weak.sources, [])
        answer_gen.assert_not_called()

        # Case 2: top score 0.75 keeps sibling at 0.70 (within 0.07) and drops 0.58 (> 0.07 gap).
        store.query_chunks.return_value = [
            {"document_id": "d1", "page_number": 2, "page_end": 3, "chunk_index": 1, "text": "match", "similarity": 0.75},
            {"document_id": "d1", "page_number": 4, "page_end": 4, "chunk_index": 2, "text": "near", "similarity": 0.70},
            {"document_id": "d1", "page_number": 1, "page_end": 1, "chunk_index": 0, "text": "far", "similarity": 0.58},
        ]
        strong = rag.ask_document("d1", "grounded question")
        self.assertTrue(strong.grounded)
        self.assertEqual([s.page_number for s in strong.sources], [2, 4])
        self.assertEqual(strong.sources[0].page_end, 3)

    def test_concurrent_indexing_and_deletion_are_thread_safe(self) -> None:
        pdf_a = _build_pdf_bytes(["CPU scheduling round robin queue."])
        pdf_b = _build_pdf_bytes(["Virtual memory paging TLB frame lookup."])
        store_dir = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        try:
            # Verify true cold-start RagService() with no injected store or embedder does not deadlock.
            cold_rag = RagService()
            with patch.dict(os.environ, {"CHROMA_PERSIST_DIR": store_dir.name}):
                cold_status = cold_rag.get_status("cold_doc_check")
                self.assertFalse(cold_status.indexed)
                cold_rag.vector_store.close()

            rag = RagService(embedding_service=self.embedder)
            with patch.dict(os.environ, {"CHROMA_PERSIST_DIR": store_dir.name}):
                # Verify lazy vector_store init under concurrency returns a single instance.
                with ThreadPoolExecutor(max_workers=6) as pool:
                    stores = list(pool.map(lambda _: rag.vector_store, range(6)))
                self.assertEqual(len({id(s) for s in stores}), 1)

                # Concurrent index + reindex + delete across threads on same document_id.
                def worker(i: int) -> None:
                    if i % 3 == 0:
                        rag.delete_document("doc_race")
                    else:
                        rag.index_document(pdf_a if i % 2 == 0 else pdf_b, "race.pdf", "doc_race", force_reindex=True)

                with ThreadPoolExecutor(max_workers=6) as pool:
                    list(pool.map(worker, range(12)))

                # Final deterministic index must leave clean consistent state.
                final = rag.index_document(pdf_b, "race.pdf", "doc_race", force_reindex=True)
                self.assertEqual(final.chunk_count, 1)
                self.assertEqual(rag.get_status("doc_race").chunk_count, 1)
                rag.vector_store.close()
        finally:
            store_dir.cleanup()

    def test_max_index_chunks_and_token_limit_embedding_fallback(self) -> None:
        many_pages = [
            {"page_number": i + 1, "text": f"Valid study content on page {i + 1}.", "char_count": 32}
            for i in range(6)
        ]
        with self.assertRaises(ValueError):
            chunk_pdf_pages(many_pages, "doc_big", "big.pdf", "b" * 64, max_chunks=4)

        mock_client = MagicMock()
        calls = {"n": 0}

        def fake_embed(*, model, contents, config):
            calls["n"] += 1
            if calls["n"] == 1:
                raise genai_errors.APIError(400, {"error": {"message": "Input payload token length exceeded"}})
            return SimpleNamespace(
                embeddings=[SimpleNamespace(values=[0.2] * EMBEDDING_DIMENSIONS) for _ in contents]
            )

        mock_client.models.embed_content.side_effect = fake_embed
        svc = GeminiEmbeddingService(genai_client=mock_client, batch_size=2)
        with patch("ai_service.time.sleep", return_value=None):
            vecs = svc.embed_documents(["x" * 1600])
        self.assertEqual(len(vecs), 1)
        self.assertEqual(calls["n"], 2)

    def test_phase4_stratified_rag_for_quiz_flashcards_and_companion_topic_pages(self) -> None:
        long_pdf = _build_pdf_bytes([
            "\n".join(["Page 1 covers CPU scheduling round robin queues."] * 8),
            "\n".join(["Page 2 explains virtual memory TLB caching."] * 8),
            "\n".join(["Page 3 describes neural gradient backpropagation."] * 8),
            "\n".join(["Page 4 details mitochondria ATP cellular respiration."] * 8),
        ])

        captured = {}

        def fake_quiz(*, pdf_text, num_questions=5, difficulty="medium"):
            captured["quiz_text"] = pdf_text
            return [
                {
                    "id": "q1",
                    "question": "Q1?",
                    "options": ["A", "B", "C", "D"],
                    "correct_index": 0,
                    "explanation": "E1",
                }
            ]

        def fake_cards(*, pdf_text, count=10):
            captured["cards_text"] = pdf_text
            return [{"id": "fc1", "front": "F1", "back": "B1"}]

        companion_out = ai_service.StudyCompanionOutput(
            summary=ai_service.StudyCompanionSummary(
                title="OS & ML",
                overview="Overview",
                introduction="Intro",
                key_points=["Key 1"],
            ),
            topics=[
                ai_service.LearningTopicItem(
                    name="CPU Scheduling",
                    description="Round robin queues",
                    search_query="cpu scheduling round robin",
                    level="Beginner",
                ),
                ai_service.LearningTopicItem(
                    name="Mitochondria ATP",
                    description="Cellular respiration",
                    search_query="mitochondria atp respiration",
                    level="Intermediate",
                ),
            ],
        )

        # Threshold set below total PDF size so stratified RAG path activates cleanly.
        with patch.object(main, "MAX_PDF_CONTEXT_CHARS", 1400):
            with patch("main.generate_pdf_quiz", side_effect=fake_quiz):
                q_res = self.client.post(
                    "/quiz-pdf",
                    files={"file": ("long.pdf", long_pdf, "application/pdf")},
                    data={"num_questions": "1", "difficulty": "medium", "document_id": "doc_p4"},
                )
            self.assertEqual(q_res.status_code, 200)
            self.assertEqual(q_res.json()["document_coverage"], "stratified_rag")
            # Stratified sample must cover page 1 and page 4 despite max_chars=1400!
            self.assertIn("--- Page 1 ---", captured["quiz_text"])
            self.assertIn("--- Page 4 ---", captured["quiz_text"])

            with patch("main.generate_pdf_flashcards", side_effect=fake_cards):
                f_res = self.client.post(
                    "/flashcards-pdf",
                    files={"file": ("long.pdf", long_pdf, "application/pdf")},
                    data={"count": "1", "document_id": "doc_p4"},
                )
            self.assertEqual(f_res.status_code, 200)
            self.assertEqual(f_res.json()["document_coverage"], "stratified_rag")
            self.assertIn("--- Page 4 ---", captured["cards_text"])

        with patch("main.generate_study_companion", return_value=companion_out):
            c_res = self.client.post(
                "/study-companion",
                files={"file": ("long.pdf", long_pdf, "application/pdf")},
                data={"document_id": "doc_p4"},
            )
        self.assertEqual(c_res.status_code, 200)
        topics = c_res.json()["topics"]
        self.assertEqual(topics[0]["page_numbers"], [1])
        self.assertEqual(topics[1]["page_numbers"], [4])


if __name__ == "__main__":
    unittest.main()
