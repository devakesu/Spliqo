"""Repository and helpers for backend-only Idempotency-Key replay (Section 8.7)."""

import hashlib
import json
import re
from typing import Any

import asyncpg

from app.core.errors import ConflictError, SpliqoBaseError

_IDEMPOTENCY_KEY_RE = re.compile(r"^[A-Za-z0-9._\-:]{1,128}$")


def validate_idempotency_key(raw: str | None) -> str | None:
    """Validate optional Idempotency-Key header value."""
    if raw is None:
        return None
    cleaned = raw.strip()
    if not cleaned:
        return None
    if not _IDEMPOTENCY_KEY_RE.match(cleaned):
        raise SpliqoBaseError(
            code="invalid_idempotency_key",
            message="Idempotency-Key must be 1..128 safe ASCII characters.",
            status_code=422,
        )
    return cleaned


def compute_request_hash(payload: Any) -> str:
    """Compute a deterministic SHA-256 hex digest for idempotency payload matching."""
    canonical = json.dumps(payload, sort_keys=True, separators=(",", ":"), default=str)
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


async def get_idempotency_record(
    conn: asyncpg.Connection,
    actor_id: str,
    idempotency_key: str,
    endpoint: str,
) -> dict[str, Any] | None:
    """Fetch an existing idempotency replay record for (actor_id, key, endpoint)."""
    row = await conn.fetchrow(
        """
        SELECT request_hash, status_code, response_body
        FROM public.idempotency_keys
        WHERE actor_id = $1
          AND idempotency_key = $2
          AND endpoint = $3;
        """,
        actor_id,
        idempotency_key,
        endpoint,
    )
    if not row:
        return None
    result = dict(row)
    body = result.get("response_body")
    if isinstance(body, str):
        result["response_body"] = json.loads(body)
    return result


def ensure_idempotency_hash_match(existing: dict[str, Any], request_hash: str) -> None:
    """Reject reuse of an Idempotency-Key with a different request payload."""
    if str(existing.get("request_hash")) != request_hash:
        raise ConflictError(
            "Idempotency-Key was already used with a different request payload.",
            code="idempotency_key_conflict",
        )


async def save_idempotency_record(
    conn: asyncpg.Connection,
    *,
    actor_id: str,
    idempotency_key: str,
    endpoint: str,
    request_hash: str,
    status_code: int,
    response_body: dict[str, Any],
) -> None:
    """Persist an idempotency replay response inside the caller's transaction."""
    await conn.execute(
        """
        INSERT INTO public.idempotency_keys
            (actor_id, idempotency_key, endpoint, request_hash, status_code, response_body)
        VALUES ($1, $2, $3, $4, $5, $6::jsonb)
        ON CONFLICT (actor_id, idempotency_key, endpoint) DO NOTHING;
        """,
        actor_id,
        idempotency_key,
        endpoint,
        request_hash,
        status_code,
        json.dumps(response_body, default=str),
    )
