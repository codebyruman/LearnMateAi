from datetime import datetime, timedelta, timezone
import json
import os
import unittest
from unittest.mock import patch

from cryptography.hazmat.primitives.asymmetric import ec, rsa
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.testclient import TestClient
import jwt

import auth
import main

_SUPABASE_URL = "https://learnmate-test.supabase.co"
_ISSUER = f"{_SUPABASE_URL}/auth/v1"
_USER_UUID = "11111111-1111-4111-8111-111111111111"


def _make_ec_keypair(kid: str):
    private_key = ec.generate_private_key(ec.SECP256R1())
    jwk = json.loads(jwt.algorithms.ECAlgorithm.to_jwk(private_key.public_key()))
    jwk["kid"] = kid
    jwk["use"] = "sig"
    jwk["alg"] = "ES256"
    return private_key, jwk


def _make_rsa_keypair(kid: str):
    private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    jwk = json.loads(jwt.algorithms.RSAAlgorithm.to_jwk(private_key.public_key()))
    jwk["kid"] = kid
    jwk["use"] = "sig"
    jwk["alg"] = "RS256"
    return private_key, jwk


def _sign_token(
    private_key,
    *,
    alg: str,
    kid: str | None = "kid-ec-1",
    sub: str | None = _USER_UUID,
    iss: str | None = _ISSUER,
    aud: str | None = "authenticated",
    exp_delta_seconds: int = 300,
    email: str = "student@learnmate.ai",
) -> str:
    now = datetime.now(timezone.utc)
    payload: dict = {
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(seconds=exp_delta_seconds)).timestamp()),
        "email": email,
    }
    if sub is not None:
        payload["sub"] = sub
    if iss is not None:
        payload["iss"] = iss
    if aud is not None:
        payload["aud"] = aud

    headers = {"kid": kid} if kid else {}
    return jwt.encode(payload, private_key, algorithm=alg, headers=headers)


class SupabaseJwtAuthTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.ec_priv_1, cls.ec_jwk_1 = _make_ec_keypair("kid-ec-1")
        cls.ec_priv_2, cls.ec_jwk_2 = _make_ec_keypair("kid-ec-2")
        cls.rsa_priv, cls.rsa_jwk = _make_rsa_keypair("kid-rsa-1")
        cls.attacker_ec_priv, _ = _make_ec_keypair("kid-ec-1")

    def setUp(self) -> None:
        auth.clear_jwks_cache()
        self.client = TestClient(main.app)

    def tearDown(self) -> None:
        auth.clear_jwks_cache()

    def _prod_env(self) -> dict[str, str]:
        return {
            "APP_ENV": "production",
            "RATE_LIMIT_ENABLED": "false",
            "SUPABASE_URL": _SUPABASE_URL,
            "SUPABASE_ANON_KEY": "anon-test-key",
        }

    def _jwks_payload(self, *keys: dict) -> dict:
        return {"keys": list(keys)}

    def test_valid_es256_and_rs256_tokens_and_request_context_isolation(self) -> None:
        jwks = self._jwks_payload(self.ec_jwk_1, self.rsa_jwk)
        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value=jwks):
                ec_token = _sign_token(self.ec_priv_1, alg="ES256", kid="kid-ec-1")
                rsa_token = _sign_token(self.rsa_priv, alg="RS256", kid="kid-rsa-1")

                with patch.object(
                    main.rag_service,
                    "get_status",
                    return_value=main.RagDocumentStatusResponse(document_id="doc_1", indexed=False),
                ) as mock_status:
                    res_ec = self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": f"Bearer {ec_token}"},
                    )
                    res_rsa = self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": f"Bearer {rsa_token}"},
                    )

        self.assertEqual(res_ec.status_code, 200)
        self.assertEqual(res_rsa.status_code, 200)
        self.assertEqual(mock_status.call_args_list[0].args, ("doc_1", _USER_UUID))
        self.assertEqual(mock_status.call_args_list[1].args, ("doc_1", _USER_UUID))
        self.assertIsNone(auth.get_current_request_jwt())

    def test_rejects_malformed_forged_expired_issuer_audience_subject_and_alg_confusion(self) -> None:
        jwks = self._jwks_payload(self.ec_jwk_1, self.rsa_jwk)
        with patch.dict(os.environ, self._prod_env()):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value=jwks):
                # 1. Malformed token & non-Bearer scheme
                for bad_header in ("Bearer not-a-jwt", "Basic dXNlcjpwYXNz", "Bearer "):
                    res = self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": bad_header},
                    )
                    self.assertEqual(res.status_code, 401, f"Failed for {bad_header}")

                # 2. Forged signature signed with attacker key claiming kid-ec-1
                forged = _sign_token(self.attacker_ec_priv, alg="ES256", kid="kid-ec-1")
                self.assertEqual(
                    self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": f"Bearer {forged}"},
                    ).status_code,
                    401,
                )

                # 3. Expired token
                expired = _sign_token(self.ec_priv_1, alg="ES256", exp_delta_seconds=-60)
                self.assertEqual(
                    self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": f"Bearer {expired}"},
                    ).status_code,
                    401,
                )

                # 4. Wrong issuer
                wrong_iss = _sign_token(
                    self.ec_priv_1, alg="ES256", iss="https://evil.supabase.co/auth/v1"
                )
                self.assertEqual(
                    self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": f"Bearer {wrong_iss}"},
                    ).status_code,
                    401,
                )

                # 5. Wrong audience
                wrong_aud = _sign_token(self.ec_priv_1, alg="ES256", aud="anon")
                self.assertEqual(
                    self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": f"Bearer {wrong_aud}"},
                    ).status_code,
                    401,
                )

                # 6. Missing sub & non-UUID sub
                missing_sub = _sign_token(self.ec_priv_1, alg="ES256", sub=None)
                bad_sub = _sign_token(self.ec_priv_1, alg="ES256", sub="local_default")
                for tok in (missing_sub, bad_sub):
                    self.assertEqual(
                        self.client.get(
                            "/rag/documents/doc_1/status",
                            headers={"Authorization": f"Bearer {tok}"},
                        ).status_code,
                        401,
                    )

                # 7. Algorithm confusion (`none` & `HS256` signed with public JWK string)
                alg_none = jwt.encode(
                    {
                        "sub": _USER_UUID,
                        "iss": _ISSUER,
                        "aud": "authenticated",
                        "exp": int((datetime.now(timezone.utc) + timedelta(minutes=5)).timestamp()),
                    },
                    key=None,
                    algorithm="none",
                )
                alg_hs = jwt.encode(
                    {
                        "sub": _USER_UUID,
                        "iss": _ISSUER,
                        "aud": "authenticated",
                        "exp": int((datetime.now(timezone.utc) + timedelta(minutes=5)).timestamp()),
                    },
                    key="public-key-secret-confusion-test-32bytes",
                    algorithm="HS256",
                    headers={"kid": "kid-rsa-1"},
                )
                for tok in (alg_none, alg_hs):
                    self.assertEqual(
                        self.client.get(
                            "/rag/documents/doc_1/status",
                            headers={"Authorization": f"Bearer {tok}"},
                        ).status_code,
                        401,
                    )

                # 8. Unknown signing key kid
                unknown_kid = _sign_token(self.ec_priv_1, alg="ES256", kid="kid-unknown")
                self.assertEqual(
                    self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": f"Bearer {unknown_kid}"},
                    ).status_code,
                    401,
                )

    def test_jwks_unavailable_never_accepts_unverified_token(self) -> None:
        with patch.dict(os.environ, self._prod_env()):
            with patch.object(
                jwt.PyJWKClient,
                "fetch_data",
                side_effect=jwt.PyJWKClientConnectionError("Connection timed out"),
            ):
                token = _sign_token(self.ec_priv_1, alg="ES256", kid="kid-ec-1")
                res = self.client.get(
                    "/rag/documents/doc_1/status",
                    headers={"Authorization": f"Bearer {token}"},
                )
        self.assertEqual(res.status_code, 503)

    def test_jwks_caching_and_key_rotation(self) -> None:
        first_jwks = self._jwks_payload(self.ec_jwk_1)
        rotated_jwks = self._jwks_payload(self.ec_jwk_1, self.ec_jwk_2)

        with patch.dict(os.environ, self._prod_env()):
            with patch.object(
                jwt.PyJWKClient,
                "fetch_data",
                side_effect=[first_jwks, rotated_jwks],
            ) as mock_fetch:
                tok1 = _sign_token(self.ec_priv_1, alg="ES256", kid="kid-ec-1")
                tok2 = _sign_token(self.ec_priv_2, alg="ES256", kid="kid-ec-2")

                with patch.object(
                    main.rag_service,
                    "get_status",
                    return_value=main.RagDocumentStatusResponse(document_id="doc_1", indexed=False),
                ):
                    # First call fetches JWKS #1; second call hits cached key without extra fetch
                    self.assertEqual(
                        self.client.get(
                            "/rag/documents/doc_1/status",
                            headers={"Authorization": f"Bearer {tok1}"},
                        ).status_code,
                        200,
                    )
                    self.assertEqual(
                        self.client.get(
                            "/rag/documents/doc_1/status",
                            headers={"Authorization": f"Bearer {tok1}"},
                        ).status_code,
                        200,
                    )
                    self.assertEqual(mock_fetch.call_count, 1)

                    # Simulate elapsed cooldown window (> 5s) while cache is still warm
                    # before rotated kid-ec-2 arrives; PyJWKClient refreshes automatically.
                    jwks_url = f"{_SUPABASE_URL}/auth/v1/.well-known/jwks.json"
                    client_obj = auth._jwks_clients[jwks_url]
                    if client_obj._last_successful_fetch is not None:
                        client_obj._last_successful_fetch -= 60
                    res_rotated = self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": f"Bearer {tok2}"},
                    )
        self.assertEqual(res_rotated.status_code, 200)
        self.assertEqual(mock_fetch.call_count, 2)

    def test_all_nine_ai_rag_endpoints_require_auth_in_prod_and_public_routes_stay_open(self) -> None:
        jwks = self._jwks_payload(self.ec_jwk_1)
        valid_token = _sign_token(self.ec_priv_1, alg="ES256", kid="kid-ec-1")

        with patch.dict(os.environ, self._prod_env()):
            # Public endpoints remain open
            root_res = self.client.get("/")
            health_res = self.client.get("/health")
            self.assertEqual(root_res.status_code, 200)
            self.assertEqual(health_res.status_code, 200)
            self.assertEqual(health_res.json(), {"status": "healthy"})

            # All 9 protected AI/RAG endpoints reject missing Authorization header cleanly with 401
            protected_calls = [
                ("POST", "/summarize-pdf", {"files": {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}}),
                ("POST", "/chat-pdf", {"files": {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}, "data": {"question": "hi"}}),
                ("POST", "/quiz-pdf", {"files": {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}, "data": {"num_questions": "5"}}),
                ("POST", "/flashcards-pdf", {"files": {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}, "data": {"count": "5"}}),
                ("POST", "/study-companion", {"files": {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}}),
                ("POST", "/rag/documents/index", {"files": {"file": ("a.pdf", b"%PDF-1.4", "application/pdf")}, "data": {"document_id": "d1"}}),
                ("GET", "/rag/documents/d1/status", {}),
                ("POST", "/rag/ask", {"json": {"document_id": "d1", "question": "hi"}}),
                ("DELETE", "/rag/documents/d1", {}),
            ]
            for method, path, kwargs in protected_calls:
                res = self.client.request(method, path, **kwargs)
                self.assertEqual(res.status_code, 401, f"{method} {path} returned {res.status_code}")

                # Spoofed X-User-Id alone is rejected with 401
                res_spoof = self.client.request(method, path, headers={"X-User-Id": "victim"}, **kwargs)
                self.assertEqual(res_spoof.status_code, 401, f"{method} {path} allowed X-User-Id spoof!")

            # Production also rejects X-User-Id override even when sent alongside a valid JWT (403)
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value=jwks):
                override_res = self.client.get(
                    "/rag/documents/d1/status",
                    headers={"Authorization": f"Bearer {valid_token}", "X-User-Id": "other_user"},
                )
            self.assertEqual(override_res.status_code, 403)

    def test_dev_auth_explicit_opt_out_and_vercel_prod_fail_closed(self) -> None:
        with patch.dict(os.environ, {"APP_ENV": "development", "ALLOW_DEV_AUTH": "false"}):
            res = self.client.get("/rag/documents/d1/status")
        self.assertEqual(res.status_code, 401)

        for vercel_env_vars in (
            {"APP_ENV": "development", "VERCEL_ENV": "production"},
            {"APP_ENV": "development", "VERCEL_ENV": "preview"},
            {"APP_ENV": "development", "VERCEL": "1", "VERCEL_ENV": ""},
        ):
            with patch.dict(os.environ, vercel_env_vars):
                res_vercel = self.client.get(
                    "/rag/documents/d1/status",
                    headers={"X-User-Id": "spoof_dev"},
                )
            self.assertEqual(
                res_vercel.status_code,
                401,
                f"Expected 401 for Vercel env {vercel_env_vars}",
            )


