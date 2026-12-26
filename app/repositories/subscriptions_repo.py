"""Repository for recurring subscription templates, members, spawned cycles, and nudges.

SECURITY & CONCURRENCY INVARIANTS:
- Parameterized SQL only; explicit column lists (never SELECT *).
- Multi-session locks ALWAYS acquire in ascending session UUID order (STANDARDS.md §8.7).
- `phone_number_bidx` is a Backend-only HMAC blind index; never store plaintext phone numbers.
- `recurring_members` are soft-deactivated (`is_active = false`) on churn, never deleted.
"""

from collections.abc import Callable
from datetime import date
from typing import Any

import asyncpg

_TEMPLATE_COLUMNS = (
    "id, host_id, title, icon_key, mode, split_rule, default_amount_paise, "
    "cadence, billing_day, next_run_date, is_active, is_draft, ended_at, "
    "created_at, updated_at"
)
_MEMBER_COLUMNS = (
    "id, template_id, user_id, role, display_name, phone_number_bidx, "
    "rule, share_value, is_active, created_at, updated_at"
)
_SESSION_COLUMNS = (
    "id, host_id, title, category, template_id, cycle_key, currency, "
    "subtotal_paise, tax_paise, service_charge_paise, discount_paise, "
    "round_off_paise, total_paise, bill_metadata, status, revision, "
    "expires_at, finalized_at, created_at, updated_at"
)


async def create_template(
    conn: asyncpg.Connection,
    *,
    host_id: str,
    title: str,
    icon_key: str,
    mode: str,
    split_rule: str,
    default_amount_paise: int | None,
    cadence: str,
    billing_day: int,
    next_run_date: date,
    is_draft: bool = False,
) -> dict[str, Any]:
    """Insert a new recurring_templates blueprint row."""
    row = await conn.fetchrow(
        f"""
        INSERT INTO public.recurring_templates (
          host_id, title, icon_key, mode, split_rule, default_amount_paise,
          cadence, billing_day, next_run_date, is_active, is_draft
        ) VALUES ($1, $2, $3, $4::public.amount_mode, $5::public.split_rule, $6,
                  $7::public.cadence_type, $8, $9, $10, $11)
        RETURNING {_TEMPLATE_COLUMNS};
        """,  # noqa: S608
        host_id,
        title,
        icon_key,
        mode,
        split_rule,
        default_amount_paise,
        cadence,
        billing_day,
        next_run_date,
        not is_draft,
        is_draft,
    )
    if not row:
        raise RuntimeError("Failed to create recurring template.")
    return dict(row)


async def count_host_templates(conn: asyncpg.Connection, host_id: str) -> int:
    count = await conn.fetchval(
        "SELECT count(*) FROM public.recurring_templates WHERE host_id = $1 AND is_active = true;",
        host_id,
    )
    return int(count or 0)


async def get_template_by_id(
    conn: asyncpg.Connection,
    template_id: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"SELECT {_TEMPLATE_COLUMNS} FROM public.recurring_templates WHERE id = $1;",  # noqa: S608
        template_id,
    )
    return dict(row) if row else None


async def lock_template_for_update(
    conn: asyncpg.Connection,
    template_id: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"SELECT {_TEMPLATE_COLUMNS} FROM public.recurring_templates WHERE id = $1 FOR UPDATE;",  # noqa: S608
        template_id,
    )
    return dict(row) if row else None


async def update_template_fields(
    conn: asyncpg.Connection,
    template_id: str,
    *,
    title: str,
    icon_key: str,
    split_rule: str,
    default_amount_paise: int | None,
    cadence: str,
    billing_day: int,
    is_active: bool,
    is_draft: bool = False,
) -> dict[str, Any]:
    row = await conn.fetchrow(
        f"""
        UPDATE public.recurring_templates
        SET title = $2,
            icon_key = $3,
            split_rule = $4::public.split_rule,
            default_amount_paise = $5,
            cadence = $6::public.cadence_type,
            billing_day = $7,
            is_active = $8,
            is_draft = $9,
            updated_at = now()
        WHERE id = $1
        RETURNING {_TEMPLATE_COLUMNS};
        """,  # noqa: S608
        template_id,
        title,
        icon_key,
        split_rule,
        default_amount_paise,
        cadence,
        billing_day,
        is_active,
        is_draft,
    )
    if not row:
        raise RuntimeError("Recurring template not found during update.")
    return dict(row)


