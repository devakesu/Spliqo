"""Repository for session invites and participant joins/removals."""

from datetime import datetime
from typing import Any

import asyncpg


async def create_invite(
    conn: asyncpg.Connection,
    session_id: str,
    token_hash: str,
    created_by: str,
    expires_at: datetime,
) -> dict[str, Any]:
    """Store hashed session invite token."""
    row = await conn.fetchrow(
        """
        INSERT INTO public.session_invites (
          session_id, token_hash, created_by, expires_at
        ) VALUES ($1, $2, $3, $4)
        RETURNING *;
        """,
        session_id,
        token_hash,
        created_by,
        expires_at,
    )
    if not row:
        raise RuntimeError("Failed to create invite.")
    return dict(row)


async def get_active_invite(
    conn: asyncpg.Connection,
    token_hash: str,
) -> dict[str, Any] | None:
    """Find valid, non-expired, non-revoked invite by token hash."""
    row = await conn.fetchrow(
        """
        SELECT * FROM public.session_invites
        WHERE token_hash = $1
          AND is_revoked = false
          AND expires_at > now();
        """,
        token_hash,
    )
    return dict(row) if row else None


async def revoke_active_invites(
    conn: asyncpg.Connection,
    session_id: str,
) -> int:
    """Revoke all active invite tokens for a session and return revoked count."""
    rows = await conn.fetch(
        """
        UPDATE public.session_invites
        SET is_revoked = true
        WHERE session_id = $1 AND is_revoked = false
        RETURNING id;
        """,
        session_id,
    )
    return len(rows)


async def add_participant(
    conn: asyncpg.Connection,
    session_id: str,
    user_id: str,
    display_name: str,
) -> dict[str, Any]:
    """Add a new participant to a session."""
    row = await conn.fetchrow(
        """
        INSERT INTO public.session_participants (
          session_id, user_id, role, display_name
        ) VALUES ($1, $2, 'participant', $3)
        RETURNING *;
        """,
        session_id,
        user_id,
        display_name,
    )
    if not row:
        raise RuntimeError("Failed to add participant.")
    return dict(row)


async def count_participants(
    conn: asyncpg.Connection,
    session_id: str,
) -> int:
    """Return count of participants in a session."""
    count = await conn.fetchval(
        "SELECT count(*) FROM public.session_participants WHERE session_id = $1;",
        session_id,
    )
    return int(count or 0)


async def count_participants_progress(
    conn: asyncpg.Connection,
    session_id: str,
) -> tuple[int, int]:
    """Return (total_count, incomplete_count) for participants in a session."""
    row = await conn.fetchrow(
        """
        SELECT
          count(*)::int AS total_count,
          count(*) FILTER (WHERE selection_completed_at IS NULL)::int AS incomplete_count
        FROM public.session_participants
        WHERE session_id = $1;
        """,
        session_id,
    )
    if not row:
        return 0, 0
    return int(row["total_count"] or 0), int(row["incomplete_count"] or 0)


async def count_participant_claims(
    conn: asyncpg.Connection,
    session_id: str,
    participant_id: str,
) -> int:
    """Count claims held by a participant within a session."""
    count = await conn.fetchval(
        """
        SELECT count(*)
        FROM public.item_claims
        WHERE session_id = $1 AND participant_id = $2;
        """,
        session_id,
        participant_id,
    )
    return int(count or 0)


async def delete_participant(
    conn: asyncpg.Connection,
    session_id: str,
    participant_id: str,
) -> bool:
    """Delete a participant scoped to session_id (cascades their item_claims)."""
    deleted_id = await conn.fetchval(
        """
        DELETE FROM public.session_participants
        WHERE session_id = $1 AND id = $2
        RETURNING id;
        """,
        session_id,
        participant_id,
    )
    return deleted_id is not None
