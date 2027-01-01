"""Database-backed per-user API rate limiting via Supabase PostgREST RPC."""

from dataclasses import dataclass
import logging
import os

from fastapi import Depends, HTTPException, status
import httpx

from auth import (
    AuthenticatedUser,
    get_current_request_jwt,
    get_current_user,
    is_development_mode,
)

logger = logging.getLogger(__name__)

_RATE_LIMIT_TIMEOUT = httpx.Timeout(connect=5.0, read=10.0, write=10.0, pool=5.0)
_DAILY_WINDOW_SECONDS = 86400


@dataclass(frozen=True)
class RateLimitPolicy:
    """Burst and daily quota configuration for an endpoint group."""

    bucket: str
    max_requests: int
    window_seconds: int
    daily_max_requests: int
    daily_window_seconds: int = _DAILY_WINDOW_SECONDS


RATE_LIMIT_POLICIES: dict[str, RateLimitPolicy] = {
    "ai_heavy": RateLimitPolicy(
        bucket="ai_heavy",
        max_requests=6,
        window_seconds=300,
        daily_max_requests=40,
    ),
    "ai_chat": RateLimitPolicy(
        bucket="ai_chat",
        max_requests=15,
        window_seconds=300,
        daily_max_requests=150,
    ),
    "rag_index": RateLimitPolicy(
        bucket="rag_index",
        max_requests=10,
        window_seconds=600,
        daily_max_requests=50,
    ),
}


def is_rate_limiting_enabled() -> bool:
    """
    Determine whether persistent Supabase rate limiting is active.
    - Non-development / Production / Vercel Preview: ALWAYS enabled (fail closed).
      RATE_LIMIT_ENABLED=false cannot disable enforcement outside local dev.
    - Local development (`is_development_mode()`): disabled by default for offline
      workflows unless explicitly enabled via RATE_LIMIT_ENABLED=true.
    """
    if not is_development_mode():
        return True
    raw = os.getenv("RATE_LIMIT_ENABLED", "").strip().lower()
    return raw in {"1", "true", "yes", "on"}


def _parse_rpc_result(payload: object) -> tuple[bool, int, int]:
    row = payload
    if isinstance(payload, list):
        if len(payload) != 1:
            raise ValueError("Unexpected row count from rate-limit RPC.")
        row = payload[0]

    if not isinstance(row, dict):
        raise ValueError("Malformed response structure from rate-limit RPC.")

    allowed = row.get("allowed")
    remaining = row.get("remaining")
    retry_after = row.get("retry_after_seconds")

    if (
        not isinstance(allowed, bool)
        or not isinstance(remaining, int)
        or isinstance(remaining, bool)
        or not isinstance(retry_after, int)
        or isinstance(retry_after, bool)
    ):
        raise ValueError("Invalid field types in rate-limit RPC response.")

    return allowed, max(0, remaining), max(0, retry_after)


async def consume_user_rate_limit(bucket: str) -> tuple[bool, int, int]:
    """
    Invoke `public.consume_rate_limit` via Supabase PostgREST using caller JWT.
    Never exposes tokens or SQL errors and always fails closed on DB/HTTP errors.
    """
    policy = RATE_LIMIT_POLICIES.get(bucket)
    if policy is None:
        raise ValueError(f"Unknown rate-limit bucket: {bucket}")

    user_jwt = get_current_request_jwt()
    if not user_jwt or not user_jwt.strip():
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authenticated Bearer token is required.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    supabase_url = os.getenv("SUPABASE_URL", "").strip().rstrip("/")
    supabase_anon_key = os.getenv("SUPABASE_ANON_KEY", "").strip()
    if not supabase_url or not supabase_anon_key:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Rate limiting service is not configured on the server.",
        )

    rpc_url = f"{supabase_url}/rest/v1/rpc/consume_rate_limit"
    headers = {
        "apikey": supabase_anon_key,
        "Authorization": f"Bearer {user_jwt.strip()}",
        "Content-Type": "application/json",
    }
    body = {
        "p_bucket": policy.bucket,
        "p_max_requests": policy.max_requests,
        "p_window_seconds": policy.window_seconds,
        "p_daily_max_requests": policy.daily_max_requests,
        "p_daily_window_seconds": policy.daily_window_seconds,
    }

    try:
        async with httpx.AsyncClient(
            timeout=_RATE_LIMIT_TIMEOUT,
            follow_redirects=False,
            limits=httpx.Limits(max_keepalive_connections=0),
        ) as client:
            response = await client.post(rpc_url, json=body, headers=headers)
    except httpx.TimeoutException as error:
        logger.warning("Rate-limit check timed out (bucket=%s)", policy.bucket)
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Rate limit service timed out. Please retry shortly.",
        ) from error
    except httpx.TransportError as error:
        logger.warning("Rate-limit transport failure (bucket=%s)", policy.bucket)
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Rate limit service is temporarily unavailable. Please retry shortly.",
        ) from error

    if response.status_code in (401, 403):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Caller credentials were rejected during rate-limit verification.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    if response.status_code < 200 or response.status_code >= 300:
        logger.warning(
            "Rate-limit RPC failed (bucket=%s, status=%s)",
            policy.bucket,
            response.status_code,
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Rate limit verification failed. Please retry shortly.",
        )

    try:
        payload = response.json()
        return _parse_rpc_result(payload)
    except ValueError as error:
        logger.warning("Rate-limit RPC returned invalid payload (bucket=%s)", policy.bucket)
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Rate limit verification returned an unexpected response.",
        ) from error


async def enforce_rate_limit(bucket: str, current_user: AuthenticatedUser) -> None:
    """Enforce per-user quota if rate limiting is active, raising HTTP 429 when exceeded."""
    if not is_rate_limiting_enabled():
        return

    if not current_user.is_authenticated:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authenticated Bearer token is required for rate-limited endpoints.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    allowed, _remaining, retry_after_seconds = await consume_user_rate_limit(bucket)
    if not allowed:
        wait_seconds = max(1, retry_after_seconds)
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=(
                f"Study request limit reached for this feature. "
                f"Please wait {wait_seconds} seconds before trying again."
            ),
            headers={"Retry-After": str(wait_seconds)},
        )


def require_rate_limit(bucket: str):
    """FastAPI dependency factory securing an endpoint group with user auth + rate limits."""
    if bucket not in RATE_LIMIT_POLICIES:
        raise ValueError(f"Unknown rate-limit bucket: {bucket}")

    async def _rate_limit_dependency(
        current_user: AuthenticatedUser = Depends(get_current_user),
    ) -> AuthenticatedUser:
        await enforce_rate_limit(bucket=bucket, current_user=current_user)
        return current_user

    return _rate_limit_dependency
