"""Repository for settlements and payout profiles."""

from typing import Any

import asyncpg


async def bulk_create_settlements(
    conn: asyncpg.Connection,
    session_id: str,
    final_amounts: dict[str, int],
) -> None:
    """Insert or replace finalized settlement records for all participants."""
    for participant_id, amount_paise in final_amounts.items():
        await conn.execute(
            """
            INSERT INTO public.participant_settlements (
              participant_id, session_id, final_amount_paise, pay_preference, pay_status
            ) VALUES ($1, $2, $3, 'undecided', 'unpaid')
            ON CONFLICT (participant_id) DO UPDATE SET
              final_amount_paise = EXCLUDED.final_amount_paise,
              updated_at = now();
            """,
            participant_id,
            session_id,
            amount_paise,
        )


async def get_settlement(
    conn: asyncpg.Connection,
    participant_id: str,
) -> dict[str, Any] | None:
    """Fetch settlement row by participant_id."""
    row = await conn.fetchrow(
        "SELECT * FROM public.participant_settlements WHERE participant_id = $1;",
        participant_id,
    )
    return dict(row) if row else None


async def update_pay_preference(
    conn: asyncpg.Connection,
    participant_id: str,
    preference: str,
) -> dict[str, Any]:
    """Update participant's payment preference."""
    row = await conn.fetchrow(
        """
        UPDATE public.participant_settlements
        SET pay_preference = $2, updated_at = now()
        WHERE participant_id = $1
        RETURNING *;
        """,
        participant_id,
        preference,
    )
    if not row:
        raise RuntimeError("Settlement record not found.")
    return dict(row)


async def update_pay_status(
    conn: asyncpg.Connection,
    participant_id: str,
    status: str,
) -> dict[str, Any]:
    """Update participant's payment status."""
    row = await conn.fetchrow(
        """
        UPDATE public.participant_settlements
        SET pay_status = $2, updated_at = now()
        WHERE participant_id = $1
        RETURNING *;
        """,
        participant_id,
        status,
    )
    if not row:
        raise RuntimeError("Settlement record not found.")
    return dict(row)


async def list_active_payout_profiles(
    conn: asyncpg.Connection,
    user_id: str,
) -> list[dict[str, Any]]:
    """Fetch all active payout UPI profiles for user ordered by position (0..4)."""
    rows = await conn.fetch(
        """
        SELECT id, user_id, upi_id_encrypted, upi_id_bidx, position, is_active
        FROM public.user_payout_profiles
        WHERE user_id = $1 AND is_active = true
        ORDER BY position ASC;
        """,
        user_id,
    )
    return [dict(r) for r in rows]


async def replace_payout_profiles(
    conn: asyncpg.Connection,
    user_id: str,
    entries: list[tuple[int, bytes, str]],
) -> list[dict[str, Any]]:
    """Atomically replace all active payout UPI profiles (1..5) for a user."""
    await conn.execute(
        "UPDATE public.user_payout_profiles SET is_active = false WHERE user_id = $1 AND is_active = true;",
        user_id,
    )
    created: list[dict[str, Any]] = []
    for position, upi_encrypted, upi_bidx in entries:
        row = await conn.fetchrow(
            """
            INSERT INTO public.user_payout_profiles (
              user_id, upi_id_encrypted, upi_id_bidx, position, is_active
            ) VALUES ($1, $2, $3, $4, true)
            RETURNING id, user_id, upi_id_encrypted, upi_id_bidx, position, is_active;
            """,
            user_id,
            upi_encrypted,
            upi_bidx,
            position,
        )
        if not row:
            raise RuntimeError("Failed to create payout profile.")
        created.append(dict(row))
    return created


async def append_payout_upi_if_new(
    conn: asyncpg.Connection,
    user_id: str,
    upi_encrypted: bytes,
    upi_bidx: str,
) -> bool:
    """Append a custom UPI ID to user_payout_profiles if not already active and count < 5."""
    rows = await list_active_payout_profiles(conn, user_id)
    if any(r.get("upi_id_bidx") == upi_bidx for r in rows):
        return False
    if len(rows) >= 5:
        return False
    next_position = max((int(r.get("position", 0)) for r in rows), default=-1) + 1
    await conn.execute(
        """
        INSERT INTO public.user_payout_profiles (
          user_id, upi_id_encrypted, upi_id_bidx, position, is_active
        ) VALUES ($1, $2, $3, $4, true);
        """,
        user_id,
        upi_encrypted,
        upi_bidx,
        next_position,
    )
    return True


async def upsert_session_payout_method(
    conn: asyncpg.Connection,
    session_id: str,
    method_type: str,
    value_encrypted: bytes,
    value_bidx: str,
) -> None:
    """Persist the single FLE-encrypted payout method chosen for a finalized session."""
    await conn.execute(
        """
        INSERT INTO public.session_payout_methods (
          session_id, method_type, value_encrypted, value_bidx
        ) VALUES ($1, $2::public.payout_method_type, $3, $4)
        ON CONFLICT (session_id) DO UPDATE SET
          method_type = EXCLUDED.method_type,
          value_encrypted = EXCLUDED.value_encrypted,
          value_bidx = EXCLUDED.value_bidx,
          updated_at = now();
        """,
        session_id,
        method_type,
        value_encrypted,
        value_bidx,
    )


async def get_session_payout_method(
    conn: asyncpg.Connection,
    session_id: str,
) -> dict[str, Any] | None:
    """Fetch the single FLE-encrypted payout method configured for a session."""
    row = await conn.fetchrow(
        """
        SELECT session_id, method_type, value_encrypted, value_bidx
        FROM public.session_payout_methods
        WHERE session_id = $1;
        """,
        session_id,
    )
    return dict(row) if row else None