async def advance_template_next_run_date(
    conn: asyncpg.Connection,
    template_id: str,
    next_run_date: date,
) -> None:
    await conn.execute(
        """
        UPDATE public.recurring_templates
        SET next_run_date = $2, updated_at = now()
        WHERE id = $1;
        """,
        template_id,
        next_run_date,
    )


async def end_template_row(
    conn: asyncpg.Connection,
    template_id: str,
) -> dict[str, Any]:
    """Soft-end a template permanently while keeping historical cycles intact."""
    row = await conn.fetchrow(
        f"""
        UPDATE public.recurring_templates
        SET is_active = false,
            is_draft = false,
            ended_at = COALESCE(ended_at, now()),
            updated_at = now()
        WHERE id = $1
        RETURNING {_TEMPLATE_COLUMNS};
        """,  # noqa: S608
        template_id,
    )
    if not row:
        raise RuntimeError("Recurring template not found while ending.")
    return dict(row)


async def delete_draft_template_row(
    conn: asyncpg.Connection,
    template_id: str,
) -> bool:
    """Hard-delete an unpublished draft template (never deletes published plans)."""
    deleted_id = await conn.fetchval(
        """
        DELETE FROM public.recurring_templates
        WHERE id = $1 AND is_draft = true
        RETURNING id;
        """,
        template_id,
    )
    return deleted_id is not None


async def upsert_template_payout_method(
    conn: asyncpg.Connection,
    template_id: str,
    method_type: str,
    value_encrypted: bytes,
    value_bidx: str,
) -> None:
    await conn.execute(
        """
        INSERT INTO public.recurring_template_payout_methods (
          template_id, method_type, value_encrypted, value_bidx
        ) VALUES ($1, $2, $3, $4)
        ON CONFLICT (template_id) DO UPDATE SET
          method_type = EXCLUDED.method_type,
          value_encrypted = EXCLUDED.value_encrypted,
          value_bidx = EXCLUDED.value_bidx,
          updated_at = now();
        """,
        template_id,
        method_type,
        value_encrypted,
        value_bidx,
    )


async def get_template_payout_method(
    conn: asyncpg.Connection,
    template_id: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        """
        SELECT template_id, method_type, value_encrypted, value_bidx
        FROM public.recurring_template_payout_methods
        WHERE template_id = $1;
        """,
        template_id,
    )
    return dict(row) if row else None


async def list_template_members(
    conn: asyncpg.Connection,
    template_id: str,
    *,
    active_only: bool = False,
) -> list[dict[str, Any]]:
    where_extra = " AND is_active = true" if active_only else ""
    rows = await conn.fetch(
        f"""
        SELECT {_MEMBER_COLUMNS}
        FROM public.recurring_members
        WHERE template_id = $1{where_extra}
        ORDER BY is_active DESC, role ASC, created_at ASC;
        """,  # noqa: S608
        template_id,
    )
    return [dict(r) for r in rows]


