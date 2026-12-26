"""Repository for session invites and participant joins/removals."""

from datetime import datetime
from typing import Any

import asyncpg

_INVITE_COLUMNS = (
    "id, session_id, token_hash, created_by, expires_at, "
    "is_revoked, target_item_id, target_participant_id, max_uses, use_count, created_at"
)
_PARTICIPANT_COLUMNS = (
    "id, session_id, user_id, role, display_name, "
    "selection_completed_at, joined_at, accepted_at, phone_number_bidx"
)


async def create_invite(
    conn: asyncpg.Connection,
    session_id: str,
    token_hash: str,
    created_by: str,
    expires_at: datetime,
    *,
    target_item_id: str | None = None,
    target_participant_id: str | None = None,
    max_uses: int | None = None,
) -> dict[str, Any]:
    """Store hashed session or ticket-slot invite token."""
    row = await conn.fetchrow(
        f"""
        INSERT INTO public.session_invites (
          session_id, token_hash, created_by, expires_at,
          target_item_id, target_participant_id, max_uses
        ) VALUES ($1, $2, $3, $4, $5, $6, $7)
        RETURNING {_INVITE_COLUMNS};
        """,  # noqa: S608
        session_id,
        token_hash,
        created_by,
        expires_at,
        target_item_id,
        target_participant_id,
        max_uses,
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
        f"""
        SELECT {_INVITE_COLUMNS} FROM public.session_invites
        WHERE token_hash = $1
          AND is_revoked = false
          AND expires_at > now();
        """,  # noqa: S608
        token_hash,
    )
    return dict(row) if row else None


async def lock_active_invite(
    conn: asyncpg.Connection,
    token_hash: str,
) -> dict[str, Any] | None:
    """Lock and return a valid, non-expired, non-revoked invite row FOR UPDATE."""
    row = await conn.fetchrow(
        f"""
        SELECT {_INVITE_COLUMNS} FROM public.session_invites
        WHERE token_hash = $1
          AND is_revoked = false
          AND expires_at > now()
        FOR UPDATE;
        """,  # noqa: S608
        token_hash,
    )
    return dict(row) if row else None


async def increment_invite_use_count(
    conn: asyncpg.Connection,
    invite_id: str,
) -> None:
    """Atomically increment invite use_count and revoke once max_uses is reached."""
    await conn.execute(
        """
        UPDATE public.session_invites
        SET use_count = use_count + 1,
            is_revoked = CASE
              WHEN max_uses IS NOT NULL AND use_count + 1 >= max_uses THEN true
              ELSE is_revoked
            END
        WHERE id = $1;
        """,
        invite_id,
    )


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
    *,
    accepted: bool = True,
) -> dict[str, Any]:
    """Add a new authenticated participant to a session."""
    row = await conn.fetchrow(
        f"""
        INSERT INTO public.session_participants (
          session_id, user_id, role, display_name, accepted_at
        ) VALUES ($1, $2, 'participant', $3, CASE WHEN $4 THEN now() ELSE NULL END)
        RETURNING {_PARTICIPANT_COLUMNS};
        """,  # noqa: S608
        session_id,
        user_id,
        display_name,
        accepted,
    )
    if not row:
        raise RuntimeError("Failed to add participant.")
    return dict(row)


async def accept_participant_invitation(
    conn: asyncpg.Connection,
    session_id: str,
    user_id: str,
) -> dict[str, Any] | None:
    """Idempotently mark an invited participant as having accepted the split."""
    row = await conn.fetchrow(
        f"""
        UPDATE public.session_participants
        SET accepted_at = COALESCE(accepted_at, now())
        WHERE session_id = $1 AND user_id = $2
        RETURNING {_PARTICIPANT_COLUMNS};
        """,  # noqa: S608
        session_id,
        user_id,
    )
    return dict(row) if row else None


