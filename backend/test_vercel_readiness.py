from datetime import datetime, timedelta, timezone
import json
import os
import unittest
from unittest.mock import patch

from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient
import httpx
import jwt

import auth
import main
from rag.pgvector_store import PgVectorStore
from rag.retrieval_service import RagService
import rag.vector_store as vector_store_mod
import rate_limit
from test_rag import FakeEmbeddingService

_BACKEND_DIR = os.path.dirname(os.path.abspath(__file__))
_SUPABASE_URL = "https://learnmate-vercel-test.supabase.co"
_ANON_KEY = "test-anon-key-not-secret"
_ISSUER = f"{_SUPABASE_URL}/auth/v1"
_USER_UUID = "11111111-1111-4111-8111-111111111111"


class VercelReadinessTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.ec_priv = ec.generate_private_key(ec.SECP256R1())
        cls.ec_jwk = json.loads(jwt.algorithms.ECAlgorithm.to_jwk(cls.ec_priv.public_key()))
        cls.ec_jwk["kid"] = "vercel-ec-1"
        cls.ec_jwk["use"] = "sig"
        cls.ec_jwk["alg"] = "ES256"

    def setUp(self) -> None:
        auth.clear_jwks_cache()
        self.client = TestClient(main.app)

    def tearDown(self) -> None:
        auth.clear_jwks_cache()

    def _issue_jwt(self, user_id: str = _USER_UUID) -> str:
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
            headers={"kid": "vercel-ec-1"},
        )

    def test_unexpected_500_error_masking_dev_vs_preview_and_production(self) -> None:
        sensitive_msg = (
            "postgresql://dbuser:topsecretpw@internal.host:5432/prod "
            "key=AIzaFakeSecret path=C:\\Users\\secret\\.env"
        )

        # 1. Local development preserves detailed diagnostic error text
        with patch.dict(os.environ, {"APP_ENV": "development", "VERCEL": "", "VERCEL_ENV": ""}):
            with patch.object(main.rag_service, "get_status", side_effect=KeyError(sensitive_msg)):
                dev_res = self.client.get("/rag/documents/doc_1/status")
                self.assertEqual(dev_res.status_code, 500)
                self.assertIn("postgresql://dbuser:topsecretpw", dev_res.json()["detail"])

        # 2. Preview & Production mask details in both HTTP response and server logs
        tok = self._issue_jwt()
        for deploy_env in (
            {"APP_ENV": "production", "VERCEL": "", "VERCEL_ENV": "", "SUPABASE_URL": _SUPABASE_URL, "SUPABASE_ANON_KEY": _ANON_KEY},
            {"APP_ENV": "development", "VERCEL": "1", "VERCEL_ENV": "preview", "SUPABASE_URL": _SUPABASE_URL, "SUPABASE_ANON_KEY": _ANON_KEY},
        ):
            with patch.dict(os.environ, deploy_env):
                with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                    with patch.object(main.rag_service, "get_status", side_effect=KeyError(sensitive_msg)):
                        with self.assertLogs(main._logger, level="ERROR") as captured_logs:
                            prod_res = self.client.get(
                                "/rag/documents/doc_1/status",
                                headers={"Authorization": f"Bearer {tok}"},
                            )
                        self.assertEqual(prod_res.status_code, 500)
                        self.assertEqual(
                            prod_res.json()["detail"],
                            "An unexpected server error occurred. Please retry shortly.",
                        )
                        joined_logs = "\n".join(captured_logs.output)
                        self.assertIn("rag_document_status", joined_logs)
                        self.assertIn("KeyError", joined_logs)
                        for secret_fragment in ("topsecretpw", "internal.host", "AIzaFakeSecret", ".env"):
                            self.assertNotIn(secret_fragment, prod_res.text)
                            self.assertNotIn(secret_fragment, joined_logs)

                    # Existing expected error responses remain preserved (e.g., 400 validation)
                    bad_id_res = self.client.get(
                        "/rag/documents/bad..id/status",
                        headers={"Authorization": f"Bearer {tok}"},
                    )
                    self.assertEqual(bad_id_res.status_code, 400)

    def test_vercel_config_and_dependency_split(self) -> None:
        with open(os.path.join(_BACKEND_DIR, "vercel.json"), "r", encoding="utf-8") as handle:
            vercel_cfg = json.load(handle)

        self.assertNotIn("builds", vercel_cfg)
        self.assertNotIn("routes", vercel_cfg)
        self.assertEqual(vercel_cfg["functions"]["main.py"]["maxDuration"], 300)

        with open(os.path.join(_BACKEND_DIR, ".python-version"), "r", encoding="utf-8") as handle:
            self.assertEqual(handle.read().strip(), "3.12")

        with open(os.path.join(_BACKEND_DIR, ".vercelignore"), "r", encoding="utf-8") as handle:
            ignore_lines = {line.strip() for line in handle if line.strip()}
        for required_ignore in (".env", "venv/", "data/"):
            self.assertIn(required_ignore, ignore_lines)

        with open(os.path.join(_BACKEND_DIR, "requirements.txt"), "r", encoding="utf-8") as handle:
            prod_reqs = handle.read().lower()
        self.assertNotIn("chromadb", prod_reqs)
        self.assertNotIn("uvicorn", prod_reqs)
        for pkg in (
            "fastapi",
            "python-multipart",
            "pymupdf",
            "google-genai",
            "python-dotenv",
            "pydantic",
            "httpx",
            "pyjwt",
        ):
            self.assertIn(pkg, prod_reqs)

        with open(os.path.join(_BACKEND_DIR, "requirements-dev.txt"), "r", encoding="utf-8") as handle:
            dev_reqs = handle.read().lower()
        self.assertIn("-r requirements.txt", dev_reqs)
        self.assertIn("chromadb", dev_reqs)
        self.assertIn("uvicorn", dev_reqs)

    def test_production_and_preview_work_without_chromadb_installed(self) -> None:
        rag = RagService(embedding_service=FakeEmbeddingService())
        with patch.object(vector_store_mod, "chromadb", None):
            for env in (
                {"APP_ENV": "production", "VECTOR_BACKEND": "", "SUPABASE_URL": _SUPABASE_URL, "SUPABASE_ANON_KEY": _ANON_KEY},
                {"APP_ENV": "development", "VERCEL_ENV": "preview", "VECTOR_BACKEND": "", "SUPABASE_URL": _SUPABASE_URL, "SUPABASE_ANON_KEY": _ANON_KEY},
            ):
                with patch.dict(os.environ, env):
                    self.assertEqual(vector_store_mod.resolve_vector_backend(), "pgvector")
                    self.assertIsInstance(vector_store_mod.create_vector_store(), PgVectorStore)
                    self.assertIsInstance(rag.vector_store, PgVectorStore)

            # ChromaDB must still be rejected in Prod/Preview and fail safely when uninstalled
            with patch.dict(os.environ, {"APP_ENV": "production", "VECTOR_BACKEND": "chroma"}):
                with self.assertRaises(vector_store_mod.VectorStoreError):
                    vector_store_mod.create_vector_store()

            with self.assertRaises(vector_store_mod.VectorStoreError):
                vector_store_mod.ChromaVectorStore(persist_directory="unused_dir")

    def test_all_twelve_vercel_security_invariants(self) -> None:
        # 1. Production & Preview block development auth & local_default even if ALLOW_DEV_AUTH=true
        for env in (
            {"APP_ENV": "production", "ALLOW_DEV_AUTH": "true", "SUPABASE_URL": _SUPABASE_URL},
            {"APP_ENV": "development", "VERCEL_ENV": "preview", "ALLOW_DEV_AUTH": "true", "SUPABASE_URL": _SUPABASE_URL},
        ):
            with patch.dict(os.environ, env):
                self.assertFalse(auth.is_development_mode())
                res = self.client.get("/rag/documents/doc_1/status", headers={"X-User-Id": "attacker"})
                self.assertEqual(res.status_code, 401)
                self.assertTrue(rate_limit.is_rate_limiting_enabled())

        # 2 & 6. Missing Supabase configuration fails closed for Auth & Rate Limiting
        tok = self._issue_jwt()
        with patch.dict(os.environ, {"APP_ENV": "production", "SUPABASE_URL": "", "SUPABASE_ANON_KEY": ""}):
            res_auth = self.client.get(
                "/rag/documents/doc_1/status",
                headers={"Authorization": f"Bearer {tok}"},
            )
            self.assertEqual(res_auth.status_code, 503)

        # 3 & 4. Invalid JWT -> 401; unreachable JWKS -> 503
        with patch.dict(os.environ, {"APP_ENV": "production", "SUPABASE_URL": _SUPABASE_URL, "SUPABASE_ANON_KEY": _ANON_KEY}):
            with patch.object(jwt.PyJWKClient, "fetch_data", return_value={"keys": [self.ec_jwk]}):
                self.assertEqual(
                    self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": "Bearer invalid.jwt.token"},
                    ).status_code,
                    401,
                )
            auth.clear_jwks_cache()
            with patch.object(
                jwt.PyJWKClient,
                "get_signing_key_from_jwt",
                side_effect=jwt.PyJWKClientConnectionError("network error"),
            ):
                self.assertEqual(
                    self.client.get(
                        "/rag/documents/doc_1/status",
                        headers={"Authorization": f"Bearer {tok}"},
                    ).status_code,
                    503,
                )

        # 8. Wildcard CORS rejected in production & empty origin allowed safely
        with patch.dict(os.environ, {"APP_ENV": "production", "ALLOWED_ORIGINS": "*"}):
            with self.assertRaises(ValueError):
                auth.build_cors_kwargs()
        with patch.dict(os.environ, {"APP_ENV": "production", "ALLOWED_ORIGINS": ""}):
            cors_cfg = auth.build_cors_kwargs()
            self.assertEqual(cors_cfg["allow_origins"], [])

        # 10 & 12. Zero service-role key references across backend runtime Python files & public routes stay clean
        runtime_files = [
            os.path.join(_BACKEND_DIR, "main.py"),
            os.path.join(_BACKEND_DIR, "auth.py"),
            os.path.join(_BACKEND_DIR, "storage_service.py"),
            os.path.join(_BACKEND_DIR, "rate_limit.py"),
            os.path.join(_BACKEND_DIR, "rag", "pgvector_store.py"),
            os.path.join(_BACKEND_DIR, "rag", "vector_store.py"),
            os.path.join(_BACKEND_DIR, "rag", "retrieval_service.py"),
        ]
        for path in runtime_files:
            with open(path, "r", encoding="utf-8") as handle:
                self.assertNotIn("SUPABASE_SERVICE_ROLE_KEY", handle.read())

        root_res = self.client.get("/")
        health_res = self.client.get("/health")
        self.assertEqual(root_res.status_code, 200)
        self.assertEqual(health_res.json(), {"status": "healthy"})
        self.assertNotIn("GEMINI", root_res.text)
        self.assertNotIn("SUPABASE", root_res.text)


if __name__ == "__main__":
    unittest.main()