async def bulk_insert_template_members(
    conn: asyncpg.Connection,
    template_id: str,
    members: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    if not members:
        return []
    user_ids = [m.get("user_id") for m in members]
    roles = [str(m["role"]) for m in members]
    names = [str(m["display_name"]) for m in members]
    bidxs = [m.get("phone_number_bidx") for m in members]
    rules = [str(m["rule"]) for m in members]
    values = [int(m["share_value"]) for m in members]
    rows = await conn.fetch(
        f"""
        INSERT INTO public.recurring_members (
          template_id, user_id, role, display_name, phone_number_bidx,
          rule, share_value, is_active
        )
        SELECT
          $1, x.user_id, x.role::public.participant_role, x.display_name,
          x.phone_number_bidx, x.rule::public.split_rule, x.share_value, true
        FROM unnest(
          $2::uuid[], $3::text[], $4::text[], $5::text[], $6::text[], $7::bigint[]
        ) AS x(user_id, role, display_name, phone_number_bidx, rule, share_value)
        RETURNING {_MEMBER_COLUMNS};
        """,  # noqa: S608
        template_id,
        user_ids,
        roles,
        names,
        bidxs,
        rules,
        values,
    )
    return [dict(r) for r in rows]


def _first_unclaimed_match(
    existing: list[dict[str, Any]],
    claimed_ids: set[str],
    predicate: Callable[[dict[str, Any]], bool],
) -> str | None:
    for row in existing:
        rid = str(row["id"])
        if rid not in claimed_ids and predicate(row):
            return rid
    return None


def _match_existing_member_id(
    item: dict[str, Any],
    existing: list[dict[str, Any]],
    existing_by_id: dict[str, dict[str, Any]],
    claimed_ids: set[str],
) -> str | None:
    """Match an incoming member against existing rows to prevent duplicates."""
    member_id = str(item["id"]) if item.get("id") else None
    if member_id and member_id in existing_by_id and member_id not in claimed_ids:
        return member_id

    if str(item.get("role")) == "host":
        return _first_unclaimed_match(
            existing,
            claimed_ids,
            lambda r: str(r.get("role")) == "host",
        )

    user_id = str(item["user_id"]) if item.get("user_id") else None
    if user_id:
        found = _first_unclaimed_match(
            existing,
            claimed_ids,
            lambda r: bool(r.get("user_id")) and str(r["user_id"]) == user_id,
        )
        if found:
            return found

    bidx = item.get("phone_number_bidx")
    if bidx:
        return _first_unclaimed_match(
            existing,
            claimed_ids,
            lambda r: r.get("phone_number_bidx") == bidx,
        )

    return None


async def soft_replace_template_members(
    conn: asyncpg.Connection,
    template_id: str,
    incoming: list[dict[str, Any]],
    *,
    removed_member_ids: set[str] | None = None,
) -> list[dict[str, Any]]:
    """Update retained members, insert new ones, and soft-deactivate removed ones.

    Matches by explicit `id`, then `role == 'host'`, then `user_id`, then
    `phone_number_bidx` (preferring active rows because `list_template_members`
    orders `is_active DESC`).

    CONCURRENCY: When `removed_member_ids` is provided (even empty), ONLY active
    non-host rows explicitly listed in `removed_member_ids` are soft-deactivated.
    This guarantees a member who concurrently joined via QR/invite link is never
    silently dropped by a host draft auto-save or Draft -> Live publish.

    Never executes DELETE on recurring_members so historical ledgers remain intact.
    """
    existing = await list_template_members(conn, template_id, active_only=False)
    existing_by_id = {str(r["id"]): r for r in existing}
    kept_ids: set[str] = set()
    to_insert: list[dict[str, Any]] = []
    to_update: list[dict[str, Any]] = []

    for item in incoming:
        matched_id = _match_existing_member_id(item, existing, existing_by_id, kept_ids)
        if matched_id:
            kept_ids.add(matched_id)
            to_update.append({**item, "id": matched_id})
        else:
            to_insert.append(item)

    if removed_member_ids is not None:
        deactivate_ids = [
            str(r["id"])
            for r in existing
            if r["is_active"]
            and str(r.get("role")) != "host"
            and str(r["id"]) in removed_member_ids
            and str(r["id"]) not in kept_ids
        ]
    else:
        deactivate_ids = [
            str(r["id"])
            for r in existing
            if r["is_active"] and str(r["id"]) not in kept_ids
        ]
    if deactivate_ids:
        await conn.execute(
            """
            UPDATE public.recurring_members
            SET is_active = false, updated_at = now()
            WHERE template_id = $1 AND id = ANY($2::uuid[]);
            """,
            template_id,
            deactivate_ids,
        )

    if to_update:
        await conn.execute(
            """
            UPDATE public.recurring_members AS rm
            SET display_name = u.display_name,
                rule = u.rule::public.split_rule,
                share_value = u.share_value,
                role = u.role::public.participant_role,
                is_active = true,
                updated_at = now()
            FROM unnest($2::uuid[], $3::text[], $4::text[], $5::bigint[], $6::text[])
              AS u(id, display_name, rule, share_value, role)
            WHERE rm.template_id = $1 AND rm.id = u.id;
            """,
            template_id,
            [u["id"] for u in to_update],
            [str(u["display_name"]) for u in to_update],
            [str(u["rule"]) for u in to_update],
            [int(u["share_value"]) for u in to_update],
            [str(u["role"]) for u in to_update],
        )

    if to_insert:
        await bulk_insert_template_members(conn, template_id, to_insert)

    return await list_template_members(conn, template_id, active_only=False)


async def list_templates_for_user(
    conn: asyncpg.Connection,
    user_id: str,
    *,
    limit: int = 100,
) -> list[dict[str, Any]]:
    """List templates where caller is host or an active member with summary counts."""
    rows = await conn.fetch(
        """
        SELECT
          rt.id, rt.host_id, rt.title, rt.icon_key, rt.mode, rt.split_rule,
          rt.default_amount_paise, rt.cadence, rt.billing_day, rt.next_run_date,
          rt.is_active, rt.is_draft, rt.ended_at, rt.created_at, rt.updated_at,
          (SELECT count(*) FROM public.recurring_members rm
           WHERE rm.template_id = rt.id AND rm.is_active = true)::int AS active_member_count,
          EXISTS (
            SELECT 1 FROM public.recurring_template_payout_methods pm
            WHERE pm.template_id = rt.id
          ) AS has_payout_method,
          (SELECT s.cycle_key FROM public.sessions s
           WHERE s.template_id = rt.id
           ORDER BY s.created_at DESC LIMIT 1) AS latest_cycle_key,
          (SELECT s.status::text FROM public.sessions s
           WHERE s.template_id = rt.id
           ORDER BY s.created_at DESC LIMIT 1) AS latest_cycle_status,
          (SELECT count(*) FROM public.sessions s
           JOIN public.session_participants sp ON sp.session_id = s.id
           JOIN public.participant_settlements ps ON ps.participant_id = sp.id
           WHERE s.template_id = rt.id
             AND s.status = 'finalized'
             AND sp.role <> 'host'
             AND COALESCE(ps.final_amount_paise, 0) > 0
             AND ps.pay_status <> 'paid')::int AS unpaid_cycles_count
        FROM public.recurring_templates rt
        WHERE rt.ended_at IS NULL
          AND (
            rt.host_id = $1
            OR EXISTS (
              SELECT 1 FROM public.recurring_members rm2
              WHERE rm2.template_id = rt.id
                AND rm2.user_id = $1
                AND rm2.is_active = true
            )
          )
        ORDER BY rt.is_active DESC, rt.next_run_date ASC, rt.created_at DESC
        LIMIT $2;
        """,
        user_id,
        limit,
    )
    return [dict(r) for r in rows]


async def list_due_templates_for_cron(
    conn: asyncpg.Connection,
    as_of_date: date,
    *,
    limit: int = 200,
) -> list[dict[str, Any]]:
    rows = await conn.fetch(
        f"""
        SELECT {_TEMPLATE_COLUMNS}
        FROM public.recurring_templates
        WHERE is_active = true AND is_draft = false AND ended_at IS NULL AND next_run_date <= $1
        ORDER BY next_run_date ASC, id ASC
        LIMIT $2
        FOR UPDATE SKIP LOCKED;
        """,  # noqa: S608
        as_of_date,
        limit,
    )
    return [dict(r) for r in rows]


async def list_cycles_for_template(
    conn: asyncpg.Connection,
    template_id: str,
    user_id: str,
    *,
    limit: int = 24,
) -> list[dict[str, Any]]:
    rows = await conn.fetch(
        """
        SELECT
          s.id AS session_id,
          s.template_id,
          s.cycle_key,
          s.title,
          s.status::text AS status,
          s.total_paise,
          s.host_id,
          rt.host_id AS template_host_id,
          COALESCE(
            (SELECT sp_h.display_name FROM public.session_participants sp_h
             WHERE sp_h.session_id = s.id AND sp_h.role = 'host' LIMIT 1),
            'Host'
          ) AS host_display_name,
          (SELECT count(*) FROM public.session_participants sp
           WHERE sp.session_id = s.id)::int AS participant_count,
          (SELECT count(*) FROM public.participant_settlements ps
           WHERE ps.session_id = s.id AND ps.pay_status = 'paid')::int AS settled_count,
          (SELECT ps_me.final_amount_paise FROM public.session_participants sp_me
           JOIN public.participant_settlements ps_me ON ps_me.participant_id = sp_me.id
           WHERE sp_me.session_id = s.id AND sp_me.user_id = $2 LIMIT 1) AS my_amount_paise,
          (SELECT ps_me.pay_status::text FROM public.session_participants sp_me
           JOIN public.participant_settlements ps_me ON ps_me.participant_id = sp_me.id
           WHERE sp_me.session_id = s.id AND sp_me.user_id = $2 LIMIT 1) AS my_pay_status,
          s.created_at
        FROM public.sessions s
        LEFT JOIN public.recurring_templates rt ON rt.id = s.template_id
        WHERE s.template_id = $1
        ORDER BY s.created_at DESC
        LIMIT $3;
        """,
        template_id,
        user_id,
        limit,
    )
    return [dict(r) for r in rows]


async def list_pending_variable_drafts_for_host(
    conn: asyncpg.Connection,
    host_id: str,
    *,
    limit: int = 30,
) -> list[dict[str, Any]]:
    rows = await conn.fetch(
        """
        SELECT
          s.id AS session_id,
          s.template_id,
          s.cycle_key,
          s.title,
          s.status::text AS status,
          s.total_paise,
          s.host_id,
          COALESCE(rt.host_id, s.host_id) AS template_host_id,
          COALESCE(
            (SELECT sp_h.display_name FROM public.session_participants sp_h
             WHERE sp_h.session_id = s.id AND sp_h.role = 'host' LIMIT 1),
            'Host'
          ) AS host_display_name,
          (SELECT count(*) FROM public.session_participants sp
           WHERE sp.session_id = s.id)::int AS participant_count,
          0::int AS settled_count,
          NULL::bigint AS my_amount_paise,
          NULL::text AS my_pay_status,
          s.created_at
        FROM public.sessions s
        LEFT JOIN public.recurring_templates rt ON rt.id = s.template_id
        WHERE s.category = 'subscription'
          AND s.status = 'draft'
          AND s.host_id = $1
        ORDER BY s.created_at DESC
        LIMIT $2;
        """,
        host_id,
        limit,
    )
    return [dict(r) for r in rows]


async def create_spawned_subscription_session(
    conn: asyncpg.Connection,
    *,
    host_id: str,
    template_id: str,
    cycle_key: str,
    title: str,
    total_paise: int,
    status: str,
    bill_metadata: dict[str, str] | None = None,
) -> dict[str, Any] | None:
    """Insert a spawned subscription session idempotently (NULL if duplicate cycle)."""
    import json

    row = await conn.fetchrow(
        f"""
        INSERT INTO public.sessions (
          host_id, title, category, template_id, cycle_key,
          subtotal_paise, tax_paise, service_charge_paise, discount_paise,
          round_off_paise, total_paise, bill_metadata, status, expires_at,
          finalized_at
        ) VALUES (
          $1, $2, 'subscription', $3, $4,
          $5, 0, 0, 0, 0, $5, $6::jsonb, $7::public.session_status,
          now() + interval '90 days',
          CASE
            WHEN $7::public.session_status = 'finalized'::public.session_status THEN now()
            ELSE NULL
          END
        )
        ON CONFLICT (template_id, cycle_key) DO NOTHING
        RETURNING {_SESSION_COLUMNS};
        """,  # noqa: S608
        host_id,
        title,
        template_id,
        cycle_key,
        total_paise,
        json.dumps(bill_metadata or {}),
        status,
    )
    return dict(row) if row else None


async def bulk_insert_subscription_participants(
    conn: asyncpg.Connection,
    session_id: str,
    members: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    """Copy recurring_members into session_participants in one batched query."""
    if not members:
        return []
    user_ids = [m.get("user_id") for m in members]
    roles = [str(m["role"]) for m in members]
    names = [str(m["display_name"]) for m in members]
    bidxs = [m.get("phone_number_bidx") for m in members]
    rows = await conn.fetch(
        """
        INSERT INTO public.session_participants (
          session_id, user_id, role, display_name, phone_number_bidx,
          selection_completed_at, accepted_at
        )
        SELECT
          $1, x.user_id, x.role::public.participant_role, x.display_name,
          x.phone_number_bidx, now(),
          CASE WHEN x.user_id IS NOT NULL THEN now() ELSE NULL END
        FROM unnest($2::uuid[], $3::text[], $4::text[], $5::text[])
          AS x(user_id, role, display_name, phone_number_bidx)
        RETURNING id, session_id, user_id, role, display_name, phone_number_bidx;
        """,
        session_id,
        user_ids,
        roles,
        names,
        bidxs,
    )
    return [dict(r) for r in rows]


async def create_subscription_bill_item(
    conn: asyncpg.Connection,
    session_id: str,
    title: str,
    price_paise: int,
) -> dict[str, Any]:
    """Create or replace the single subscription_cycle bill_item for a cycle."""
    await conn.execute(
        "DELETE FROM public.bill_items WHERE session_id = $1;",
        session_id,
    )
    row = await conn.fetchrow(
        """
        INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
        VALUES ($1, 0, $2, $3, 'subscription_cycle')
        RETURNING id, session_id, position, name, price_paise, item_kind;
        """,
        session_id,
        title,
        price_paise,
    )
    if not row:
        raise RuntimeError("Failed to create subscription bill item.")
    return dict(row)


async def list_unpaid_cycles_for_user(
    conn: asyncpg.Connection,
    user_id: str,
    *,
    limit: int = 100,
) -> list[dict[str, Any]]:
    """List finalized subscription cycles where the caller owes money (unpaid or pending)."""
    rows = await conn.fetch(
        """
        SELECT
          s.id AS session_id,
          s.template_id,
          COALESCE(rt.title, s.title) AS template_title,
          COALESCE(rt.icon_key, 'subscription') AS icon_key,
          s.cycle_key,
          s.host_id,
          COALESCE(
            (SELECT sp_h.display_name FROM public.session_participants sp_h
             WHERE sp_h.session_id = s.id AND sp_h.role = 'host' LIMIT 1),
            'Host'
          ) AS host_display_name,
          ps.participant_id,
          ps.final_amount_paise AS amount_paise,
          ps.pay_status::text AS pay_status,
          s.created_at
        FROM public.participant_settlements ps
        JOIN public.session_participants sp ON sp.id = ps.participant_id
        JOIN public.sessions s ON s.id = ps.session_id
        LEFT JOIN public.recurring_templates rt ON rt.id = s.template_id
        WHERE s.category = 'subscription'
          AND s.status = 'finalized'
          AND sp.user_id = $1
          AND sp.role <> 'host'
          AND COALESCE(ps.final_amount_paise, 0) > 0
          AND ps.pay_status IN ('unpaid', 'pending')
        ORDER BY s.host_id ASC, s.created_at ASC
        LIMIT $2;
        """,
        user_id,
        limit,
    )
    return [dict(r) for r in rows]


async def list_host_pending_subscription_cycles(
    conn: asyncpg.Connection,
    host_id: str,
    *,
    limit: int = 100,
) -> list[dict[str, Any]]:
    """List finalized subscription cycles pending confirmation by this host."""
    rows = await conn.fetch(
        """
        SELECT
          s.id AS session_id,
          s.template_id,
          COALESCE(rt.title, s.title) AS template_title,
          s.cycle_key,
          ps.participant_id,
          sp.user_id AS member_user_id,
          sp.display_name AS member_display_name,
          ps.final_amount_paise AS amount_paise,
          ps.pay_status::text AS pay_status,
          s.created_at
        FROM public.participant_settlements ps
        JOIN public.session_participants sp ON sp.id = ps.participant_id
        JOIN public.sessions s ON s.id = ps.session_id
        LEFT JOIN public.recurring_templates rt ON rt.id = s.template_id
        WHERE s.category = 'subscription'
          AND s.status = 'finalized'
          AND s.host_id = $1
          AND sp.role <> 'host'
          AND COALESCE(ps.final_amount_paise, 0) > 0
          AND ps.pay_status = 'pending'
        ORDER BY sp.display_name ASC, s.created_at ASC
        LIMIT $2;
        """,
        host_id,
        limit,
    )
    return [dict(r) for r in rows]


async def lock_sessions_ordered(
    conn: asyncpg.Connection,
    session_ids: list[str],
) -> list[dict[str, Any]]:
    """Lock multiple sessions FOR UPDATE in ascending UUID order (STANDARDS.md §8.7)."""
    ordered = sorted(set(session_ids))
    if not ordered:
        return []
    rows = await conn.fetch(
        f"""
        SELECT {_SESSION_COLUMNS}
        FROM public.sessions
        WHERE id = ANY($1::uuid[])
        ORDER BY id ASC
        FOR UPDATE;
        """,  # noqa: S608
        ordered,
    )
    return [dict(r) for r in rows]


async def lookup_user_ids_by_phone_bidx(
    conn: asyncpg.Connection,
    bidxs: list[str],
) -> dict[str, str]:
    """Resolve matching Spliqo user UUIDs from blind-indexed phone numbers."""
    unique = sorted(set(bidxs))
    if not unique:
        return {}
    rows = await conn.fetch(
        """
        SELECT id, phone_number_bidx
        FROM public.user_profiles
        WHERE phone_number_bidx = ANY($1::text[]);
        """,
        unique,
    )
    return {str(r["phone_number_bidx"]): str(r["id"]) for r in rows}


async def insert_nudges_idempotent(
    conn: asyncpg.Connection,
    rows: list[tuple[str, str, str]],
) -> int:
    """Insert (session_id, participant_id, nudge_kind) rows skipping auto duplicates."""
    if not rows:
        return 0
    session_ids = [r[0] for r in rows]
    participant_ids = [r[1] for r in rows]
    kinds = [r[2] for r in rows]
    inserted = await conn.fetch(
        """
        INSERT INTO public.subscription_nudges (session_id, participant_id, nudge_kind)
        SELECT x.session_id, x.participant_id, x.nudge_kind::public.subscription_nudge_kind
        FROM unnest($1::uuid[], $2::uuid[], $3::text[])
          AS x(session_id, participant_id, nudge_kind)
        ON CONFLICT DO NOTHING
        RETURNING id;
        """,
        session_ids,
        participant_ids,
        kinds,
    )
    return len(inserted)


async def list_overdue_unpaid_for_nudge(
    conn: asyncpg.Connection,
    *,
    min_days_elapsed: int,
    nudge_kind: str,
    limit: int = 500,
) -> list[tuple[str, str]]:
    """Return (session_id, participant_id) unpaid subscription rows due for auto-nudge."""
    rows = await conn.fetch(
        """
        SELECT ps.session_id, ps.participant_id
        FROM public.participant_settlements ps
        JOIN public.session_participants sp ON sp.id = ps.participant_id
        JOIN public.sessions s ON s.id = ps.session_id
        WHERE s.category = 'subscription'
          AND s.template_id IS NOT NULL
          AND s.status = 'finalized'
          AND sp.role <> 'host'
          AND COALESCE(ps.final_amount_paise, 0) > 0
          AND ps.pay_status = 'unpaid'
          AND COALESCE(s.finalized_at, s.created_at) <= now() - make_interval(days => $1)
          AND NOT EXISTS (
            SELECT 1 FROM public.subscription_nudges sn
            WHERE sn.session_id = ps.session_id
              AND sn.participant_id = ps.participant_id
              AND sn.nudge_kind = $2::public.subscription_nudge_kind
          )
        ORDER BY s.created_at ASC
        LIMIT $3;
        """,
        min_days_elapsed,
        nudge_kind,
        limit,
    )
    return [(str(r["session_id"]), str(r["participant_id"])) for r in rows]


# ----------------------------------------------------------------------------
# Template Invite & QR Joining Repository Helpers
# ----------------------------------------------------------------------------


async def create_template_invite(
    conn: asyncpg.Connection,
    *,
    template_id: str,
    token_hash: str,
    created_by: str,
    expires_at: Any,
) -> dict[str, Any]:
    """Persist a hashed 256-bit invite token for a recurring template."""
    row = await conn.fetchrow(
        """
        INSERT INTO public.recurring_template_invites (
          template_id, token_hash, created_by, expires_at
        ) VALUES ($1, $2, $3, $4)
        RETURNING id, template_id, created_by, expires_at, is_revoked, created_at;
        """,
        template_id,
        token_hash,
        created_by,
        expires_at,
    )
    if not row:
        raise RuntimeError("Failed to create template invite.")
    return dict(row)


async def get_active_template_invite(
    conn: asyncpg.Connection,
    token_hash: str,
) -> dict[str, Any] | None:
    """Lookup a valid, non-revoked, non-expired template invite by SHA-256 hash."""
    row = await conn.fetchrow(
        """
        SELECT id, template_id, created_by, expires_at, is_revoked, created_at
        FROM public.recurring_template_invites
        WHERE token_hash = $1
          AND is_revoked = false
          AND expires_at > now();
        """,
        token_hash,
    )
    return dict(row) if row else None


async def revoke_active_template_invites(
    conn: asyncpg.Connection,
    template_id: str,
) -> int:
    """Revoke all active invite tokens for a template and return count."""
    rows = await conn.fetch(
        """
        UPDATE public.recurring_template_invites
        SET is_revoked = true
        WHERE template_id = $1 AND is_revoked = false
        RETURNING id;
        """,
        template_id,
    )
    return len(rows)


async def add_or_reactivate_template_member(
    conn: asyncpg.Connection,
    *,
    template_id: str,
    user_id: str,
    display_name: str,
    split_rule: str,
) -> tuple[dict[str, Any], bool]:
    """Return `(member_row, already_member)` for a user joining via invite."""
    existing = await conn.fetchrow(
        f"""
        SELECT {_MEMBER_COLUMNS}
        FROM public.recurring_members
        WHERE template_id = $1 AND user_id = $2
        ORDER BY is_active DESC, updated_at DESC
        LIMIT 1;
        """,  # noqa: S608
        template_id,
        user_id,
    )
    if existing is not None:
        if bool(existing["is_active"]):
            return dict(existing), True
        reactivated = await conn.fetchrow(
            f"""
            UPDATE public.recurring_members
            SET is_active = true,
                display_name = $2,
                updated_at = now()
            WHERE id = $1
            RETURNING {_MEMBER_COLUMNS};
            """,  # noqa: S608
            existing["id"],
            display_name,
        )
        return dict(reactivated or existing), False

    share_val = 1
    inserted = await conn.fetchrow(
        f"""
        INSERT INTO public.recurring_members (
          template_id, user_id, role, display_name, rule, share_value, is_active
        ) VALUES ($1, $2, 'participant', $3, $4::public.split_rule, $5, true)
        RETURNING {_MEMBER_COLUMNS};
        """,  # noqa: S608
        template_id,
        user_id,
        display_name,
        split_rule,
        share_val,
    )
    if not inserted:
        raise RuntimeError("Failed to add template member.")
    return dict(inserted), False
