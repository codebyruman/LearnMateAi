from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import json
import math
import os
import tempfile
import threading
import unittest
from unittest.mock import patch

from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient
import httpx
import jwt
import pymupdf

import auth
import main
from storage_service import DownloadedStoragePdf
from rag.embedding_service import EMBEDDING_DIMENSIONS
from rag.ingestion_service import TextChunk
from rag.pgvector_store import PgVectorStore
from rag.retrieval_service import RagService
from rag.vector_store import (
    ChromaVectorStore,
    VectorStoreError,
    create_vector_store,
    resolve_vector_backend,
)
from test_rag import FakeEmbeddingService, _build_pdf_bytes

_SUPABASE_URL = "https://learnmate-pgvector-test.supabase.co"
_ANON_KEY = "test-anon-key-not-secret"
_ISSUER = f"{_SUPABASE_URL}/auth/v1"
_USER_A = "11111111-1111-4111-8111-111111111111"
_USER_B = "22222222-2222-4222-8222-222222222222"


def _cosine_similarity(vec_a: list[float], vec_b: list[float]) -> float:
    dot = sum(a * b for a, b in zip(vec_a, vec_b))
    norm_a = math.sqrt(sum(a * a for a in vec_a)) or 1.0
    norm_b = math.sqrt(sum(b * b for b in vec_b)) or 1.0
    return max(0.0, min(1.0, dot / (norm_a * norm_b)))


def _parse_pgvector(raw_vec: str) -> list[float]:
    return [float(x) for x in raw_vec.strip("[]").split(",") if x]


class FakeSupabasePostgrest:
    """In-memory PostgREST + RLS simulator enforcing Bearer JWT `sub` ownership."""

    def __init__(self, fail_next_replace: bool = False) -> None:
        self._lock = threading.Lock()
        self.documents: dict[tuple[str, str], dict] = {}
        self.chunks: dict[tuple[str, str], list[dict]] = {}
        self.seen_requests: list[tuple[str, str, dict]] = []
        self.fail_next_replace = fail_next_replace

    def _caller_from_headers(self, headers: httpx.Headers) -> str | None:
        if headers.get("apikey") != _ANON_KEY:
            return None
        auth_header = headers.get("authorization", "")
        if not auth_header.startswith("Bearer "):
            return None
        token = auth_header[len("Bearer ") :].strip()
        try:
            claims = jwt.decode(token, options={"verify_signature": False})
        except jwt.PyJWTError:
            return None
        return claims.get("sub")

    def handle(self, request: httpx.Request) -> httpx.Response:
        user_id = self._caller_from_headers(request.headers)
        if not user_id:
            return httpx.Response(401, json={"message": "Unauthorized"})

        path = request.url.path
        self.seen_requests.append((request.method, path, dict(request.headers)))

        if path == "/rest/v1/documents" and request.method == "GET":
            doc_param = request.url.params.get("id", "")
            doc_id = doc_param[3:] if doc_param.startswith("eq.") else doc_param
            with self._lock:
                doc = self.documents.get((user_id, doc_id))
                return httpx.Response(200, json=[doc] if doc else [])

        if path == "/rest/v1/rpc/replace_document_chunks" and request.method == "POST":
            body = json.loads(request.content.decode("utf-8"))
            with self._lock:
                if self.fail_next_replace:
                    self.fail_next_replace = False
                    return httpx.Response(500, json={"message": "Simulated Postgres transaction failure"})

                doc_id = body["p_document_id"]
                rows = []
                for item in body["p_chunks"]:
                    rows.append(
                        {
                            "chunk_uid": item["chunk_uid"],
                            "document_id": doc_id,
                            "page_number": item["page_number"],
                            "page_end": item["page_end"],
                            "chunk_index": item["chunk_index"],
                            "char_count": item["char_count"],
                            "content": item["content"],
                            "embedding": _parse_pgvector(item["embedding"]),
                        }
                    )

                self.chunks[(user_id, doc_id)] = rows
                self.documents[(user_id, doc_id)] = {
                    "id": doc_id,
                    "title": body["p_filename"],
                    "storage_path": body["p_storage_path"],
                    "content_hash": body["p_content_hash"],
                    "total_pages": body["p_total_pages"],
                    "chunk_count": len(rows),
                    "embedding_model": body["p_embedding_model"],
                    "embedding_dimensions": body["p_embedding_dimensions"],
                    "indexed_at": "2027-01-01T15:00:00Z",
                }
                return httpx.Response(200, json=len(rows))

        if path == "/rest/v1/rpc/match_document_chunks" and request.method == "POST":
            body = json.loads(request.content.decode("utf-8"))
            doc_id = body["p_document_id"]
            q_vec = _parse_pgvector(body["p_query_embedding"])
            limit = int(body.get("p_match_count", 5))

            with self._lock:
                stored = list(self.chunks.get((user_id, doc_id), []))

            scored = []
            for row in stored:
                sim = _cosine_similarity(row["embedding"], q_vec)
                scored.append(
                    {
                        "document_id": row["document_id"],
                        "page_number": row["page_number"],
                        "page_end": row["page_end"],
                        "chunk_index": row["chunk_index"],
                        "content": row["content"],
                        "similarity": sim,
                    }
                )
            scored.sort(key=lambda r: r["similarity"], reverse=True)
            return httpx.Response(200, json=scored[:limit])

        if path == "/rest/v1/document_chunks" and request.method == "GET":
            doc_param = request.url.params.get("document_id", "")
            doc_id = doc_param[3:] if doc_param.startswith("eq.") else doc_param
            range_header = request.headers.get("range", "0-999")
            start_s, end_s = range_header.split("-", 1)
            start, end = int(start_s), int(end_s)

            with self._lock:
                all_rows = sorted(
                    self.chunks.get((user_id, doc_id), []),
                    key=lambda r: r["chunk_index"],
                )

            total = len(all_rows)
            if total == 0:
                return httpx.Response(200, json=[], headers={"content-range": "*/0"})
            if start >= total:
                return httpx.Response(416, json={"message": "Range Not Satisfiable"})

            sliced = [
                {
                    "document_id": r["document_id"],
                    "page_number": r["page_number"],
                    "page_end": r["page_end"],
                    "chunk_index": r["chunk_index"],
                    "content": r["content"],
                }
                for r in all_rows[start : end + 1]
            ]
            actual_end = start + len(sliced) - 1
            return httpx.Response(
                206 if total > len(sliced) else 200,
                json=sliced,
                headers={"content-range": f"{start}-{actual_end}/{total}"},
            )

        if path == "/rest/v1/rpc/delete_document_chunks" and request.method == "POST":
            body = json.loads(request.content.decode("utf-8"))
            doc_id = body["p_document_id"]
            with self._lock:
                removed = len(self.chunks.pop((user_id, doc_id), []))
                doc = self.documents.get((user_id, doc_id))
                if doc:
                    doc["content_hash"] = None
                    doc["chunk_count"] = 0
                    doc["embedding_model"] = None
                    doc["embedding_dimensions"] = None
                    doc["indexed_at"] = None
            return httpx.Response(200, json=removed)

        return httpx.Response(404, json={"message": f"Unhandled mock route: {path}"})


