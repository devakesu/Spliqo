"""Repository for Phase 4 Multi-Expense Events, members, invites, and settlements.

All SQL is parameterized (zero f-strings on inputs) and uses explicit column lists.
No authorization decisions happen here; services verify membership/ownership first.
"""

from datetime import datetime
from typing import Any

import asyncpg

_EVENT_COLUMNS = (
    "id, title, icon_key, created_by, status, simplify_debts, "
    "settled_at, created_at, updated_at"
)
_EVENT_MEMBER_COLUMNS = (
    "id, event_id, user_id, role, display_name, phone_number_bidx, "
    "is_active, joined_at, updated_at"
)
_EVENT_SETTLEMENT_COLUMNS = (
    "id, event_id, from_member_id, to_member_id, from_user_id, to_user_id, "
    "from_name, to_name, amount_paise, pay_status, marked_pending_at, "
    "confirmed_at, created_at, updated_at"
)


async def create_event(
    conn: asyncpg.Connection,
    *,
    title: str,
    icon_key: str,
    created_by: str,
    simplify_debts: bool,
) -> dict[str, Any]:
    row = await conn.fetchrow(
        f"""
        INSERT INTO public.events (title, icon_key, created_by, status, simplify_debts)
        VALUES ($1, $2, $3, 'open', $4)
        RETURNING {_EVENT_COLUMNS};
        """,  # noqa: S608
        title,
        icon_key,
        created_by,
        simplify_debts,
    )
    if not row:
        raise RuntimeError("Failed to insert event.")
    return dict(row)


async def get_event_by_id(
    conn: asyncpg.Connection,
    event_id: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"SELECT {_EVENT_COLUMNS} FROM public.events WHERE id = $1;",  # noqa: S608
        event_id,
    )
    return dict(row) if row else None


async def lock_event_for_share(
    conn: asyncpg.Connection,
    event_id: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"SELECT {_EVENT_COLUMNS} FROM public.events WHERE id = $1 FOR SHARE;",  # noqa: S608
        event_id,
    )
    return dict(row) if row else None


async def lock_event_for_update(
    conn: asyncpg.Connection,
    event_id: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"SELECT {_EVENT_COLUMNS} FROM public.events WHERE id = $1 FOR UPDATE;",  # noqa: S608
        event_id,
    )
    return dict(row) if row else None


async def count_events_by_creator(conn: asyncpg.Connection, user_id: str) -> int:
    val = await conn.fetchval(
        "SELECT count(*)::int FROM public.events WHERE created_by = $1 AND status <> 'cancelled';",
        user_id,
    )
    return int(val or 0)


async def list_events_for_user(
    conn: asyncpg.Connection,
    user_id: str,
    *,
    limit: int = 100,
) -> list[dict[str, Any]]:
    rows = await conn.fetch(
        """
        SELECT DISTINCT e.id, e.title, e.icon_key, e.created_by, e.status,
               e.simplify_debts, e.settled_at, e.created_at, e.updated_at
        FROM public.events e
        LEFT JOIN public.event_members em
          ON em.event_id = e.id AND em.is_active = true
        WHERE e.status <> 'cancelled'
          AND (e.created_by = $1 OR em.user_id = $1)
        ORDER BY e.updated_at DESC
        LIMIT $2;
        """,
        user_id,
        limit,
    )
    return [dict(r) for r in rows]


async def update_event_fields(
    conn: asyncpg.Connection,
    event_id: str,
    *,
    title: str | None = None,
    icon_key: str | None = None,
    simplify_debts: bool | None = None,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"""
        UPDATE public.events
        SET title = COALESCE($2, title),
            icon_key = COALESCE($3, icon_key),
            simplify_debts = COALESCE($4, simplify_debts)
        WHERE id = $1
        RETURNING {_EVENT_COLUMNS};
        """,  # noqa: S608
        event_id,
        title,
        icon_key,
        simplify_debts,
    )
    return dict(row) if row else None


async def update_event_status(
    conn: asyncpg.Connection,
    event_id: str,
    *,
    expected_status: str,
    new_status: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"""
        UPDATE public.events
        SET status = $3::public.event_status,
            settled_at = CASE
              WHEN $3::public.event_status = 'settled'::public.event_status THEN now()
              ELSE NULL
            END
        WHERE id = $1 AND status = $2::public.event_status
        RETURNING {_EVENT_COLUMNS};
        """,  # noqa: S608
        event_id,
        expected_status,
        new_status,
    )
    return dict(row) if row else None