async def get_placeholder_by_phone_bidx(
    conn: asyncpg.Connection,
    session_id: str,
    phone_number_bidx: str,
) -> dict[str, Any] | None:
    """Return an existing placeholder row for the given session and phone blind index."""
    row = await conn.fetchrow(
        f"""
        SELECT {_PARTICIPANT_COLUMNS} FROM public.session_participants
        WHERE session_id = $1
          AND user_id IS NULL
          AND phone_number_bidx = $2
        LIMIT 1;
        """,  # noqa: S608
        session_id,
        phone_number_bidx,
    )
    return dict(row) if row else None


async def add_placeholder_participant(
    conn: asyncpg.Connection,
    session_id: str,
    display_name: str,
    *,
    phone_number_bidx: str | None = None,
) -> dict[str, Any]:
    """Add a host-created placeholder participant (user_id IS NULL, blind-indexed phone only)."""
    # Placeholders are marked selection_completed_at = now() so they never block auto-advance.
    row = await conn.fetchrow(
        f"""
        INSERT INTO public.session_participants (
          session_id, user_id, role, display_name, selection_completed_at, phone_number_bidx
        ) VALUES ($1, NULL, 'participant', $2, now(), $3)
        ON CONFLICT (session_id, phone_number_bidx)
          WHERE user_id IS NULL AND phone_number_bidx IS NOT NULL
        DO NOTHING
        RETURNING {_PARTICIPANT_COLUMNS};
        """,  # noqa: S608
        session_id,
        display_name,
        phone_number_bidx,
    )
    if row:
        return dict(row)
    if phone_number_bidx is not None:
        existing = await get_placeholder_by_phone_bidx(
            conn,
            session_id,
            phone_number_bidx,
        )
        if existing is not None:
            return existing
    raise RuntimeError("Failed to add placeholder participant.")


async def claim_placeholders_by_phone_bidx(
    conn: asyncpg.Connection,
    user_id: str,
    phone_bidx: str,
) -> int:
    """Auto-link pending non-cancelled placeholders matching user's phone blind index."""
    rows = await conn.fetch(
        """
        UPDATE public.session_participants sp
        SET user_id = $1,
            phone_number_bidx = NULL
        FROM public.sessions s
        WHERE s.id = sp.session_id
          AND s.status <> 'cancelled'
          AND sp.user_id IS NULL
          AND sp.role = 'participant'
          AND sp.phone_number_bidx = $2
          AND NOT EXISTS (
            SELECT 1 FROM public.session_participants existing
            WHERE existing.session_id = sp.session_id
              AND existing.user_id = $1
          )
        RETURNING sp.id;
        """,
        user_id,
        phone_bidx,
    )
    return len(rows)


async def claim_placeholder_participant(
    conn: asyncpg.Connection,
    session_id: str,
    placeholder_id: str,
    user_id: str,
    display_name: str,
) -> dict[str, Any] | None:
    """Upgrade an unlinked placeholder row to an authenticated participant."""
    row = await conn.fetchrow(
        f"""
        UPDATE public.session_participants
        SET user_id = $3,
            display_name = $4,
            phone_number_bidx = NULL,
            selection_completed_at = NULL,
            accepted_at = COALESCE(accepted_at, now())
        WHERE session_id = $1
          AND id = $2
          AND user_id IS NULL
          AND role = 'participant'
        RETURNING {_PARTICIPANT_COLUMNS};
        """,  # noqa: S608
        session_id,
        placeholder_id,
        user_id,
        display_name,
    )
    return dict(row) if row else None


async def transfer_participant_claims(
    conn: asyncpg.Connection,
    session_id: str,
    from_participant_id: str,
    to_participant_id: str,
) -> None:
    """Copy claims from a placeholder participant to an existing authenticated participant."""
    await conn.execute(
        """
        INSERT INTO public.item_claims (session_id, item_id, participant_id, source)
        SELECT session_id, item_id, $3, source
        FROM public.item_claims
        WHERE session_id = $1 AND participant_id = $2
        ON CONFLICT (item_id, participant_id) DO NOTHING;
        """,
        session_id,
        from_participant_id,
        to_participant_id,
    )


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