def _make_chunks(doc_id: str, user_id: str, count: int, prefix: str = "chunk") -> tuple[list[TextChunk], list[list[float]]]:
    chunks = []
    vectors = []
    for idx in range(count):
        vec = [0.0] * EMBEDDING_DIMENSIONS
        vec[idx % EMBEDDING_DIMENSIONS] = 1.0
        chunks.append(
            TextChunk(
                chunk_id=f"{user_id}:{doc_id}:{prefix}:{idx:05d}",
                document_id=doc_id,
                user_id=user_id,
                filename=f"{doc_id}.pdf",
                content_hash=f"{prefix}_hash_1234",
                page_number=(idx // 3) + 1,
                page_end=(idx // 3) + 1,
                chunk_index=idx,
                text=f"{prefix} text body for item {idx}",
                char_count=len(f"{prefix} text body for item {idx}"),
            )
        )
        vectors.append(vec)
    return chunks, vectors


class PgVectorStoreTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.ec_priv = ec.generate_private_key(ec.SECP256R1())
        cls.ec_jwk = json.loads(jwt.algorithms.ECAlgorithm.to_jwk(cls.ec_priv.public_key()))
        cls.ec_jwk["kid"] = "pgvec-ec-1"
        cls.ec_jwk["use"] = "sig"
        cls.ec_jwk["alg"] = "ES256"

    def setUp(self) -> None:
        auth.clear_jwks_cache()
        self.client = TestClient(main.app)

        async def _allow_rl(bucket: str):
            return (True, 10, 0)

        self._rl_patcher = patch("rate_limit.consume_user_rate_limit", side_effect=_allow_rl)
        self._rl_patcher.start()

    def tearDown(self) -> None:
        self._rl_patcher.stop()
        auth.clear_jwks_cache()

    def _issue_jwt(self, user_id: str = _USER_A) -> str:
        now = datetime.now(timezone.utc)
        return jwt.encode(
            {
                "sub": user_id,
                "iss": _ISSUER,
                "aud": "authenticated",
                "iat": int(now.timestamp()),
                "exp": int((now + timedelta(minutes=10)).timestamp()),
            },
            self.ec_priv,
            algorithm="ES256",
            headers={"kid": "pgvec-ec-1"},
        )

    def _patch_httpx(self, handler):
        real_client = httpx.Client

        def factory(*args, **kwargs):
            kwargs["transport"] = httpx.MockTransport(handler)
            return real_client(*args, **kwargs)

        return patch("rag.pgvector_store.httpx.Client", side_effect=factory)

    def test_1_to_5_insert_replace_search_filter_and_jwt_forwarding(self) -> None:
        fake_db = FakeSupabasePostgrest()
        store = PgVectorStore(supabase_url=_SUPABASE_URL, supabase_anon_key=_ANON_KEY)
        token_a = self._issue_jwt(_USER_A)

        chunks_v1, vecs_v1 = _make_chunks("doc_os", _USER_A, 3, prefix="v1")
        chunks_v2, vecs_v2 = _make_chunks("doc_os", _USER_A, 2, prefix="v2")
        other_chunks, other_vecs = _make_chunks("doc_bio", _USER_A, 1, prefix="bio")

        tok_reset = auth._request_user_jwt.set(token_a)
        try:
            with self._patch_httpx(fake_db.handle):
                self.assertEqual(store.replace_document_chunks(chunks_v1, vecs_v1, 2), 3)
                self.assertEqual(store.replace_document_chunks(other_chunks, other_vecs, 1), 1)
                status_v1 = store.get_document_status("doc_os", _USER_A)
                self.assertTrue(status_v1["indexed"])
                self.assertEqual(status_v1["chunk_count"], 3)

                # Atomic re-index replaces old v1 chunks with v2 chunks cleanly
                self.assertEqual(store.replace_document_chunks(chunks_v2, vecs_v2, 2), 2)
                status_v2 = store.get_document_status("doc_os", _USER_A)
                self.assertEqual(status_v2["chunk_count"], 2)
                self.assertEqual(status_v2["content_hash"], "v2_hash_1234")

                hits = store.query_chunks("doc_os", _USER_A, vecs_v2[1], top_k=5)
                self.assertEqual(len(hits), 2)
                self.assertEqual(hits[0]["chunk_index"], 1)
                self.assertEqual(hits[0]["document_id"], "doc_os")
                self.assertIn("v2 text body", hits[0]["text"])
        finally:
            auth._request_user_jwt.reset(tok_reset)

        # Verify every outbound header carried user JWT and anon key (no service role!)
        self.assertTrue(fake_db.seen_requests)
        for _, _, headers in fake_db.seen_requests:
            self.assertEqual(headers.get("authorization"), f"Bearer {token_a}")
            self.assertEqual(headers.get("apikey"), _ANON_KEY)

    def test_6_7_8_9_10_11_12_errors_missing_jwt_config_timeouts_and_delete(self) -> None:
        store = PgVectorStore(supabase_url=_SUPABASE_URL, supabase_anon_key=_ANON_KEY)

        # 6. Missing request JWT
        auth._request_user_jwt.set(None)
        with self.assertRaises(VectorStoreError):
            store.get_document_status("doc_1", _USER_A)

        # 7. Missing Supabase config fails fast
        with patch.dict(os.environ, {"SUPABASE_URL": "", "SUPABASE_ANON_KEY": ""}):
            with self.assertRaises(VectorStoreError):
                PgVectorStore()

        token = self._issue_jwt(_USER_A)
        tok_reset = auth._request_user_jwt.set(token)
        try:
            # 8. HTTP 401 and 403
            for code in (401, 403):
                with self._patch_httpx(lambda req, c=code: httpx.Response(c, json={"message": "Denied"})):
                    with self.assertRaises(VectorStoreError):
                        store.get_document_status("doc_1", _USER_A)

            # 9. Database timeout
            def timeout_handler(req):
                raise httpx.ReadTimeout("DB read timeout")

            with self._patch_httpx(timeout_handler):
                with self.assertRaises(VectorStoreError):
                    store.query_chunks("doc_1", _USER_A, [0.1] * EMBEDDING_DIMENSIONS)

            # 10. Malformed RPC response
            with self._patch_httpx(lambda req: httpx.Response(200, text="not-json")):
                with self.assertRaises(VectorStoreError):
                    store.query_chunks("doc_1", _USER_A, [0.1] * EMBEDDING_DIMENSIONS)

            with self._patch_httpx(lambda req: httpx.Response(200, json={"unexpected": "dict"})):
                with self.assertRaises(VectorStoreError):
                    store.query_chunks("doc_1", _USER_A, [0.1] * EMBEDDING_DIMENSIONS)

            # 11. Empty search results
            with self._patch_httpx(lambda req: httpx.Response(200, json=[])):
                self.assertEqual(store.query_chunks("doc_1", _USER_A, [0.1] * EMBEDDING_DIMENSIONS), [])

            # 12. Delete removes chunks & clears index status
            fake_db = FakeSupabasePostgrest()
            chunks, vecs = _make_chunks("doc_del", _USER_A, 3)
            with self._patch_httpx(fake_db.handle):
                store.replace_document_chunks(chunks, vecs, 1)
                self.assertEqual(store.delete_document("doc_del", _USER_A), 3)
                self.assertFalse(store.get_document_status("doc_del", _USER_A)["indexed"])
                self.assertEqual(store.delete_document("doc_del", _USER_A), 0)
        finally:
            auth._request_user_jwt.reset(tok_reset)

    def test_13_14_15_16_pagination_over_1000_chunks_ordering_dedup_and_416(self) -> None:
        fake_db = FakeSupabasePostgrest()
        store = PgVectorStore(supabase_url=_SUPABASE_URL, supabase_anon_key=_ANON_KEY, page_size=500)
        token = self._issue_jwt(_USER_A)
        chunks_1250, vecs_1250 = _make_chunks("doc_big", _USER_A, 1250, prefix="big")

        tok_reset = auth._request_user_jwt.set(token)
        try:
            with self._patch_httpx(fake_db.handle):
                self.assertEqual(store.replace_document_chunks(chunks_1250, vecs_1250, 420), 1250)
                fetched = store.get_document_chunks("doc_big", _USER_A)
                self.assertEqual(len(fetched), 1250)
                self.assertEqual([c["chunk_index"] for c in fetched], list(range(1250)))

            # Verify exact boundary multiple (1000 rows, page_size=500, no Content-Range -> 416 terminates)
            def overlapping_no_range_handler(req: httpx.Request) -> httpx.Response:
                r = req.headers.get("range", "0-499")
                if r == "0-499":
                    return httpx.Response(
                        206,
                        json=[
                            {"document_id": "doc_b", "page_number": 1, "page_end": 1, "chunk_index": i, "content": f"t{i}"}
                            for i in range(500)
                        ],
                    )
                if r == "500-999":
                    # Inject an overlapping duplicate index 499 cleanly deduplicated
                    return httpx.Response(
                        206,
                        json=[
                            {"document_id": "doc_b", "page_number": 1, "page_end": 1, "chunk_index": i, "content": f"t{i}"}
                            for i in range(499, 1000)
                        ],
                    )
                return httpx.Response(416, json={"message": "Range Not Satisfiable"})

            with self._patch_httpx(overlapping_no_range_handler):
                deduped = store.get_document_chunks("doc_b", _USER_A)
                self.assertEqual(len(deduped), 1000)
                self.assertEqual([c["chunk_index"] for c in deduped], list(range(1000)))
        finally:
            auth._request_user_jwt.reset(tok_reset)

    def test_17_failed_atomic_replacement_preserves_prior_chunks(self) -> None:
        fake_db = FakeSupabasePostgrest()
        store = PgVectorStore(supabase_url=_SUPABASE_URL, supabase_anon_key=_ANON_KEY)
        token = self._issue_jwt(_USER_A)
        chunks_v1, vecs_v1 = _make_chunks("doc_atomic", _USER_A, 2, prefix="orig")
        chunks_v2, vecs_v2 = _make_chunks("doc_atomic", _USER_A, 2, prefix="new")

        tok_reset = auth._request_user_jwt.set(token)
        try:
            with self._patch_httpx(fake_db.handle):
                store.replace_document_chunks(chunks_v1, vecs_v1, 1)
                fake_db.fail_next_replace = True
                with self.assertRaises(VectorStoreError):
                    store.replace_document_chunks(chunks_v2, vecs_v2, 1)

                remaining = store.get_document_chunks("doc_atomic", _USER_A)
                self.assertEqual(len(remaining), 2)
                self.assertIn("orig text body", remaining[0]["text"])
        finally:
            auth._request_user_jwt.reset(tok_reset)

    def test_18_concurrent_request_isolation_through_rag_endpoints(self) -> None:
        fake_db = FakeSupabasePostgrest()
        embedder = FakeEmbeddingService()
        pg_store = PgVectorStore(supabase_url=_SUPABASE_URL, supabase_anon_key=_ANON_KEY)
        rag = RagService(
            vector_store=pg_store,
            embedding_service=embedder,
            answer_generator=lambda question, retrieved_chunks, history=None: {
                "grounded": True,
                "answer": f"From Page {retrieved_chunks[0]['page_number']}",
            },
        )

        pdf_a = _build_pdf_bytes(["CPU scheduling round robin queue process."])
        pdf_b = _build_pdf_bytes(["Mitochondria cellular respiration glycolysis ATP."])
        tok_a = self._issue_jwt(_USER_A)
        tok_b = self._issue_jwt(_USER_B)

        env = {
            "APP_ENV": "production",
            "VECTOR_BACKEND": "pgvector",
            "SUPABASE_URL": _SUPABASE_URL,
            "SUPABASE_ANON_KEY": _ANON_KEY,
        }
        with patch.dict(os.environ, env):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_httpx(fake_db.handle):
                    with patch.object(main, "rag_service", rag):
                        # Index identical document_id simultaneously for User A and User B!
                        def index_for(who_tok: str, pdf_bytes: bytes):
                            local_client = TestClient(main.app)
                            return local_client.post(
                                "/rag/documents/index",
                                files={"file": ("shared_name.pdf", pdf_bytes, "application/pdf")},
                                data={"document_id": "shared_doc_id"},
                                headers={"Authorization": f"Bearer {who_tok}"},
                            )

                        with ThreadPoolExecutor(max_workers=2) as pool:
                            fut_a = pool.submit(index_for, tok_a, pdf_a)
                            fut_b = pool.submit(index_for, tok_b, pdf_b)
                            res_a, res_b = fut_a.result(), fut_b.result()

                        self.assertEqual(res_a.status_code, 200)
                        self.assertEqual(res_b.status_code, 200)

                        # User A asks about mitochondria (only in User B's doc) -> must get grounded=False!
                        cross = self.client.post(
                            "/rag/ask",
                            json={"document_id": "shared_doc_id", "question": "Explain mitochondria ATP glycolysis"},
                            headers={"Authorization": f"Bearer {tok_a}"},
                        )
                        self.assertEqual(cross.status_code, 200)
                        self.assertFalse(cross.json()["grounded"])
                        self.assertEqual(cross.json()["sources"], [])

                        # User B gets grounded=True on mitochondria!
                        own_b = self.client.post(
                            "/rag/ask",
                            json={"document_id": "shared_doc_id", "question": "Explain mitochondria ATP glycolysis"},
                            headers={"Authorization": f"Bearer {tok_b}"},
                        )
                        self.assertEqual(own_b.status_code, 200)
                        self.assertTrue(own_b.json()["grounded"])

    def test_19_20_21_backend_selection_and_prod_safety(self) -> None:
        # 20. Local dev defaults to chroma; explicit pgvector selects PgVectorStore
        with patch.dict(os.environ, {"APP_ENV": "development", "VECTOR_BACKEND": "", "VERCEL": "", "VERCEL_ENV": ""}):
            self.assertEqual(resolve_vector_backend(), "chroma")

        with patch.dict(
            os.environ,
            {
                "APP_ENV": "development",
                "VECTOR_BACKEND": "pgvector",
                "SUPABASE_URL": _SUPABASE_URL,
                "SUPABASE_ANON_KEY": _ANON_KEY,
            },
        ):
            self.assertIsInstance(create_vector_store(), PgVectorStore)

        # 19. Production & Vercel Preview select pgvector automatically
        for env in (
            {"APP_ENV": "production", "VECTOR_BACKEND": "", "SUPABASE_URL": _SUPABASE_URL, "SUPABASE_ANON_KEY": _ANON_KEY},
            {"APP_ENV": "development", "VERCEL_ENV": "preview", "VECTOR_BACKEND": "", "SUPABASE_URL": _SUPABASE_URL, "SUPABASE_ANON_KEY": _ANON_KEY},
            {"APP_ENV": "development", "VERCEL_ENV": "production", "VECTOR_BACKEND": "", "SUPABASE_URL": _SUPABASE_URL, "SUPABASE_ANON_KEY": _ANON_KEY},
        ):
            with patch.dict(os.environ, env):
                self.assertEqual(resolve_vector_backend(), "pgvector")
                self.assertIsInstance(create_vector_store(), PgVectorStore)

        # 21. Production prohibits ChromaDB and fails safely if pgvector config is missing
        with patch.dict(os.environ, {"APP_ENV": "production", "VECTOR_BACKEND": "chroma"}):
            with self.assertRaises(VectorStoreError):
                create_vector_store()

        with patch.dict(os.environ, {"APP_ENV": "production", "VECTOR_BACKEND": "", "SUPABASE_URL": "", "SUPABASE_ANON_KEY": ""}):
            with self.assertRaises(VectorStoreError):
                create_vector_store()

        with patch.dict(os.environ, {"APP_ENV": "development", "VECTOR_BACKEND": "unknown_db"}):
            with self.assertRaises(VectorStoreError):
                create_vector_store()

    def test_parity_chromadb_vs_pgvector_equivalent_results(self) -> None:
        fake_db = FakeSupabasePostgrest()
        temp_dir = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        chroma_store = ChromaVectorStore(persist_directory=temp_dir.name)
        pg_store = PgVectorStore(supabase_url=_SUPABASE_URL, supabase_anon_key=_ANON_KEY)
        embedder = FakeEmbeddingService()

        def answer_gen(question, retrieved_chunks, history=None):
            top = retrieved_chunks[0]
            return {"grounded": True, "answer": f"P{top['page_number']}: {top['text'][:40]}"}

        rag_chroma = RagService(vector_store=chroma_store, embedding_service=embedder, answer_generator=answer_gen)
        rag_pg = RagService(vector_store=pg_store, embedding_service=embedder, answer_generator=answer_gen)

        pdf = _build_pdf_bytes(
            [
                "Page 1 covers CPU scheduling round robin process thread.",
                "Page 2 covers mitochondria ATP cellular respiration glycolysis.",
            ]
        )
        token = self._issue_jwt(_USER_A)
        tok_reset = auth._request_user_jwt.set(token)
        try:
            with self._patch_httpx(fake_db.handle):
                res_c = rag_chroma.index_document(pdf, "study.pdf", "doc_parity", user_id=_USER_A)
                res_p = rag_pg.index_document(pdf, "study.pdf", "doc_parity", user_id=_USER_A)
                self.assertEqual(res_c.chunk_count, res_p.chunk_count)
                self.assertEqual(res_c.content_hash, res_p.content_hash)

                # Ask relevant question
                ask_c = rag_chroma.ask_document("doc_parity", "Explain CPU scheduling process", user_id=_USER_A)
                ask_p = rag_pg.ask_document("doc_parity", "Explain CPU scheduling process", user_id=_USER_A)
                self.assertEqual(ask_c.grounded, ask_p.grounded)
                self.assertEqual([s.page_number for s in ask_c.sources], [s.page_number for s in ask_p.sources])
                self.assertAlmostEqual(ask_c.sources[0].similarity, ask_p.sources[0].similarity, places=3)

                # Ask irrelevant question
                off_c = rag_chroma.ask_document("doc_parity", "Chocolate cake baking recipe", user_id=_USER_A)
                off_p = rag_pg.ask_document("doc_parity", "Chocolate cake baking recipe", user_id=_USER_A)
                self.assertFalse(off_c.grounded)
                self.assertFalse(off_p.grounded)
                self.assertEqual(off_c.sources, off_p.sources)

                # Compare get_document_chunks ordering and text
                chunks_c = chroma_store.get_document_chunks("doc_parity", _USER_A)
                chunks_p = pg_store.get_document_chunks("doc_parity", _USER_A)
                self.assertEqual(chunks_c, chunks_p)

                # Delete parity
                del_c = rag_chroma.delete_document("doc_parity", _USER_A)
                del_p = rag_pg.delete_document("doc_parity", _USER_A)
                self.assertEqual(del_c.deleted_chunks, del_p.deleted_chunks)
                self.assertFalse(chroma_store.get_document_status("doc_parity", _USER_A)["indexed"])
                self.assertFalse(pg_store.get_document_status("doc_parity", _USER_A)["indexed"])
        finally:
            auth._request_user_jwt.reset(tok_reset)
            chroma_store.close()
            temp_dir.cleanup()

    def test_audit2_pagination_boundary_counts(self) -> None:
        fake_db = FakeSupabasePostgrest()
        store = PgVectorStore(supabase_url=_SUPABASE_URL, supabase_anon_key=_ANON_KEY)
        token = self._issue_jwt(_USER_A)
        tok_reset = auth._request_user_jwt.set(token)
        try:
            with self._patch_httpx(fake_db.handle):
                for count in (0, 1, 999, 1000, 1001, 1500, 2000, 2001):
                    doc_id = f"doc_page_{count}"
                    if count == 0:
                        fake_db.chunks[(_USER_A, doc_id)] = []
                    else:
                        chunks, vecs = _make_chunks(doc_id, _USER_A, count, prefix=f"p{count}")
                        store.replace_document_chunks(chunks, vecs, max(1, count // 3))

                    retrieved = store.get_document_chunks(doc_id, _USER_A)
                    self.assertEqual(len(retrieved), count)
                    self.assertEqual([c["chunk_index"] for c in retrieved], list(range(count)))
        finally:
            auth._request_user_jwt.reset(tok_reset)

    def test_audit2_pagination_edge_cases_416_empty_final_page_and_count_change(self) -> None:
        store = PgVectorStore(
            supabase_url=_SUPABASE_URL,
            supabase_anon_key=_ANON_KEY,
            page_size=2,
        )
        token = self._issue_jwt(_USER_A)
        tok_reset = auth._request_user_jwt.set(token)
        try:
            # 1. Exact boundary followed by empty page when Content-Range total is wildcard
            call_count = 0

            def empty_final_handler(request: httpx.Request) -> httpx.Response:
                nonlocal call_count
                call_count += 1
                if call_count == 1:
                    return httpx.Response(
                        200,
                        json=[
                            {"document_id": "doc_e", "page_number": 1, "page_end": 1, "chunk_index": 0, "content": "a"},
                            {"document_id": "doc_e", "page_number": 1, "page_end": 1, "chunk_index": 1, "content": "b"},
                        ],
                        headers={"content-range": "0-1/*"},
                    )
                return httpx.Response(200, json=[], headers={"content-range": "*/2"})

            with self._patch_httpx(empty_final_handler):
                rows = store.get_document_chunks("doc_e", _USER_A)
                self.assertEqual([r["chunk_index"] for r in rows], [0, 1])

            # 2. Unexpected 416 when earlier Content-Range promised 4 rows
            page_calls = 0

            def unexpected_416_handler(request: httpx.Request) -> httpx.Response:
                nonlocal page_calls
                page_calls += 1
                if page_calls == 1:
                    return httpx.Response(
                        200,
                        json=[
                            {"document_id": "doc_u", "page_number": 1, "page_end": 1, "chunk_index": 0, "content": "a"},
                            {"document_id": "doc_u", "page_number": 1, "page_end": 1, "chunk_index": 1, "content": "b"},
                        ],
                        headers={"content-range": "0-1/4"},
                    )
                return httpx.Response(416, json={"message": "Range Not Satisfiable"})

            with self._patch_httpx(unexpected_416_handler):
                with self.assertRaises(VectorStoreError):
                    store.get_document_chunks("doc_u", _USER_A)

            # 3. Total count changing mid-pagination raises instead of returning skewed snapshot
            drift_calls = 0

            def changing_total_handler(request: httpx.Request) -> httpx.Response:
                nonlocal drift_calls
                drift_calls += 1
                if drift_calls == 1:
                    return httpx.Response(
                        200,
                        json=[
                            {"document_id": "doc_d", "page_number": 1, "page_end": 1, "chunk_index": 0, "content": "a"},
                            {"document_id": "doc_d", "page_number": 1, "page_end": 1, "chunk_index": 1, "content": "b"},
                        ],
                        headers={"content-range": "0-1/4"},
                    )
                return httpx.Response(
                    200,
                    json=[
                        {"document_id": "doc_d", "page_number": 2, "page_end": 2, "chunk_index": 2, "content": "c"},
                        {"document_id": "doc_d", "page_number": 2, "page_end": 2, "chunk_index": 3, "content": "d"},
                    ],
                    headers={"content-range": "2-3/6"},
                )

            with self._patch_httpx(changing_total_handler):
                with self.assertRaises(VectorStoreError):
                    store.get_document_chunks("doc_d", _USER_A)
        finally:
            auth._request_user_jwt.reset(tok_reset)

    def test_audit3_request_scoped_storage_path_isolation_across_requests_and_errors(self) -> None:
        fake_db = FakeSupabasePostgrest()
        pg_store = PgVectorStore(supabase_url=_SUPABASE_URL, supabase_anon_key=_ANON_KEY)
        rag = RagService(vector_store=pg_store, embedding_service=FakeEmbeddingService())
        pdf_storage = _build_pdf_bytes(["Storage uploaded page one."])
        pdf_local = _build_pdf_bytes(["Local multipart upload page one."])
        tok_a = self._issue_jwt(_USER_A)
        storage_path_a = f"{_USER_A}/doc_storage.pdf"

        async def fake_download(*args, **kwargs):
            return DownloadedStoragePdf(
                pdf_bytes=pdf_storage,
                filename="doc_storage.pdf",
                storage_path=storage_path_a,
            )

        env = {
            "APP_ENV": "production",
            "SUPABASE_URL": _SUPABASE_URL,
            "SUPABASE_ANON_KEY": _ANON_KEY,
            "GEMINI_API_KEY": "",
        }
        with patch.dict(os.environ, env):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_httpx(fake_db.handle):
                    with patch.object(main, "rag_service", rag), patch.object(
                        main, "download_user_pdf", side_effect=fake_download
                    ):
                        # 1. Storage request sets request-scoped storage_path
                        res1 = self.client.post(
                            "/rag/documents/index",
                            data={"document_id": "doc_storage", "storage_path": storage_path_a},
                            headers={"Authorization": f"Bearer {tok_a}"},
                        )
                        self.assertEqual(res1.status_code, 200)
                        self.assertEqual(
                            fake_db.documents[(_USER_A, "doc_storage")]["storage_path"],
                            storage_path_a,
                        )
                        self.assertIsNone(auth.get_current_request_storage_path())
                        self.assertIsNone(auth.get_current_request_jwt())

                        # 2. Subsequent local multipart upload on same worker must NOT inherit prior storage_path
                        seen_ctx_paths: list[str | None] = []
                        orig_replace = pg_store.replace_document_chunks

                        def spy_replace(*args, **kwargs):
                            seen_ctx_paths.append(auth.get_current_request_storage_path())
                            return orig_replace(*args, **kwargs)

                        with patch.object(pg_store, "replace_document_chunks", side_effect=spy_replace):
                            res2 = self.client.post(
                                "/rag/documents/index",
                                files={"file": ("local.pdf", pdf_local, "application/pdf")},
                                data={"document_id": "doc_local"},
                                headers={"Authorization": f"Bearer {tok_a}"},
                            )
                        self.assertEqual(res2.status_code, 200)
                        self.assertEqual(seen_ctx_paths, [None])
                        self.assertEqual(
                            fake_db.documents[(_USER_A, "doc_local")]["storage_path"],
                            f"{_USER_A}/doc_local.pdf",
                        )
                        self.assertIsNone(auth.get_current_request_storage_path())

                        # 3. Exception after Storage path assignment still resets both ContextVars
                        with patch.object(rag, "index_document", side_effect=RuntimeError("boom")):
                            res3 = self.client.post(
                                "/rag/documents/index",
                                data={"document_id": "doc_err", "storage_path": storage_path_a},
                                headers={"Authorization": f"Bearer {tok_a}"},
                            )
                            self.assertEqual(res3.status_code, 502)
                            self.assertIsNone(auth.get_current_request_storage_path())
                            self.assertIsNone(auth.get_current_request_jwt())

    def test_audit5_backend_selection_conflicts_and_lazy_rag_service_refresh(self) -> None:
        with patch.dict(os.environ, {"APP_ENV": "test", "VECTOR_BACKEND": "", "VERCEL": "", "VERCEL_ENV": ""}):
            self.assertEqual(resolve_vector_backend(), "chroma")

        for conflict_env in (
            {"APP_ENV": "development", "VERCEL": "1", "VERCEL_ENV": "", "VECTOR_BACKEND": ""},
            {"APP_ENV": "development", "VERCEL": "1", "VERCEL_ENV": "preview", "VECTOR_BACKEND": ""},
            {"APP_ENV": "test", "VERCEL_ENV": "production", "VECTOR_BACKEND": ""},
        ):
            with patch.dict(os.environ, conflict_env):
                self.assertEqual(resolve_vector_backend(), "pgvector")

        temp_dir = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        rag = RagService(embedding_service=FakeEmbeddingService())
        try:
            with patch.dict(
                os.environ,
                {
                    "APP_ENV": "development",
                    "VECTOR_BACKEND": "",
                    "VERCEL": "",
                    "VERCEL_ENV": "",
                    "CHROMA_PERSIST_DIR": temp_dir.name,
                },
            ):
                dev_store = rag.vector_store
                self.assertIsInstance(dev_store, ChromaVectorStore)

            # Switching to production/preview refreshes away from cached ChromaVectorStore
            with patch.dict(
                os.environ,
                {
                    "APP_ENV": "production",
                    "VECTOR_BACKEND": "",
                    "SUPABASE_URL": _SUPABASE_URL,
                    "SUPABASE_ANON_KEY": _ANON_KEY,
                },
            ):
                prod_store = rag.vector_store
                self.assertIsInstance(prod_store, PgVectorStore)
        finally:
            temp_dir.cleanup()

    def test_synthetic_storage_filename_preserves_existing_document_title(self) -> None:
        fake_db = FakeSupabasePostgrest()
        doc_id = "1254265"
        storage_path = f"{_USER_A}/{doc_id}.pdf"
        # Simulate Flutter Step 3.4 pre-upload row in public.documents (chunk_count=0)
        fake_db.documents[(_USER_A, doc_id)] = {
            "id": doc_id,
            "user_id": _USER_A,
            "title": "ddai_report.pdf",
            "storage_path": storage_path,
            "file_size_bytes": 1024,
            "content_hash": None,
            "total_pages": 0,
            "chunk_count": 0,
            "embedding_model": None,
            "embedding_dimensions": None,
            "indexed_at": None,
        }

        store = PgVectorStore(supabase_url=_SUPABASE_URL, supabase_anon_key=_ANON_KEY)
        rag = RagService(
            vector_store=store,
            embedding_service=FakeEmbeddingService(),
        )
        pdf_doc = pymupdf.open()
        page = pdf_doc.new_page()
        page.insert_text((72, 72), "Distributed AI lecture notes on model inference.")
        pdf_bytes = pdf_doc.tobytes()

        token = self._issue_jwt(_USER_A)
        tok_reset = auth._request_user_jwt.set(token)
        storage_reset = auth._request_storage_path.set(storage_path)
        try:
            with self._patch_httpx(fake_db.handle):
                status = store.get_document_status(doc_id, _USER_A)
                self.assertFalse(status["indexed"])
                self.assertEqual(status["filename"], "ddai_report.pdf")

                # Re-indexing with synthetic storage filename must NOT overwrite title
                res = rag.index_document(
                    pdf_bytes=pdf_bytes,
                    filename=f"{doc_id}.pdf",
                    document_id=doc_id,
                    user_id=_USER_A,
                )
                self.assertEqual(res.filename, "ddai_report.pdf")
                self.assertEqual(fake_db.documents[(_USER_A, doc_id)]["title"], "ddai_report.pdf")
        finally:
            auth._request_storage_path.reset(storage_reset)
            auth._request_user_jwt.reset(tok_reset)


if __name__ == "__main__":
    unittest.main()