async def add_event_member(
    conn: asyncpg.Connection,
    *,
    event_id: str,
    user_id: str | None,
    role: str,
    display_name: str,
    phone_number_bidx: str | None = None,
) -> dict[str, Any]:
    row = await conn.fetchrow(
        f"""
        INSERT INTO public.event_members (
          event_id, user_id, role, display_name, phone_number_bidx, is_active
        )
        VALUES ($1, $2, $3::public.participant_role, $4, $5, true)
        RETURNING {_EVENT_MEMBER_COLUMNS};
        """,  # noqa: S608
        event_id,
        user_id,
        role,
        display_name,
        phone_number_bidx,
    )
    if not row:
        raise RuntimeError("Failed to insert event member.")
    return dict(row)


async def list_event_members(
    conn: asyncpg.Connection,
    event_id: str,
    *,
    active_only: bool = True,
) -> list[dict[str, Any]]:
    if active_only:
        rows = await conn.fetch(
            f"""
            SELECT {_EVENT_MEMBER_COLUMNS}
            FROM public.event_members
            WHERE event_id = $1 AND is_active = true
            ORDER BY role ASC, joined_at ASC;
            """,  # noqa: S608
            event_id,
        )
    else:
        rows = await conn.fetch(
            f"""
            SELECT {_EVENT_MEMBER_COLUMNS}
            FROM public.event_members
            WHERE event_id = $1
            ORDER BY is_active DESC, role ASC, joined_at ASC;
            """,  # noqa: S608
            event_id,
        )
    return [dict(r) for r in rows]


async def list_event_members_for_events(
    conn: asyncpg.Connection,
    event_ids: list[str],
) -> list[dict[str, Any]]:
    if not event_ids:
        return []
    rows = await conn.fetch(
        f"""
        SELECT {_EVENT_MEMBER_COLUMNS}
        FROM public.event_members
        WHERE event_id = ANY($1::uuid[]) AND is_active = true
        ORDER BY role ASC, joined_at ASC;
        """,  # noqa: S608
        event_ids,
    )
    return [dict(r) for r in rows]


async def get_active_member_by_user(
    conn: asyncpg.Connection,
    event_id: str,
    user_id: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"""
        SELECT {_EVENT_MEMBER_COLUMNS}
        FROM public.event_members
        WHERE event_id = $1 AND user_id = $2 AND is_active = true;
        """,  # noqa: S608
        event_id,
        user_id,
    )
    return dict(row) if row else None


async def get_active_member_by_phone_bidx(
    conn: asyncpg.Connection,
    event_id: str,
    phone_bidx: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"""
        SELECT {_EVENT_MEMBER_COLUMNS}
        FROM public.event_members
        WHERE event_id = $1 AND phone_number_bidx = $2 AND is_active = true
        LIMIT 1;
        """,  # noqa: S608
        event_id,
        phone_bidx,
    )
    return dict(row) if row else None


async def link_placeholder_event_member(
    conn: asyncpg.Connection,
    *,
    member_id: str,
    user_id: str,
    display_name: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"""
        UPDATE public.event_members
        SET user_id = $2, display_name = $3
        WHERE id = $1 AND user_id IS NULL AND is_active = true
        RETURNING {_EVENT_MEMBER_COLUMNS};
        """,  # noqa: S608
        member_id,
        user_id,
        display_name,
    )
    return dict(row) if row else None


async def deactivate_event_member(
    conn: asyncpg.Connection,
    event_id: str,
    member_id: str,
) -> bool:
    result = await conn.execute(
        """
        UPDATE public.event_members
        SET is_active = false
        WHERE id = $1 AND event_id = $2 AND role <> 'host' AND is_active = true;
        """,
        member_id,
        event_id,
    )
    return result.endswith("1")


async def create_event_invite(
    conn: asyncpg.Connection,
    *,
    event_id: str,
    created_by: str,
    token_hash: str,
    expires_at: datetime,
    max_uses: int | None = None,
) -> dict[str, Any]:
    row = await conn.fetchrow(
        """
        INSERT INTO public.event_invites (event_id, created_by, token_hash, expires_at, max_uses)
        VALUES ($1, $2, $3, $4, $5)
        RETURNING id, event_id, expires_at, max_uses, use_count, created_at;
        """,
        event_id,
        created_by,
        token_hash,
        expires_at,
        max_uses,
    )
    if not row:
        raise RuntimeError("Failed to create event invite.")
    return dict(row)


