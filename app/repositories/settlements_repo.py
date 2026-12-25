"""Repository for settlements and payout profiles."""

from typing import Any

import asyncpg

_SETTLEMENT_COLUMNS = (
    "participant_id, session_id, final_amount_paise, "
    "pay_preference, pay_status, updated_at"
)


async def bulk_create_settlements(
    conn: asyncpg.Connection,
    session_id: str,
    final_amounts: dict[str, int],
    *,
    auto_paid_participant_ids: set[str] | None = None,
) -> None:
    """Insert or replace finalized settlement records for all participants in one batch."""
    if not final_amounts:
        return
    paid_ids = auto_paid_participant_ids or set()
    participant_ids = list(final_amounts.keys())
    amounts = [final_amounts[pid] for pid in participant_ids]
    statuses = ["paid" if pid in paid_ids else "unpaid" for pid in participant_ids]
    await conn.execute(
        """
        INSERT INTO public.participant_settlements (
          participant_id, session_id, final_amount_paise, pay_preference, pay_status
        )
        SELECT x.participant_id, $1, x.amount_paise, 'undecided', x.pay_status::public.pay_status
        FROM unnest($2::uuid[], $3::bigint[], $4::text[])
          AS x(participant_id, amount_paise, pay_status)
        ON CONFLICT (participant_id) DO UPDATE SET
          final_amount_paise = EXCLUDED.final_amount_paise,
          pay_preference = 'undecided',
          pay_status = EXCLUDED.pay_status,
          updated_at = now();
        """,
        session_id,
        participant_ids,
        amounts,
        statuses,
    )


async def get_settlement(
    conn: asyncpg.Connection,
    participant_id: str,
) -> dict[str, Any] | None:
    """Fetch settlement row by participant_id."""
    row = await conn.fetchrow(
        f"SELECT {_SETTLEMENT_COLUMNS} FROM public.participant_settlements WHERE participant_id = $1;",  # noqa: S608
        participant_id,
    )
    return dict(row) if row else None


async def get_settlement_for_update(
    conn: asyncpg.Connection,
    participant_id: str,
) -> dict[str, Any] | None:
    """Lock and fetch settlement row FOR UPDATE (Section 8.7)."""
    row = await conn.fetchrow(
        f"SELECT {_SETTLEMENT_COLUMNS} FROM public.participant_settlements WHERE participant_id = $1 FOR UPDATE;",  # noqa: S608
        participant_id,
    )
    return dict(row) if row else None


async def count_non_host_active_settlements(
    conn: asyncpg.Connection,
    session_id: str,
) -> int:
    """Count non-host payable settlement rows that have left 'unpaid'."""
    count = await conn.fetchval(
        """
        SELECT count(*)
        FROM public.participant_settlements ps
        JOIN public.session_participants sp ON sp.id = ps.participant_id
        WHERE ps.session_id = $1
          AND sp.role <> 'host'
          AND COALESCE(ps.final_amount_paise, 0) > 0
          AND ps.pay_status <> 'unpaid';
        """,
        session_id,
    )
    return int(count or 0)


async def delete_session_settlements(
    conn: asyncpg.Connection,
    session_id: str,
) -> None:
    """Delete all settlement rows for a reopened session."""
    await conn.execute(
        "DELETE FROM public.participant_settlements WHERE session_id = $1;",
        session_id,
    )


async def delete_session_payout_method(
    conn: asyncpg.Connection,
    session_id: str,
) -> None:
    """Delete the stored session payout method when reopening a session."""
    await conn.execute(
        "DELETE FROM public.session_payout_methods WHERE session_id = $1;",
        session_id,
    )


async def update_pay_preference(
    conn: asyncpg.Connection,
    participant_id: str,
    preference: str,
) -> dict[str, Any]:
    """Update participant's payment preference."""
    row = await conn.fetchrow(
        f"""
        UPDATE public.participant_settlements
        SET pay_preference = $2, updated_at = now()
        WHERE participant_id = $1
        RETURNING {_SETTLEMENT_COLUMNS};
        """,  # noqa: S608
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
        f"""
        UPDATE public.participant_settlements
        SET pay_status = $2, updated_at = now()
        WHERE participant_id = $1
        RETURNING {_SETTLEMENT_COLUMNS};
        """,  # noqa: S608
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
    if not entries:
        return []
    positions = [entry[0] for entry in entries]
    encrypted_values = [entry[1] for entry in entries]
    bidx_values = [entry[2] for entry in entries]
    rows = await conn.fetch(
        """
        INSERT INTO public.user_payout_profiles (
          user_id, upi_id_encrypted, upi_id_bidx, position, is_active
        )
        SELECT $1, x.upi_id_encrypted, x.upi_id_bidx, x.position, true
        FROM unnest($2::bytea[], $3::text[], $4::int[])
          AS x(upi_id_encrypted, upi_id_bidx, position)
        RETURNING id, user_id, upi_id_encrypted, upi_id_bidx, position, is_active;
        """,
        user_id,
        encrypted_values,
        bidx_values,
        positions,
    )
    return [dict(r) for r in rows]


async def append_payout_upi_if_new(
    conn: asyncpg.Connection,
    user_id: str,
    upi_encrypted: bytes,
    upi_bidx: str,
) -> bool:
    """Append a custom UPI ID to user_payout_profiles safely under a user row lock."""
    # SECURITY/CONCURRENCY: Serialize slot allocation per user to avoid position races.
    await conn.fetchval(
        "SELECT id FROM public.user_profiles WHERE id = $1 FOR UPDATE;",
        user_id,
    )
    rows = await list_active_payout_profiles(conn, user_id)
    if any(r.get("upi_id_bidx") == upi_bidx for r in rows):
        return False
    used_positions = {int(r.get("position", 0)) for r in rows}
    free_positions = [pos for pos in range(5) if pos not in used_positions]
    if not free_positions:
        return False
    await conn.execute(
        """
        INSERT INTO public.user_payout_profiles (
          user_id, upi_id_encrypted, upi_id_bidx, position, is_active
        ) VALUES ($1, $2, $3, $4, true)
        ON CONFLICT DO NOTHING;
        """,
        user_id,
        upi_encrypted,
        upi_bidx,
        free_positions[0],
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
