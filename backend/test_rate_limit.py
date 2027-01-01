from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import json
import os
import threading
import unittest
from unittest.mock import patch

from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient
import httpx
import jwt

import auth
import main
import rate_limit
from storage_service import DownloadedStoragePdf

_SUPABASE_URL = "https://learnmate-ratelimit-test.supabase.co"
_ANON_KEY = "test-anon-key-not-secret"
_ISSUER = f"{_SUPABASE_URL}/auth/v1"
_USER_A = "11111111-1111-4111-8111-111111111111"
_USER_B = "22222222-2222-4222-8222-222222222222"


class FakeRateLimitRpc:
    """
    Thread-safe in-memory simulator matching `public.consume_rate_limit`
    semantics in `docs/deployment/002_phase2_rate_limiting.sql`.
    """

    def __init__(self, initial_epoch: int = 1_800_000_000) -> None:
        self._lock = threading.Lock()
        self.now_epoch = initial_epoch
        # Key: (user_id, window_bucket_name, window_start_epoch) -> {count, expires_at}
        self.rows: dict[tuple[str, str, int], dict[str, int]] = {}
        self.seen_requests: list[tuple[dict[str, str], dict]] = []
        self.forced_response: httpx.Response | Exception | None = None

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

    def advance_seconds(self, seconds: int) -> None:
        with self._lock:
            self.now_epoch += seconds

    def _purge_expired_locked(self, user_id: str) -> None:
        expired = [
            key
            for key, val in self.rows.items()
            if key[0] == user_id and val["expires_at"] <= self.now_epoch
        ]
        for key in expired:
            del self.rows[key]

    def handle(self, request: httpx.Request) -> httpx.Response:
        if request.url.path != "/rest/v1/rpc/consume_rate_limit" or request.method != "POST":
            return httpx.Response(404, json={"message": f"Unhandled route: {request.url.path}"})

        if self.forced_response is not None:
            outcome = self.forced_response
            if isinstance(outcome, Exception):
                raise outcome
            return outcome

        user_id = self._caller_from_headers(request.headers)
        if not user_id:
            return httpx.Response(401, json={"message": "Unauthorized"})

        body = json.loads(request.content.decode("utf-8"))
        self.seen_requests.append((dict(request.headers), body))

        bucket = body["p_bucket"]
        max_req = int(body["p_max_requests"])
        win_sec = int(body["p_window_seconds"])
        daily_max = body.get("p_daily_max_requests")
        daily_win = int(body.get("p_daily_window_seconds", 86400))

        with self._lock:
            self._purge_expired_locked(user_id)
            now = self.now_epoch

            burst_key_name = f"{bucket}:w{win_sec}"
            burst_start = (now // win_sec) * win_sec
            burst_exp = burst_start + win_sec
            burst_retry = max(1, burst_exp - now)
            burst_pk = (user_id, burst_key_name, burst_start)
            burst_cur = self.rows.get(burst_pk, {"count": 0, "expires_at": burst_exp})["count"]

            if burst_cur >= max_req:
                return httpx.Response(
                    200,
                    json=[{"allowed": False, "remaining": 0, "retry_after_seconds": burst_retry}],
                )

            daily_pk = None
            daily_exp = 0
            daily_cur = 0
            if daily_max is not None:
                daily_max_int = int(daily_max)
                daily_key_name = f"{bucket}:d{daily_win}"
                daily_start = (now // daily_win) * daily_win
                daily_exp = daily_start + daily_win
                daily_retry = max(1, daily_exp - now)
                daily_pk = (user_id, daily_key_name, daily_start)
                daily_cur = self.rows.get(daily_pk, {"count": 0, "expires_at": daily_exp})["count"]
                if daily_cur >= daily_max_int:
                    return httpx.Response(
                        200,
                        json=[{"allowed": False, "remaining": 0, "retry_after_seconds": daily_retry}],
                    )

            # All checks pass atomically -> persist both increments
            new_burst = burst_cur + 1
            self.rows[burst_pk] = {"count": new_burst, "expires_at": burst_exp}
            remaining = max(0, max_req - new_burst)

            if daily_pk is not None and daily_max is not None:
                new_daily = daily_cur + 1
                self.rows[daily_pk] = {"count": new_daily, "expires_at": daily_exp}
                remaining = min(remaining, max(0, int(daily_max) - new_daily))

            return httpx.Response(
                200,
                json=[{"allowed": True, "remaining": remaining, "retry_after_seconds": 0}],
            )


class RateLimitTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.ec_priv = ec.generate_private_key(ec.SECP256R1())
        cls.ec_jwk = json.loads(jwt.algorithms.ECAlgorithm.to_jwk(cls.ec_priv.public_key()))
        cls.ec_jwk["kid"] = "rl-ec-1"
        cls.ec_jwk["use"] = "sig"
        cls.ec_jwk["alg"] = "ES256"

    def setUp(self) -> None:
        auth.clear_jwks_cache()
        self.client = TestClient(main.app)

    def tearDown(self) -> None:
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
            headers={"kid": "rl-ec-1"},
        )

    def _prod_env(self) -> dict[str, str]:
        # Intentionally omit RATE_LIMIT_ENABLED to prove production fails closed by default.
        return {
            "APP_ENV": "production",
            "RATE_LIMIT_ENABLED": "",
            "SUPABASE_URL": _SUPABASE_URL,
            "SUPABASE_ANON_KEY": _ANON_KEY,
        }

    def _patch_rate_limit_http(self, handler):
        real_async_client = httpx.AsyncClient

        def factory(*args, **kwargs):
            kwargs["transport"] = httpx.MockTransport(handler)
            return real_async_client(*args, **kwargs)

        return patch("rate_limit.httpx.AsyncClient", side_effect=factory)

    def _post_quiz(self, token: str, extra_headers: dict[str, str] | None = None):
        headers = {"Authorization": f"Bearer {token}"}
        if extra_headers:
            headers.update(extra_headers)
        return self.client.post(
            "/quiz-pdf",
            files={"file": ("notes.pdf", b"%PDF-1.4 content", "application/pdf")},
            data={"num_questions": "5", "difficulty": "medium"},
            headers=headers,
        )

    def test_below_at_and_above_limit_plus_window_expiry_and_jwt_headers(self) -> None:
        fake_rpc = FakeRateLimitRpc(initial_epoch=1_800_000_010)
        tok_a = self._issue_jwt(_USER_A)
        limit = rate_limit.RATE_LIMIT_POLICIES["ai_heavy"].max_requests  # 6

        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_rate_limit_http(fake_rpc.handle):
                    with (
                        patch("main.extract_pdf_text", return_value="OS notes"),
                        patch("main.generate_pdf_quiz", return_value=[{"q": "1"}]) as mock_quiz,
                    ):
                        # Requests 1..(limit-1) and exactly at limit all succeed (200)
                        for idx in range(limit):
                            res = self._post_quiz(tok_a)
                            self.assertEqual(res.status_code, 200, f"Request {idx + 1} unexpectedly failed")

                        # Request limit + 1 rejected with 429 + Retry-After, Gemini never invoked
                        blocked = self._post_quiz(tok_a)
                        self.assertEqual(blocked.status_code, 429)
                        retry_after = int(blocked.headers.get("retry-after", "0"))
                        self.assertGreater(retry_after, 0)
                        self.assertIn("limit", blocked.json()["detail"].lower())
                        self.assertNotIn("postgres", blocked.json()["detail"].lower())
                        self.assertNotIn(tok_a, json.dumps(blocked.json()))
                        self.assertEqual(mock_quiz.call_count, limit)

                        # Advancing clock past 300s burst window expires old counter cleanly
                        fake_rpc.advance_seconds(301)
                        res_after = self._post_quiz(tok_a)
                        self.assertEqual(res_after.status_code, 200)
                        self.assertEqual(mock_quiz.call_count, limit + 1)

        # Every RPC request carried caller JWT + anon key (zero service-role header)
        self.assertTrue(fake_rpc.seen_requests)
        for headers, body in fake_rpc.seen_requests:
            self.assertEqual(headers.get("apikey"), _ANON_KEY)
            self.assertEqual(headers.get("authorization"), f"Bearer {tok_a}")
            self.assertNotIn("service_role", json.dumps(headers).lower())
            self.assertEqual(body["p_bucket"], "ai_heavy")
            self.assertEqual(body["p_max_requests"], limit)

    def test_independent_user_quotas_header_spoof_rejection_and_bucket_isolation(self) -> None:
        fake_rpc = FakeRateLimitRpc()
        tok_a = self._issue_jwt(_USER_A)
        tok_b = self._issue_jwt(_USER_B)
        heavy_limit = rate_limit.RATE_LIMIT_POLICIES["ai_heavy"].max_requests  # 6

        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_rate_limit_http(fake_rpc.handle):
                    with (
                        patch("main.extract_pdf_text", return_value="OS notes"),
                        patch("main.generate_pdf_quiz", return_value=[]),
                        patch("main.answer_pdf_question", return_value="Answer"),
                        patch.object(main.rag_service, "get_status", return_value={
                            "document_id": "doc_1",
                            "indexed": False,
                            "chunk_count": 0,
                            "content_hash": None,
                            "total_pages": 0,
                            "compatible": True,
                            "indexed_at": None,
                        }),
                        patch.object(main.rag_service, "delete_document", return_value={
                            "document_id": "doc_1",
                            "deleted": True,
                            "deleted_chunks": 0,
                        }),
                    ):
                        # Exhaust User A on ai_heavy
                        for _ in range(heavy_limit):
                            self.assertEqual(self._post_quiz(tok_a).status_code, 200)
                        self.assertEqual(self._post_quiz(tok_a).status_code, 429)

                        # User A attempting X-User-Id header spoof to bypass or hit User B's quota is rejected (403)
                        spoof_res = self._post_quiz(tok_a, extra_headers={"X-User-Id": _USER_B})
                        self.assertEqual(spoof_res.status_code, 403)

                        # User B's ai_heavy quota is completely untouched!
                        for _ in range(heavy_limit):
                            self.assertEqual(self._post_quiz(tok_b).status_code, 200)

                        # User A's other endpoint bucket (`ai_chat`), status, delete, and health remain allowed
                        chat_res = self.client.post(
                            "/chat-pdf",
                            files={"file": ("notes.pdf", b"%PDF-1.4", "application/pdf")},
                            data={"question": "What is paging?", "history": "[]"},
                            headers={"Authorization": f"Bearer {tok_a}"},
                        )
                        self.assertEqual(chat_res.status_code, 200)

                        status_res = self.client.get(
                            "/rag/documents/doc_1/status",
                            headers={"Authorization": f"Bearer {tok_a}"},
                        )
                        self.assertEqual(status_res.status_code, 200)

                        del_res = self.client.delete(
                            "/rag/documents/doc_1",
                            headers={"Authorization": f"Bearer {tok_a}"},
                        )
                        self.assertEqual(del_res.status_code, 200)
                        self.assertEqual(self.client.get("/health").status_code, 200)

    def test_concurrent_burst_atomic_limit_and_daily_rollback(self) -> None:
        fake_rpc = FakeRateLimitRpc()
        tok_a = self._issue_jwt(_USER_A)
        limit = rate_limit.RATE_LIMIT_POLICIES["ai_heavy"].max_requests  # 6

        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_rate_limit_http(fake_rpc.handle):
                    with (
                        patch("main.extract_pdf_text", return_value="OS notes"),
                        patch("main.generate_pdf_quiz", return_value=[]),
                    ):
                        def send_once(_):
                            local_client = TestClient(main.app)
                            return local_client.post(
                                "/quiz-pdf",
                                files={"file": ("notes.pdf", b"%PDF-1.4 content", "application/pdf")},
                                data={"num_questions": "5"},
                                headers={"Authorization": f"Bearer {tok_a}"},
                            ).status_code

                        with ThreadPoolExecutor(max_workers=6) as pool:
                            codes = list(pool.map(send_once, range(12)))

                        self.assertEqual(codes.count(200), limit)
                        self.assertEqual(codes.count(429), 12 - limit)

        # Verify atomic multi-window rollback when daily cap is exhausted on a fresh burst
        daily_rpc = FakeRateLimitRpc()
        now = daily_rpc.now_epoch
        daily_key = ("ai_heavy:d86400", (now // 86400) * 86400)
        daily_rpc.rows[(_USER_A, daily_key[0], daily_key[1])] = {
            "count": rate_limit.RATE_LIMIT_POLICIES["ai_heavy"].daily_max_requests,
            "expires_at": daily_key[1] + 86400,
        }
        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_rate_limit_http(daily_rpc.handle):
                    blocked = self._post_quiz(tok_a)
                    self.assertEqual(blocked.status_code, 429)
                    # Burst window must NOT have recorded an orphaned increment when daily rejected
                    burst_keys = [k for k in daily_rpc.rows if k[1].startswith("ai_heavy:w")]
                    self.assertEqual(burst_keys, [])

    def test_database_rpc_errors_missing_config_and_missing_auth_fail_closed(self) -> None:
        tok_a = self._issue_jwt(_USER_A)

        # 1. Missing authentication -> 401 before rate limiter or AI
        with patch.dict(os.environ, self._prod_env()):
            unauth = self.client.post(
                "/quiz-pdf",
                files={"file": ("notes.pdf", b"%PDF-1.4", "application/pdf")},
            )
            self.assertEqual(unauth.status_code, 401)

        # 2. Explicitly enabling rate limiting in dev without JWT fails closed (401)
        with patch.dict(os.environ, {"APP_ENV": "development", "RATE_LIMIT_ENABLED": "true"}):
            dev_no_jwt = self.client.post(
                "/quiz-pdf",
                files={"file": ("notes.pdf", b"%PDF-1.4", "application/pdf")},
            )
            self.assertEqual(dev_no_jwt.status_code, 401)

        # 3. Database / RPC / transport / malformed payload errors fail closed (503/401), never bypassing
        error_outcomes = [
            (httpx.Response(500, json={"message": "relation does not exist"}), 503),
            (httpx.Response(200, text="not-json"), 503),
            (httpx.Response(200, json=[{"allowed": "yes", "remaining": 1, "retry_after_seconds": 0}]), 503),
            (httpx.Response(403, json={"message": "RLS denied"}), 401),
            (httpx.ConnectTimeout("timed out"), 503),
            (httpx.ConnectError("connection refused"), 503),
        ]

        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with (
                    patch("main.extract_pdf_text", return_value="OS notes"),
                    patch("main.generate_pdf_quiz") as mock_quiz,
                ):
                    for outcome, expected_status in error_outcomes:
                        rpc = FakeRateLimitRpc()
                        rpc.forced_response = outcome
                        with self._patch_rate_limit_http(rpc.handle):
                            res = self._post_quiz(tok_a)
                            self.assertEqual(res.status_code, expected_status)
                    self.assertEqual(mock_quiz.call_count, 0)

        # 4. Missing Supabase config in production fails closed (503), never bypassing
        with patch.dict(os.environ, {"APP_ENV": "production", "RATE_LIMIT_ENABLED": "", "SUPABASE_URL": _SUPABASE_URL, "SUPABASE_ANON_KEY": ""}):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with patch("main.generate_pdf_quiz") as mock_quiz:
                    res = self._post_quiz(tok_a)
                    self.assertEqual(res.status_code, 503)
                    self.assertEqual(mock_quiz.call_count, 0)

    def test_rag_index_and_all_seven_ai_rag_endpoints_apply_correct_policies(self) -> None:
        fake_rpc = FakeRateLimitRpc()
        tok_a = self._issue_jwt(_USER_A)
        endpoint_calls = [
            ("/summarize-pdf", {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}, None, "ai_chat"),
            ("/chat-pdf", {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}, {"question": "Hi?"}, "ai_chat"),
            ("/study-companion", {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}, None, "ai_heavy"),
            ("/quiz-pdf", {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}, {"num_questions": "5"}, "ai_heavy"),
            ("/flashcards-pdf", {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}, {"count": "5"}, "ai_heavy"),
            ("/rag/documents/index", {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}, {"document_id": "doc_r"}, "rag_index"),
        ]

        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_rate_limit_http(fake_rpc.handle):
                    with (
                        patch("main.extract_pdf_text", return_value="Sample"),
                        patch("main.generate_pdf_summary", return_value="Summary"),
                        patch("main.answer_pdf_question", return_value="Answer"),
                        patch("main.generate_pdf_quiz", return_value=[]),
                        patch("main.generate_pdf_flashcards", return_value=[]),
                        patch("main.generate_study_companion", side_effect=ValueError("stop cleanly after rate limit")),
                        patch.object(main.rag_service, "index_document", side_effect=ValueError("stop cleanly")),
                        patch.object(main.rag_service, "ask_document", side_effect=ValueError("stop cleanly")),
                    ):
                        for path, files, data, expected_bucket in endpoint_calls:
                            before = len(fake_rpc.seen_requests)
                            self.client.post(
                                path,
                                files=files,
                                data=data,
                                headers={"Authorization": f"Bearer {tok_a}"},
                            )
                            self.assertEqual(len(fake_rpc.seen_requests), before + 1)
                            self.assertEqual(fake_rpc.seen_requests[-1][1]["p_bucket"], expected_bucket)

                        before_ask = len(fake_rpc.seen_requests)
                        self.client.post(
                            "/rag/ask",
                            json={"document_id": "doc_r", "question": "Hello?"},
                            headers={"Authorization": f"Bearer {tok_a}"},
                        )
                        self.assertEqual(len(fake_rpc.seen_requests), before_ask + 1)
                        self.assertEqual(fake_rpc.seen_requests[-1][1]["p_bucket"], "ai_chat")

    def test_audit1_sql_migration_security_definer_hardening_and_privileges(self) -> None:
        sql_path = os.path.abspath(
            os.path.join(
                os.path.dirname(__file__),
                "..",
                "docs",
                "deployment",
                "002_phase2_rate_limiting.sql",
            )
        )
        with open(sql_path, "r", encoding="utf-8") as handle:
            sql = handle.read()

        lower_sql = sql.lower()
        self.assertIn("create table if not exists public.api_rate_limits", lower_sql)
        self.assertIn("alter table public.api_rate_limits enable row level security", lower_sql)
        self.assertIn("revoke all on table public.api_rate_limits from public, anon, authenticated", lower_sql)
        self.assertIn("grant select on table public.api_rate_limits to authenticated", lower_sql)
        self.assertIn("for select to authenticated", lower_sql)
        self.assertNotIn("for insert", lower_sql)
        self.assertNotIn("for update", lower_sql)
        self.assertNotIn("for delete", lower_sql)
        self.assertNotIn("for all", lower_sql)

        # SECURITY DEFINER hardening checks on public.consume_rate_limit
        self.assertIn("create or replace function public.consume_rate_limit(", lower_sql)
        self.assertNotIn("p_user_id", lower_sql)
        self.assertIn("security definer", lower_sql)
        self.assertIn("set search_path = ''", lower_sql)
        self.assertIn("v_uid uuid := auth.uid();", lower_sql)
        self.assertIn("if v_uid is null then", lower_sql)
        self.assertIn("errcode = '42501'", lower_sql)
        self.assertIn("from public.api_rate_limits", lower_sql)
        self.assertIn("insert into public.api_rate_limits", lower_sql)
        self.assertIn(
            "revoke all on function public.consume_rate_limit(text, integer, integer, integer, integer)\n  from public, anon;",
            lower_sql,
        )
        self.assertIn(
            "grant execute on function public.consume_rate_limit(text, integer, integer, integer, integer)\n  to authenticated;",
            lower_sql,
        )

    def test_audit2_production_and_preview_cannot_disable_rate_limiting(self) -> None:
        cases = [
            # (env_overrides, expected_enabled)
            ({"APP_ENV": "development", "RATE_LIMIT_ENABLED": "", "VERCEL": "", "VERCEL_ENV": ""}, False),
            ({"APP_ENV": "development", "RATE_LIMIT_ENABLED": "true", "VERCEL": "", "VERCEL_ENV": ""}, True),
            ({"APP_ENV": "production", "RATE_LIMIT_ENABLED": "", "VERCEL": "", "VERCEL_ENV": ""}, True),
            ({"APP_ENV": "production", "RATE_LIMIT_ENABLED": "false", "VERCEL": "", "VERCEL_ENV": ""}, True),
            ({"APP_ENV": "development", "VERCEL_ENV": "preview", "RATE_LIMIT_ENABLED": ""}, True),
            ({"APP_ENV": "development", "VERCEL_ENV": "preview", "RATE_LIMIT_ENABLED": "false"}, True),
            ({"APP_ENV": "development", "VERCEL_ENV": "production", "RATE_LIMIT_ENABLED": ""}, True),
            ({"APP_ENV": "development", "VERCEL_ENV": "production", "RATE_LIMIT_ENABLED": "false"}, True),
            ({"APP_ENV": "development", "VERCEL": "1", "VERCEL_ENV": "", "RATE_LIMIT_ENABLED": "false"}, True),
            ({"APP_ENV": "production", "VERCEL_ENV": "development", "RATE_LIMIT_ENABLED": "false"}, True),
        ]
        for env, expected in cases:
            with patch.dict(os.environ, env):
                self.assertEqual(rate_limit.is_rate_limiting_enabled(), expected, f"Failed for {env}")

        # Verify HTTP call in production with RATE_LIMIT_ENABLED=false STILL enforces quota
        tok_a = self._issue_jwt(_USER_A)
        fake_rpc = FakeRateLimitRpc()
        env_disabled = dict(self._prod_env())
        env_disabled["RATE_LIMIT_ENABLED"] = "false"

        with patch.dict(os.environ, env_disabled):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_rate_limit_http(fake_rpc.handle):
                    with (
                        patch("main.extract_pdf_text", return_value="OS notes"),
                        patch("main.generate_pdf_quiz", return_value=[]),
                    ):
                        for _ in range(rate_limit.RATE_LIMIT_POLICIES["ai_heavy"].max_requests):
                            self.assertEqual(self._post_quiz(tok_a).status_code, 200)
                        blocked = self._post_quiz(tok_a)
                        self.assertEqual(blocked.status_code, 429)

        # Missing Supabase config with RATE_LIMIT_ENABLED=false in preview fails closed (503)
        with patch.dict(
            os.environ,
            {
                "APP_ENV": "development",
                "VERCEL_ENV": "preview",
                "RATE_LIMIT_ENABLED": "false",
                "SUPABASE_URL": _SUPABASE_URL,
                "SUPABASE_ANON_KEY": "",
            },
        ):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with patch("main.generate_pdf_quiz") as mock_quiz:
                    res = self._post_quiz(tok_a)
                    self.assertEqual(res.status_code, 503)
                    self.assertEqual(mock_quiz.call_count, 0)

    def test_audit3_rejected_request_prevents_storage_download_and_gemini_calls(self) -> None:
        tok_a = self._issue_jwt(_USER_A)
        fake_rpc = FakeRateLimitRpc()
        # Pre-exhaust BOTH ai_chat (15) and rag_index (10) windows for _USER_A
        now = fake_rpc.now_epoch
        chat_start = (now // 300) * 300
        fake_rpc.rows[(_USER_A, "ai_chat:w300", chat_start)] = {"count": 15, "expires_at": chat_start + 300}
        idx_start = (now // 600) * 600
        fake_rpc.rows[(_USER_A, "rag_index:w600", idx_start)] = {"count": 10, "expires_at": idx_start + 600}

        async def fail_if_downloaded(*args, **kwargs):
            return DownloadedStoragePdf(pdf_bytes=b"%PDF-1.4", filename="a.pdf", storage_path=f"{_USER_A}/doc_s.pdf")

        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                with self._patch_rate_limit_http(fake_rpc.handle):
                    with (
                        patch.object(main, "download_user_pdf", side_effect=fail_if_downloaded) as mock_dl,
                        patch("main.extract_pdf_text") as mock_extract,
                        patch("main.generate_pdf_summary") as mock_summary,
                        patch.object(main.rag_service, "index_document") as mock_index,
                    ):
                        res_sum = self.client.post(
                            "/summarize-pdf",
                            data={"storage_path": f"{_USER_A}/doc_s.pdf"},
                            headers={"Authorization": f"Bearer {tok_a}"},
                        )
                        res_idx = self.client.post(
                            "/rag/documents/index",
                            data={"document_id": "doc_s", "storage_path": f"{_USER_A}/doc_s.pdf"},
                            headers={"Authorization": f"Bearer {tok_a}"},
                        )
                        self.assertEqual(res_sum.status_code, 429)
                        self.assertEqual(res_idx.status_code, 429)
                        self.assertGreater(int(res_sum.headers["retry-after"]), 0)
                        self.assertGreater(int(res_idx.headers["retry-after"]), 0)
                        self.assertEqual(mock_dl.call_count, 0)
                        self.assertEqual(mock_extract.call_count, 0)
                        self.assertEqual(mock_summary.call_count, 0)
                        self.assertEqual(mock_index.call_count, 0)


if __name__ == "__main__":
    unittest.main()