async def get_event_invite_by_hash(
    conn: asyncpg.Connection,
    token_hash: str,
    *,
    for_update: bool = False,
) -> dict[str, Any] | None:
    suffix = " FOR UPDATE" if for_update else ""
    row = await conn.fetchrow(
        f"""
        SELECT id, event_id, created_by, token_hash, expires_at, revoked_at,
               max_uses, use_count, created_at
        FROM public.event_invites
        WHERE token_hash = $1{suffix};
        """,  # noqa: S608
        token_hash,
    )
    return dict(row) if row else None


async def increment_event_invite_use(
    conn: asyncpg.Connection,
    invite_id: str,
) -> None:
    await conn.execute(
        "UPDATE public.event_invites SET use_count = use_count + 1 WHERE id = $1;",
        invite_id,
    )


async def list_sessions_for_events(
    conn: asyncpg.Connection,
    event_ids: list[str],
) -> list[dict[str, Any]]:
    if not event_ids:
        return []
    rows = await conn.fetch(
        """
        SELECT id, host_id, title, category, event_id, total_paise, subtotal_paise,
               status, bill_metadata, created_at, updated_at
        FROM public.sessions
        WHERE event_id = ANY($1::uuid[]) AND status <> 'cancelled'
        ORDER BY created_at DESC;
        """,
        event_ids,
    )
    return [dict(r) for r in rows]


async def lock_event_sessions_for_update(
    conn: asyncpg.Connection,
    event_id: str,
) -> list[dict[str, Any]]:
    # Global lock order: sessions locked in ascending UUID order after locking event.
    rows = await conn.fetch(
        """
        SELECT id, host_id, title, category, event_id, total_paise, subtotal_paise,
               status, bill_metadata, created_at, updated_at
        FROM public.sessions
        WHERE event_id = $1 AND status <> 'cancelled'
        ORDER BY id ASC
        FOR UPDATE;
        """,
        event_id,
    )
    return [dict(r) for r in rows]


async def list_session_participants_batch(
    conn: asyncpg.Connection,
    session_ids: list[str],
) -> list[dict[str, Any]]:
    if not session_ids:
        return []
    rows = await conn.fetch(
        """
        SELECT id, session_id, user_id, role, display_name, phone_number_bidx
        FROM public.session_participants
        WHERE session_id = ANY($1::uuid[])
        ORDER BY joined_at ASC;
        """,
        session_ids,
    )
    return [dict(r) for r in rows]


async def list_participant_settlements_batch(
    conn: asyncpg.Connection,
    session_ids: list[str],
) -> list[dict[str, Any]]:
    if not session_ids:
        return []
    rows = await conn.fetch(
        """
        SELECT session_id, participant_id, final_amount_paise, pay_preference, pay_status
        FROM public.participant_settlements
        WHERE session_id = ANY($1::uuid[]);
        """,
        session_ids,
    )
    return [dict(r) for r in rows]


async def list_session_payers_batch(
    conn: asyncpg.Connection,
    session_ids: list[str],
) -> list[dict[str, Any]]:
    if not session_ids:
        return []
    rows = await conn.fetch(
        """
        SELECT id, session_id, participant_id, paid_paise
        FROM public.session_payers
        WHERE session_id = ANY($1::uuid[]);
        """,
        session_ids,
    )
    return [dict(r) for r in rows]