class CorsHardeningTests(unittest.TestCase):
    def test_allowed_and_disallowed_origins_in_production(self) -> None:
        cors_app = FastAPI()
        cors_app.add_middleware(
            CORSMiddleware,
            **auth.build_cors_kwargs("https://app.learnmate.ai, https://admin.learnmate.ai/", dev_mode=False),
        )

        @cors_app.get("/health")
        def ok():
            return {"status": "healthy"}

        client = TestClient(cors_app)

        allowed = client.options(
            "/health",
            headers={
                "Origin": "https://app.learnmate.ai",
                "Access-Control-Request-Method": "POST",
                "Access-Control-Request-Headers": "Authorization, Content-Type",
            },
        )
        self.assertEqual(allowed.status_code, 200)
        self.assertEqual(allowed.headers.get("access-control-allow-origin"), "https://app.learnmate.ai")
        self.assertIn("authorization", (allowed.headers.get("access-control-allow-headers") or "").lower())

        disallowed = client.get("/health", headers={"Origin": "https://evil.example.com"})
        self.assertEqual(disallowed.status_code, 200)
        self.assertIsNone(disallowed.headers.get("access-control-allow-origin"))

        # Native mobile requests without Origin continue working normally
        mobile_no_origin = client.get("/health")
        self.assertEqual(mobile_no_origin.status_code, 200)
        self.assertEqual(mobile_no_origin.json(), {"status": "healthy"})

    def test_wildcard_rejected_in_production_and_empty_origins_handled(self) -> None:
        with self.assertRaises(ValueError):
            auth.resolve_allowed_origins("*", dev_mode=False)

        with self.assertRaises(ValueError):
            auth.resolve_allowed_origins("https://good.example.com, *", dev_mode=False)

        self.assertEqual(auth.resolve_allowed_origins("*", dev_mode=True), ["*"])
        self.assertEqual(auth.resolve_allowed_origins("", dev_mode=False), [])
        self.assertEqual(auth.resolve_allowed_origins("   ", dev_mode=False), [])


if __name__ == "__main__":
    unittest.main()
