"""Authentication, Supabase JWKS JWT verification, and CORS policy helpers."""

from collections.abc import AsyncIterator
from contextvars import ContextVar
from dataclasses import dataclass
import os
import re
import threading
import uuid

from fastapi import Depends, Header, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
import jwt

SUPPORTED_JWT_ALGORITHMS: tuple[str, ...] = ("ES256", "RS256")
SAFE_IDENTIFIER_PATTERN = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
_DEV_APP_ENVS = frozenset({"development", "dev", "local", "test"})
_JWKS_CACHE_TTL_SECONDS = 3600
_JWKS_COOLDOWN_SECONDS = 5
_JWKS_TIMEOUT_SECONDS = 5.0

_bearer_scheme = HTTPBearer(auto_error=False)
_request_user_jwt: ContextVar[str | None] = ContextVar("learnmate_request_user_jwt", default=None)
_request_storage_path: ContextVar[str | None] = ContextVar("learnmate_request_storage_path", default=None)
_jwks_lock = threading.Lock()
_jwks_clients: dict[str, jwt.PyJWKClient] = {}


@dataclass(frozen=True)
class AuthenticatedUser:
    """Verified identity bound to the current HTTP request."""

    user_id: str
    is_authenticated: bool
    auth_mode: str  # "supabase_jwt" | "development"
    email: str | None = None


def get_current_request_jwt() -> str | None:
    """Return the caller's verified raw Bearer JWT for the active request context."""
    return _request_user_jwt.get()


def get_current_request_storage_path() -> str | None:
    """Return the validated cloud storage_path bound to the active request context."""
    return _request_storage_path.get()


def set_current_request_storage_path(storage_path: str | None) -> None:
    """Bind a validated Storage object path to the active request context."""
    _request_storage_path.set(storage_path)


def is_development_mode() -> bool:
    """
    Determine whether development auth overrides (`X-User-Id` / `local_default`)
    are permitted. Always returns False on Vercel Preview/Production deployments
    or whenever APP_ENV is outside explicit local/dev/test environments.
    """
    vercel_env = os.getenv("VERCEL_ENV", "").strip().lower()
    if vercel_env in {"production", "preview"}:
        return False

    if os.getenv("VERCEL", "").strip() and vercel_env != "development":
        return False

    app_env = os.getenv("APP_ENV", "development").strip().lower()
    if app_env not in _DEV_APP_ENVS:
        return False

    allow_dev = os.getenv("ALLOW_DEV_AUTH", "true").strip().lower()
    return allow_dev in {"1", "true", "yes"}


def validate_identifier(value: str, field_name: str) -> str:
    """Enforce safe document/user ID syntax compatible with backend and Postgres constraints."""
    cleaned = value.strip()
    if not SAFE_IDENTIFIER_PATTERN.match(cleaned):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"{field_name} must be 1-128 characters using letters, numbers, "
                "underscores, or hyphens."
            ),
        )
    return cleaned


def resolve_allowed_origins(
    raw_origins: str | None = None,
    *,
    dev_mode: bool | None = None,
) -> list[str]:
    """
    Parse comma-separated CORS origins cleanly and reject wildcard `*` in production.
    An empty string returns `[]` (safe for native Flutter Android clients).
    """
    is_dev = is_development_mode() if dev_mode is None else dev_mode
    source = os.getenv("ALLOWED_ORIGINS", "") if raw_origins is None else raw_origins

    origins: list[str] = []
    for entry in source.split(","):
        cleaned = entry.strip()
        if not cleaned:
            continue
        if cleaned == "*":
            if not is_dev:
                raise ValueError(
                    "Wildcard ALLOWED_ORIGINS='*' is prohibited outside development mode."
                )
            return ["*"]
        origins.append(cleaned.rstrip("/"))
    return origins


def build_cors_kwargs(
    raw_origins: str | None = None,
    *,
    dev_mode: bool | None = None,
) -> dict:
    """Build hardened Starlette CORSMiddleware keyword arguments."""
    is_dev = is_development_mode() if dev_mode is None else dev_mode
    allow_origins = resolve_allowed_origins(raw_origins, dev_mode=is_dev)
    allow_headers = ["Authorization", "Content-Type"]
    if is_dev:
        allow_headers.append("X-User-Id")

    return {
        "allow_origins": allow_origins,
        "allow_credentials": False,
        "allow_methods": ["GET", "POST", "DELETE", "OPTIONS"],
        "allow_headers": allow_headers,
    }


def _unauthorized(detail: str) -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail=detail,
        headers={"WWW-Authenticate": "Bearer"},
    )


def _get_jwks_client(jwks_url: str) -> jwt.PyJWKClient:
    with _jwks_lock:
        client = _jwks_clients.get(jwks_url)
        if client is None:
            client = jwt.PyJWKClient(
                jwks_url,
                cache_keys=True,
                max_cached_keys=16,
                cache_jwk_set=True,
                lifespan=_JWKS_CACHE_TTL_SECONDS,
                timeout=_JWKS_TIMEOUT_SECONDS,
                cooldown_duration=_JWKS_COOLDOWN_SECONDS,
                headers={"User-Agent": "LearnMateAI-FastAPI/1.0"},
            )
            _jwks_clients[jwks_url] = client
        return client