async def replace_event_settlements(
    conn: asyncpg.Connection,
    event_id: str,
    settlements: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    await conn.execute(
        "DELETE FROM public.event_settlements WHERE event_id = $1;",
        event_id,
    )
    if not settlements:
        return []
    rows = await conn.fetch(
        f"""
        INSERT INTO public.event_settlements (
          event_id, from_member_id, to_member_id, from_user_id, to_user_id,
          from_name, to_name, amount_paise, pay_status
        )
        SELECT $1,
               x.from_member_id,
               x.to_member_id,
               x.from_user_id,
               x.to_user_id,
               x.from_name,
               x.to_name,
               x.amount_paise,
               'unpaid'::public.pay_status
        FROM unnest(
          $2::uuid[], $3::uuid[], $4::uuid[], $5::uuid[],
          $6::text[], $7::text[], $8::bigint[]
        ) AS x(
          from_member_id, to_member_id, from_user_id, to_user_id,
          from_name, to_name, amount_paise
        )
        RETURNING {_EVENT_SETTLEMENT_COLUMNS};
        """,  # noqa: S608
        event_id,
        [s["from_member_id"] for s in settlements],
        [s["to_member_id"] for s in settlements],
        [s["from_user_id"] for s in settlements],
        [s["to_user_id"] for s in settlements],
        [s["from_name"] for s in settlements],
        [s["to_name"] for s in settlements],
        [int(s["amount_paise"]) for s in settlements],
    )
    return [dict(r) for r in rows]


async def list_event_settlements(
    conn: asyncpg.Connection,
    event_id: str,
) -> list[dict[str, Any]]:
    rows = await conn.fetch(
        f"""
        SELECT {_EVENT_SETTLEMENT_COLUMNS}
        FROM public.event_settlements
        WHERE event_id = $1
        ORDER BY amount_paise DESC, from_name ASC, to_name ASC;
        """,  # noqa: S608
        event_id,
    )
    return [dict(r) for r in rows]


async def list_event_settlements_batch(
    conn: asyncpg.Connection,
    event_ids: list[str],
) -> list[dict[str, Any]]:
    if not event_ids:
        return []
    rows = await conn.fetch(
        f"""
        SELECT {_EVENT_SETTLEMENT_COLUMNS}
        FROM public.event_settlements
        WHERE event_id = ANY($1::uuid[]);
        """,  # noqa: S608
        event_ids,
    )
    return [dict(r) for r in rows]


async def get_event_settlement(
    conn: asyncpg.Connection,
    event_id: str,
    settlement_id: str,
    *,
    for_update: bool = False,
) -> dict[str, Any] | None:
    suffix = " FOR UPDATE" if for_update else ""
    row = await conn.fetchrow(
        f"""
        SELECT {_EVENT_SETTLEMENT_COLUMNS}
        FROM public.event_settlements
        WHERE event_id = $1 AND id = $2{suffix};
        """,  # noqa: S608
        event_id,
        settlement_id,
    )
    return dict(row) if row else None


async def update_event_settlement_status(
    conn: asyncpg.Connection,
    settlement_id: str,
    *,
    expected_status: str,
    new_status: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"""
        UPDATE public.event_settlements
        SET pay_status = $3::public.pay_status,
            marked_pending_at = CASE
              WHEN $3::public.pay_status = 'pending'::public.pay_status THEN now()
              WHEN $3::public.pay_status = 'unpaid'::public.pay_status THEN NULL
              ELSE marked_pending_at
            END,
            confirmed_at = CASE
              WHEN $3::public.pay_status = 'paid'::public.pay_status THEN now()
              ELSE NULL
            END
        WHERE id = $1 AND pay_status = $2::public.pay_status
        RETURNING {_EVENT_SETTLEMENT_COLUMNS};
        """,  # noqa: S608
        settlement_id,
        expected_status,
        new_status,
    )
    return dict(row) if row else None


async def count_non_unpaid_event_settlements(
    conn: asyncpg.Connection,
    event_id: str,
) -> int:
    val = await conn.fetchval(
        """
        SELECT count(*)::int
        FROM public.event_settlements
        WHERE event_id = $1 AND pay_status <> 'unpaid';
        """,
        event_id,
    )
    return int(val or 0)


async def count_unpaid_or_pending_event_settlements(
    conn: asyncpg.Connection,
    event_id: str,
) -> int:
    val = await conn.fetchval(
        """
        SELECT count(*)::int
        FROM public.event_settlements
        WHERE event_id = $1 AND pay_status <> 'paid';
        """,
        event_id,
    )
    return int(val or 0)


async def link_placeholder_in_event_sessions(
    conn: asyncpg.Connection,
    *,
    event_id: str,
    phone_bidx: str,
    user_id: str,
    display_name: str,
) -> int:
    """Link matching placeholder participant rows in all non-cancelled sessions of an event."""
    result = await conn.execute(
        """
        UPDATE public.session_participants sp
        SET user_id = $3,
            display_name = $4,
            accepted_at = COALESCE(sp.accepted_at, now())
        FROM public.sessions s
        WHERE s.id = sp.session_id
          AND s.event_id = $1
          AND s.status <> 'cancelled'
          AND sp.user_id IS NULL
          AND sp.phone_number_bidx = $2
          AND NOT EXISTS (
            SELECT 1
            FROM public.session_participants sp2
            WHERE sp2.session_id = sp.session_id
              AND sp2.user_id = $3
          );
        """,
        event_id,
        phone_bidx,
        user_id,
        display_name,
    )
    parts = result.split()
    return int(parts[-1]) if parts and parts[-1].isdigit() else 0
