from datetime import datetime, timedelta, timezone
import json
import os
import tempfile
import unittest
from unittest.mock import patch

from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient
import httpx
import jwt
import pymupdf

import auth
import main
import storage_service
from rag.retrieval_service import RagService
from rag.vector_store import ChromaVectorStore
from test_rag import FakeEmbeddingService

_SUPABASE_URL = "https://learnmate-storage-test.supabase.co"
_ANON_KEY = "test-anon-key-not-secret"
_ISSUER = f"{_SUPABASE_URL}/auth/v1"
_USER_A = "11111111-1111-4111-8111-111111111111"
_USER_B = "22222222-2222-4222-8222-222222222222"


def _make_pdf_bytes(text: str = "Operating Systems covers CPU scheduling and virtual memory.") -> bytes:
    doc = pymupdf.open()
    page = doc.new_page()
    page.insert_text((72, 72), text)
    return doc.tobytes()


class _FixedAsyncStream(httpx.AsyncByteStream):
    def __init__(self, chunks: list[bytes], fail_after_first: bool = False) -> None:
        self._chunks = chunks
        self._fail_after_first = fail_after_first

    async def __aiter__(self):
        for idx, chunk in enumerate(self._chunks):
            if idx == 1 and self._fail_after_first:
                raise httpx.ReadError("Simulated mid-stream network drop")
            yield chunk


class StorageIntegrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.ec_priv = ec.generate_private_key(ec.SECP256R1())
        cls.ec_jwk = json.loads(jwt.algorithms.ECAlgorithm.to_jwk(cls.ec_priv.public_key()))
        cls.ec_jwk["kid"] = "storage-ec-1"
        cls.ec_jwk["use"] = "sig"
        cls.ec_jwk["alg"] = "ES256"

    def setUp(self) -> None:
        auth.clear_jwks_cache()
        self.client = TestClient(main.app)
        self.valid_pdf = _make_pdf_bytes()

        async def _allow_rl(bucket: str):
            return (True, 10, 0)

        self._rl_patcher = patch("rate_limit.consume_user_rate_limit", side_effect=_allow_rl)
        self._rl_patcher.start()

    def tearDown(self) -> None:
        self._rl_patcher.stop()
        auth.clear_jwks_cache()

    def _prod_env(self) -> dict[str, str]:
        return {
            "APP_ENV": "production",
            "SUPABASE_URL": _SUPABASE_URL,
            "SUPABASE_ANON_KEY": _ANON_KEY,
        }

    def _issue_jwt(self, user_id: str = _USER_A, exp_seconds: int = 300) -> str:
        now = datetime.now(timezone.utc)
        payload = {
            "sub": user_id,
            "iss": _ISSUER,
            "aud": "authenticated",
            "iat": int(now.timestamp()),
            "exp": int((now + timedelta(seconds=exp_seconds)).timestamp()),
        }
        return jwt.encode(
            payload,
            self.ec_priv,
            algorithm="ES256",
            headers={"kid": "storage-ec-1"},
        )

    def _patch_mock_storage(self, handler):
        real_async_client = httpx.AsyncClient

        def _client_factory(*args, **kwargs):
            kwargs["transport"] = httpx.MockTransport(handler)
            return real_async_client(*args, **kwargs)

        return patch("storage_service.httpx.AsyncClient", side_effect=_client_factory)

    def test_1_2_3_successful_authenticated_download_url_and_jwt_forwarding(self) -> None:
        seen_requests: list[httpx.Request] = []

        def handler(request: httpx.Request) -> httpx.Response:
            seen_requests.append(request)
            return httpx.Response(200, content=self.valid_pdf)

        token = self._issue_jwt(_USER_A)
        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_mock_storage(handler):
                    with patch("main.generate_pdf_summary", return_value="Summary OK"):
                        res = self.client.post(
                            "/summarize-pdf",
                            data={"storage_path": f"{_USER_A}/doc_101.pdf"},
                            headers={"Authorization": f"Bearer {token}"},
                        )

        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.json(), {"filename": "doc_101.pdf", "summary": "Summary OK"})
        self.assertEqual(len(seen_requests), 1)
        req = seen_requests[0]
        self.assertEqual(
            str(req.url),
            f"{_SUPABASE_URL}/storage/v1/object/authenticated/user-pdfs/{_USER_A}/doc_101.pdf",
        )
        self.assertEqual(req.headers.get("authorization"), f"Bearer {token}")
        self.assertEqual(req.headers.get("apikey"), _ANON_KEY)
        # Bucket must never be duplicated
        self.assertEqual(str(req.url).count("user-pdfs"), 1)

    def test_4_to_9_storage_path_validation_rejects_bad_paths_before_network(self) -> None:
        network_called = False

        def handler(request: httpx.Request) -> httpx.Response:
            nonlocal network_called
            network_called = True
            return httpx.Response(200, content=self.valid_pdf)

        token = self._issue_jwt(_USER_A)
        bad_cases = [
            ("", 400),
            ("   ", 400),
            (f"/{_USER_A}/doc_1.pdf", 400),
            (f"{_USER_A}/../{_USER_B}/doc_1.pdf", 400),
            (f"{_USER_A}/%2e%2e/{_USER_B}/doc_1.pdf", 400),
            (f"{_USER_A}\\doc_1.pdf", 400),
            (f"user-pdfs/{_USER_A}/doc_1.pdf", 400),
            (f"{_USER_A}/notes.txt", 400),
            (f"{_USER_A}/bad name!.pdf", 400),
            (f"{_USER_B}/doc_1.pdf", 403),  # Cross-user UUID access
        ]

        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_mock_storage(handler):
                    for path, expected_status in bad_cases:
                        res = self.client.post(
                            "/summarize-pdf",
                            data={"storage_path": path},
                            headers={"Authorization": f"Bearer {token}"},
                        )
                        self.assertEqual(
                            res.status_code,
                            expected_status,
                            f"Path {path!r} returned {res.status_code} ({res.text})",
                        )

                    # Also ensure mismatched document_id vs storage_path filename is rejected
                    mismatch = self.client.post(
                        "/rag/documents/index",
                        data={
                            "document_id": "doc_expected",
                            "storage_path": f"{_USER_A}/doc_other.pdf",
                        },
                        headers={"Authorization": f"Bearer {token}"},
                    )
                    self.assertEqual(mismatch.status_code, 400)

        self.assertFalse(network_called, "Validation must reject unsafe paths before making HTTP calls.")

    def test_10_11_12_missing_unauthorized_and_expired_jwt_behavior(self) -> None:
        token = self._issue_jwt(_USER_A)
        expired_token = self._issue_jwt(_USER_A, exp_seconds=-120)

        def missing_handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(
                400,
                json={"statusCode": "404", "error": "not_found", "message": "Object not found"},
            )

        def direct_404_handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(404, text="Not Found")

        def denied_handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(403, json={"message": "new row violates row-level security"})

        def unauth_handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(401, json={"message": "JWT expired"})

        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                for h, expected in (
                    (missing_handler, 404),
                    (direct_404_handler, 404),
                    (denied_handler, 403),
                    (unauth_handler, 401),
                ):
                    with self._patch_mock_storage(h):
                        res = self.client.post(
                            "/summarize-pdf",
                            data={"storage_path": f"{_USER_A}/doc_1.pdf"},
                            headers={"Authorization": f"Bearer {token}"},
                        )
                        self.assertEqual(res.status_code, expected)

                # Expired JWT blocked at auth layer before storage download
                res_exp = self.client.post(
                    "/summarize-pdf",
                    data={"storage_path": f"{_USER_A}/doc_1.pdf"},
                    headers={"Authorization": f"Bearer {expired_token}"},
                )
                self.assertEqual(res_exp.status_code, 401)

    def test_13_14_15_16_17_file_validation_errors_and_missing_config(self) -> None:
        token = self._issue_jwt(_USER_A)

        def empty_handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(200, content=b"")

        def non_pdf_handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(200, content=b"<html>Not a PDF document</html>")

        def header_oversized_handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(
                200,
                headers={"content-length": str(21 * 1024 * 1024)},
                content=b"%PDF-1.4",
            )

        def stream_oversized_handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(
                200,
                stream=_FixedAsyncStream([b"%PDF-1.4 ", b"A" * (1024 * 1024 + 10)]),
            )

        def interrupted_handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(
                200,
                stream=_FixedAsyncStream([b"%PDF-1.4 ", b"more"], fail_after_first=True),
            )

        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                for h, expected in (
                    (empty_handler, 400),
                    (non_pdf_handler, 422),
                    (header_oversized_handler, 413),
                    (interrupted_handler, 502),
                ):
                    with self._patch_mock_storage(h):
                        res = self.client.post(
                            "/summarize-pdf",
                            data={"storage_path": f"{_USER_A}/doc_1.pdf"},
                            headers={"Authorization": f"Bearer {token}"},
                        )
                        self.assertEqual(res.status_code, expected)

                with patch.dict(os.environ, {"MAX_UPLOAD_SIZE_MB": "1"}):
                    with self._patch_mock_storage(stream_oversized_handler):
                        res_big = self.client.post(
                            "/summarize-pdf",
                            data={"storage_path": f"{_USER_A}/doc_1.pdf"},
                            headers={"Authorization": f"Bearer {token}"},
                        )
                        self.assertEqual(res_big.status_code, 413)

                # Missing SUPABASE_ANON_KEY fails safely with 503
                with patch.dict(os.environ, {"SUPABASE_ANON_KEY": ""}):
                    res_cfg = self.client.post(
                        "/summarize-pdf",
                        data={"storage_path": f"{_USER_A}/doc_1.pdf"},
                        headers={"Authorization": f"Bearer {token}"},
                    )
                    self.assertEqual(res_cfg.status_code, 503)

    def test_18_19_20_dual_input_rules_both_neither_and_local_multipart(self) -> None:
        token = self._issue_jwt(_USER_A)
        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                both = self.client.post(
                    "/summarize-pdf",
                    files={"file": ("local.pdf", self.valid_pdf, "application/pdf")},
                    data={"storage_path": f"{_USER_A}/doc_1.pdf"},
                    headers={"Authorization": f"Bearer {token}"},
                )
                neither = self.client.post(
                    "/summarize-pdf",
                    headers={"Authorization": f"Bearer {token}"},
                )
        self.assertEqual(both.status_code, 400)
        self.assertEqual(neither.status_code, 400)

        # Local dev multipart remains functional cleanly
        with patch.dict(os.environ, {"APP_ENV": "development"}):
            with patch("main.generate_pdf_summary", return_value="Local Multipart OK"):
                local_res = self.client.post(
                    "/summarize-pdf",
                    files={"file": ("local.pdf", self.valid_pdf, "application/pdf")},
                )
        self.assertEqual(local_res.status_code, 200)
        self.assertEqual(local_res.json()["summary"], "Local Multipart OK")

    def test_21_rag_indexing_and_all_pdf_endpoints_work_with_storage_pdfs(self) -> None:
        store_dir = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        store = ChromaVectorStore(persist_directory=store_dir.name)
        embedder = FakeEmbeddingService()

        def fake_answer(question, retrieved_chunks, history=None):
            return {"grounded": True, "answer": f"Grounded from Page {retrieved_chunks[0]['page_number']}"}

        test_rag = RagService(
            vector_store=store,
            embedding_service=embedder,
            answer_generator=fake_answer,
            min_similarity=0.35,
            min_top_similarity=0.35,
            score_margin=0.25,
        )

        storage_pdf = _make_pdf_bytes("CPU scheduling round robin queues manage OS processes.")
        token = self._issue_jwt(_USER_A)

        def handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(200, content=storage_pdf)

        try:
            with patch.dict(os.environ, self._prod_env()):
                with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                    with self._patch_mock_storage(handler):
                        with patch.object(main, "rag_service", test_rag):
                            # RAG index via storage_path
                            idx_res = self.client.post(
                                "/rag/documents/index",
                                data={
                                    "document_id": "doc_storage_rag",
                                    "storage_path": f"{_USER_A}/doc_storage_rag.pdf",
                                },
                                headers={"Authorization": f"Bearer {token}"},
                            )
                            self.assertEqual(idx_res.status_code, 200)
                            self.assertEqual(idx_res.json()["filename"], "doc_storage_rag.pdf")
                            self.assertEqual(idx_res.json()["status"], "indexed")

                            # Verify RAG ask works for _USER_A cleanly
                            ask_res = self.client.post(
                                "/rag/ask",
                                json={"document_id": "doc_storage_rag", "question": "Explain CPU scheduling"},
                                headers={"Authorization": f"Bearer {token}"},
                            )
                            self.assertEqual(ask_res.status_code, 200)
                            self.assertTrue(ask_res.json()["grounded"])
                            self.assertEqual(ask_res.json()["sources"][0]["page_number"], 1)

                            # Chat, Quiz, Flashcards, and Study Companion accept storage_path cleanly
                            with patch("main.answer_pdf_question", return_value="Chat OK"):
                                c_res = self.client.post(
                                    "/chat-pdf",
                                    data={"storage_path": f"{_USER_A}/doc_storage_rag.pdf", "question": "What?"},
                                    headers={"Authorization": f"Bearer {token}"},
                                )
                            self.assertEqual(c_res.status_code, 200)
                            self.assertEqual(c_res.json()["filename"], "doc_storage_rag.pdf")

                            with patch(
                                "main.generate_pdf_quiz",
                                return_value=[{"id": "q1", "question": "Q?", "options": ["1", "2", "3", "4"], "correct_index": 0, "explanation": "E"}],
                            ):
                                q_res = self.client.post(
                                    "/quiz-pdf",
                                    data={
                                        "document_id": "doc_storage_rag",
                                        "storage_path": f"{_USER_A}/doc_storage_rag.pdf",
                                        "num_questions": "1",
                                    },
                                    headers={"Authorization": f"Bearer {token}"},
                                )
                            self.assertEqual(q_res.status_code, 200)
                            self.assertEqual(q_res.json()["filename"], "doc_storage_rag.pdf")

                            with patch(
                                "main.generate_pdf_flashcards",
                                return_value=[{"id": "fc1", "front": "F", "back": "B"}],
                            ):
                                f_res = self.client.post(
                                    "/flashcards-pdf",
                                    data={
                                        "document_id": "doc_storage_rag",
                                        "storage_path": f"{_USER_A}/doc_storage_rag.pdf",
                                        "count": "1",
                                    },
                                    headers={"Authorization": f"Bearer {token}"},
                                )
                            self.assertEqual(f_res.status_code, 200)

                            with patch(
                                "main.generate_study_companion",
                                return_value=main.generate_study_companion.__globals__["StudyCompanionOutput"](
                                    summary=main.StudyCompanionSummary(
                                        title="OS Notes",
                                        overview="Overview",
                                        introduction="Intro",
                                    ),
                                    topics=[],
                                ),
                            ):
                                sc_res = self.client.post(
                                    "/study-companion",
                                    data={
                                        "document_id": "doc_storage_rag",
                                        "storage_path": f"{_USER_A}/doc_storage_rag.pdf",
                                    },
                                    headers={"Authorization": f"Bearer {token}"},
                                )
                            self.assertEqual(sc_res.status_code, 200)
                            self.assertEqual(sc_res.json()["document"]["name"], "doc_storage_rag.pdf")
        finally:
            store.close()
            store_dir.cleanup()

    def test_22_spilled_temp_files_cleaned_up_after_stream_failure(self) -> None:
        token = self._issue_jwt(_USER_A)
        isolated_tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        # Chunk size > _SPOOL_MEMORY_LIMIT_BYTES (2 MB) forces SpooledTemporaryFile onto disk before drop
        large_prefix_chunks = [
            b"%PDF-1.4 " + (b"B" * (2 * 1024 * 1024 + 512)),
            b"remaining bytes never delivered",
        ]

        def failing_large_handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(
                200,
                stream=_FixedAsyncStream(large_prefix_chunks, fail_after_first=True),
            )

        try:
            with patch.dict(os.environ, self._prod_env()):
                with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                    with patch.object(tempfile, "tempdir", isolated_tmp.name):
                        with self._patch_mock_storage(failing_large_handler):
                            res = self.client.post(
                                "/summarize-pdf",
                                data={"storage_path": f"{_USER_A}/doc_spilled.pdf"},
                                headers={"Authorization": f"Bearer {token}"},
                            )
            self.assertEqual(res.status_code, 502)
            self.assertEqual(os.listdir(isolated_tmp.name), [])
        finally:
            isolated_tmp.cleanup()

    def test_23_filename_preserved_on_rag_index_and_doc_id_validated_on_summarize_chat(self) -> None:
        store_dir = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        store = ChromaVectorStore(persist_directory=store_dir.name)
        embedder = FakeEmbeddingService()
        test_rag = RagService(
            vector_store=store,
            embedding_service=embedder,
            answer_generator=lambda q, c, history=None: {"grounded": True, "answer": "OK"},
        )
        storage_pdf = _make_pdf_bytes("Distributed systems consensus uses Raft or Paxos.")
        token = self._issue_jwt(_USER_A)

        def handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(200, content=storage_pdf)

        try:
            with patch.dict(os.environ, self._prod_env()):
                with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                    with self._patch_mock_storage(handler):
                        with patch.object(main, "rag_service", test_rag):
                            idx_res = self.client.post(
                                "/rag/documents/index",
                                data={
                                    "document_id": "173570001234",
                                    "storage_path": f"{_USER_A}/173570001234.pdf",
                                    "filename": "Distributed_Systems_Lecture.pdf",
                                },
                                headers={"Authorization": f"Bearer {token}"},
                            )
                            self.assertEqual(idx_res.status_code, 200)
                            self.assertEqual(idx_res.json()["filename"], "Distributed_Systems_Lecture.pdf")

                            bad_sum = self.client.post(
                                "/summarize-pdf",
                                data={
                                    "document_id": "expected_doc",
                                    "storage_path": f"{_USER_A}/other_doc.pdf",
                                },
                                headers={"Authorization": f"Bearer {token}"},
                            )
                            self.assertEqual(bad_sum.status_code, 400)

                            bad_chat = self.client.post(
                                "/chat-pdf",
                                data={
                                    "document_id": "expected_doc",
                                    "storage_path": f"{_USER_A}/other_doc.pdf",
                                    "question": "Hello?",
                                },
                                headers={"Authorization": f"Bearer {token}"},
                            )
                            self.assertEqual(bad_chat.status_code, 400)
        finally:
            store.close()
            store_dir.cleanup()


if __name__ == "__main__":
    unittest.main()