def clear_jwks_cache() -> None:
    """Reset cached JWKS clients (useful in tests or emergency rotation)."""
    with _jwks_lock:
        _jwks_clients.clear()


def verify_supabase_jwt(token: str) -> AuthenticatedUser:
    """
    Cryptographically verify a Supabase Access JWT via JWKS (ES256 / RS256),
    validating issuer, audience, expiration, and UUID subject claim.
    """
    cleaned_token = token.strip()
    if not cleaned_token:
        raise _unauthorized("Missing authentication token.")

    supabase_url = os.getenv("SUPABASE_URL", "").strip().rstrip("/")
    if not supabase_url:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Supabase authentication is not configured on the server.",
        )

    try:
        header = jwt.get_unverified_header(cleaned_token)
    except jwt.PyJWTError as error:
        raise _unauthorized("Malformed authentication token.") from error

    alg = header.get("alg")
    if not isinstance(alg, str) or alg not in SUPPORTED_JWT_ALGORITHMS:
        raise _unauthorized("Unsupported token signing algorithm.")

    jwks_url = (
        os.getenv("SUPABASE_JWKS_URL", "").strip()
        or f"{supabase_url}/auth/v1/.well-known/jwks.json"
    )
    expected_issuer = f"{supabase_url}/auth/v1"
    jwks_client = _get_jwks_client(jwks_url)

    try:
        signing_key = jwks_client.get_signing_key_from_jwt(cleaned_token)
    except jwt.PyJWKClientConnectionError as error:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Authentication verification keys are temporarily unavailable.",
        ) from error
    except jwt.PyJWKClientError as error:
        raise _unauthorized("Token signing key is invalid or unrecognized.") from error
    except jwt.PyJWTError as error:
        raise _unauthorized("Invalid authentication token header.") from error

    try:
        payload = jwt.decode(
            cleaned_token,
            signing_key.key,
            algorithms=list(SUPPORTED_JWT_ALGORITHMS),
            issuer=expected_issuer,
            audience="authenticated",
            leeway=10,
            options={
                "verify_signature": True,
                "verify_exp": True,
                "verify_iss": True,
                "verify_aud": True,
                "require": ["exp", "iss", "aud", "sub"],
            },
        )
    except jwt.ExpiredSignatureError as error:
        raise _unauthorized("Authentication token has expired.") from error
    except jwt.InvalidIssuerError as error:
        raise _unauthorized("Invalid token issuer.") from error
    except jwt.InvalidAudienceError as error:
        raise _unauthorized("Invalid token audience.") from error
    except jwt.PyJWTError as error:
        raise _unauthorized("Invalid authentication token.") from error

    raw_sub = payload.get("sub")
    if not isinstance(raw_sub, str) or not raw_sub.strip():
        raise _unauthorized("Token is missing a subject claim.")

    try:
        canonical_user_id = str(uuid.UUID(raw_sub.strip()))
    except ValueError as error:
        raise _unauthorized("Token subject claim is not a valid user UUID.") from error

    email_raw = payload.get("email")
    email = email_raw.strip() if isinstance(email_raw, str) and email_raw.strip() else None

    return AuthenticatedUser(
        user_id=canonical_user_id,
        is_authenticated=True,
        auth_mode="supabase_jwt",
        email=email,
    )


async def get_current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(_bearer_scheme),
    x_user_id: str | None = Header(default=None, alias="X-User-Id"),
) -> AsyncIterator[AuthenticatedUser]:
    """
    FastAPI request-scoped authentication dependency.
    - Production: strictly requires valid `Authorization: Bearer <jwt>` and rejects `X-User-Id`.
    - Development (`APP_ENV` in dev/test and `ALLOW_DEV_AUTH=true`): verifies JWT if supplied,
      or falls back cleanly to validated `X-User-Id` / `local_default`.
    """
    dev_mode = is_development_mode()

    if credentials is not None:
        if credentials.scheme.lower() != "bearer" or not credentials.credentials.strip():
            raise _unauthorized("Invalid Authorization header scheme; expected Bearer token.")
        if not dev_mode and x_user_id is not None and x_user_id.strip():
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Client-supplied X-User-Id header is disabled outside development mode.",
            )
        user = verify_supabase_jwt(credentials.credentials)
        reset_token = _request_user_jwt.set(credentials.credentials.strip())
        reset_storage = _request_storage_path.set(None)
        try:
            yield user
        finally:
            _request_storage_path.reset(reset_storage)
            _request_user_jwt.reset(reset_token)
        return

    if not dev_mode:
        if x_user_id is not None and x_user_id.strip():
            raise _unauthorized(
                "Authentication required. Client-supplied X-User-Id is disabled outside development mode."
            )
        raise _unauthorized("Authentication required. Provide a valid Bearer token.")

    dev_user_id = (
        validate_identifier(x_user_id, "X-User-Id")
        if x_user_id and x_user_id.strip()
        else "local_default"
    )
    reset_token = _request_user_jwt.set(None)
    reset_storage = _request_storage_path.set(None)
    try:
        yield AuthenticatedUser(
            user_id=dev_user_id,
            is_authenticated=False,
            auth_mode="development",
        )
    finally:
        _request_storage_path.reset(reset_storage)
        _request_user_jwt.reset(reset_token)
