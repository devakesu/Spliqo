"""Parameterized repository queries for the unified Activity tab.

SECURITY INVARIANTS:
- Parameterized SQL only; explicit column lists (never SELECT *).
- Every query scopes strictly to caller `user_id` membership or host ownership.
- Settlement reads NEVER expose other participants' rows to non-host callers.
- Never reads or returns UPI IDs, phone numbers, or `phone_number_bidx`.
"""

from datetime import datetime
from typing import Any

import asyncpg

_ACTIVITY_SESSION_COLUMNS = (
    "s.id, s.host_id, s.title, s.category, s.template_id, s.cycle_key, "
    "s.event_id, s.total_paise, s.bill_metadata, s.status::text AS status, "
    "s.finalized_at, s.created_at, s.updated_at"
)


async def list_actionable_sessions_for_user(
    conn: asyncpg.Connection,
    user_id: str,
    *,
    include_events: bool,
    limit: int = 200,
) -> list[dict[str, Any]]:
    """Fetch drafts (host-only), active/reviewing, and finalized unsettled sessions."""
    event_clause = (
        ""
        if include_events
        else "AND NOT (s.status = 'finalized' AND s.event_id IS NOT NULL)"
    )
    rows = await conn.fetch(
        f"""
        SELECT {_ACTIVITY_SESSION_COLUMNS}
        FROM public.sessions s
        WHERE EXISTS (
            SELECT 1 FROM public.session_participants sp_me
            WHERE sp_me.session_id = s.id AND sp_me.user_id = $1
          )
          {event_clause}
          AND (
            (s.status = 'draft' AND s.host_id = $1)
            OR s.status IN ('active', 'reviewing')
            OR (
              s.status = 'finalized'
              AND (
                EXISTS (
                  SELECT 1
                  FROM public.participant_settlements ps
                  JOIN public.session_participants sp_s
                    ON sp_s.id = ps.participant_id
                  WHERE ps.session_id = s.id
                    AND COALESCE(ps.final_amount_paise, 0) > 0
                    AND ps.pay_status IN ('unpaid', 'pending')
                    AND (sp_s.user_id = $1 OR (s.host_id = $1 AND sp_s.role <> 'host'))
                )
                OR EXISTS (
                  SELECT 1
                  FROM public.session_transfers st
                  WHERE st.session_id = s.id
                    AND st.pay_status IN ('unpaid', 'pending')
                    AND (st.from_user_id = $1 OR st.to_user_id = $1)
                )
              )
            )
          )
        ORDER BY s.updated_at DESC, s.id DESC
        LIMIT $2;
        """,  # noqa: S608
        user_id,
        limit,
    )
    return [dict(r) for r in rows]


async def count_user_sessions(
    conn: asyncpg.Connection,
    user_id: str,
    *,
    include_events: bool,
) -> int:
    """Count total visible sessions for the caller (respects draft host-only & event flag)."""
    event_clause = (
        ""
        if include_events
        else "AND NOT (s.status = 'finalized' AND s.event_id IS NOT NULL)"
    )
    count = await conn.fetchval(
        f"""
        SELECT count(*)
        FROM public.sessions s
        WHERE EXISTS (
            SELECT 1 FROM public.session_participants sp_me
            WHERE sp_me.session_id = s.id AND sp_me.user_id = $1
          )
          AND (s.status <> 'draft' OR s.host_id = $1)
          {event_clause};
        """,  # noqa: S608
        user_id,
    )
    return int(count or 0)


async def list_participants_for_sessions(
    conn: asyncpg.Connection,
    session_ids: list[str],
) -> list[dict[str, Any]]:
    """Batch-fetch non-sensitive participant fields for the supplied sessions."""
    if not session_ids:
        return []
    rows = await conn.fetch(
        """
        SELECT
          id, session_id, user_id, role::text AS role, display_name,
          selection_completed_at, accepted_at
        FROM public.session_participants
        WHERE session_id = ANY($1::uuid[])
        ORDER BY joined_at ASC;
        """,
        session_ids,
    )
    return [dict(r) for r in rows]


async def list_visible_settlements_for_sessions(
    conn: asyncpg.Connection,
    session_ids: list[str],
    user_id: str,
) -> list[dict[str, Any]]:
    """Batch-fetch settlement rows visible strictly to owner or session host."""
    if not session_ids:
        return []
    # SECURITY: Enforces settlement privacy at repository layer (STANDARDS.md §3.4).
    rows = await conn.fetch(
        """
        SELECT
          ps.participant_id,
          ps.session_id,
          ps.final_amount_paise,
          ps.pay_preference::text AS pay_preference,
          ps.pay_status::text AS pay_status,
          sp.role::text AS participant_role,
          sp.user_id AS participant_user_id
        FROM public.participant_settlements ps
        JOIN public.session_participants sp ON sp.id = ps.participant_id
        JOIN public.sessions s ON s.id = ps.session_id
        WHERE ps.session_id = ANY($1::uuid[])
          AND (sp.user_id = $2 OR s.host_id = $2);
        """,
        session_ids,
        user_id,
    )
    return [dict(r) for r in rows]


async def list_session_ids_with_transfers(
    conn: asyncpg.Connection,
    session_ids: list[str],
) -> set[str]:
    """Return session UUIDs that have at least one standalone multi-payer transfer."""
    if not session_ids:
        return set()
    rows = await conn.fetch(
        """
        SELECT DISTINCT session_id
        FROM public.session_transfers
        WHERE session_id = ANY($1::uuid[]);
        """,
        session_ids,
    )
    return {str(r["session_id"]) for r in rows}


async def list_active_transfers_for_user(
    conn: asyncpg.Connection,
    user_id: str,
    *,
    include_events: bool,
    limit: int = 200,
) -> list[dict[str, Any]]:
    """List unpaid or pending multi-payer transfers directly involving the caller."""
    event_clause = "" if include_events else "AND s.event_id IS NULL"
    rows = await conn.fetch(
        f"""
        SELECT
          st.id AS transfer_id,
          st.session_id,
          s.title AS session_title,
          s.category AS session_category,
          s.bill_metadata,
          st.from_user_id,
          st.to_user_id,
          st.from_name,
          st.to_name,
          st.amount_paise,
          st.pay_status::text AS pay_status,
          st.marked_pending_at,
          st.updated_at
        FROM public.session_transfers st
        JOIN public.sessions s ON s.id = st.session_id
        WHERE s.status = 'finalized'
          AND st.pay_status IN ('unpaid', 'pending')
          AND (st.from_user_id = $1 OR st.to_user_id = $1)
          {event_clause}
        ORDER BY st.updated_at DESC, st.id DESC
        LIMIT $2;
        """,  # noqa: S608
        user_id,
        limit,
    )
    return [dict(r) for r in rows]


async def list_transfers_for_sessions_visible(
    conn: asyncpg.Connection,
    session_ids: list[str],
    user_id: str,
) -> list[dict[str, Any]]:
    """Batch-fetch transfer rows visible to involved party or session host."""
    if not session_ids:
        return []
    rows = await conn.fetch(
        """
        SELECT
          st.id AS transfer_id,
          st.session_id,
          st.from_user_id,
          st.to_user_id,
          st.amount_paise,
          st.pay_status::text AS pay_status
        FROM public.session_transfers st
        JOIN public.sessions s ON s.id = st.session_id
        WHERE st.session_id = ANY($1::uuid[])
          AND (
            st.from_user_id = $2
            OR st.to_user_id = $2
            OR s.host_id = $2
          );
        """,
        session_ids,
        user_id,
    )
    return [dict(r) for r in rows]


async def list_latest_nudges_for_sessions(
    conn: asyncpg.Connection,
    session_ids: list[str],
    user_id: str,
) -> dict[str, tuple[str, datetime]]:
    """Return latest subscription nudge `(kind, created_at)` per session for caller."""
    if not session_ids:
        return {}
    rows = await conn.fetch(
        """
        SELECT DISTINCT ON (sn.session_id)
          sn.session_id,
          sn.nudge_kind::text AS nudge_kind,
          sn.created_at
        FROM public.subscription_nudges sn
        JOIN public.session_participants sp
          ON sp.session_id = sn.session_id AND sp.id = sn.participant_id
        JOIN public.sessions s ON s.id = sn.session_id
        WHERE sn.session_id = ANY($1::uuid[])
          AND (sp.user_id = $2 OR s.host_id = $2)
        ORDER BY sn.session_id, sn.created_at DESC;
        """,
        session_ids,
        user_id,
    )
    return {str(r["session_id"]): (str(r["nudge_kind"]), r["created_at"]) for r in rows}


async def list_assigned_travel_item_names(
    conn: asyncpg.Connection,
    session_ids: list[str],
    participant_ids: list[str],
) -> dict[str, list[str]]:
    """Return assigned ticket/leg item names keyed by session_id for invite previews."""
    if not session_ids or not participant_ids:
        return {}
    rows = await conn.fetch(
        """
        SELECT ic.session_id, bi.name
        FROM public.item_claims ic
        JOIN public.bill_items bi
          ON bi.session_id = ic.session_id AND bi.id = ic.item_id
        WHERE ic.session_id = ANY($1::uuid[])
          AND ic.participant_id = ANY($2::uuid[])
          AND bi.item_kind IN ('ticket', 'leg')
        ORDER BY bi.position ASC;
        """,
        session_ids,
        participant_ids,
    )
    grouped: dict[str, list[str]] = {}
    for r in rows:
        grouped.setdefault(str(r["session_id"]), []).append(str(r["name"]))
    return grouped


async def list_upcoming_templates_for_user(
    conn: asyncpg.Connection,
    user_id: str,
    *,
    within_days: int = 30,
    limit: int = 10,
) -> list[dict[str, Any]]:
    """List active recurring templates due within `within_days` for the caller."""
    rows = await conn.fetch(
        """
        SELECT
          rt.id AS template_id,
          rt.host_id,
          rt.title,
          rt.icon_key,
          rt.mode::text AS mode,
          rt.cadence::text AS cadence,
          rt.default_amount_paise,
          rt.next_run_date,
          (SELECT count(*) FROM public.recurring_members rm
           WHERE rm.template_id = rt.id AND rm.is_active = true)::int AS active_member_count
        FROM public.recurring_templates rt
        WHERE rt.is_active = true
          AND rt.is_draft = false
          AND rt.ended_at IS NULL
          AND rt.next_run_date <= (CURRENT_DATE + make_interval(days => $2))::date
          AND (
            rt.host_id = $1
            OR EXISTS (
              SELECT 1 FROM public.recurring_members rm2
              WHERE rm2.template_id = rt.id
                AND rm2.user_id = $1
                AND rm2.is_active = true
            )
          )
        ORDER BY rt.next_run_date ASC, rt.id ASC
        LIMIT $3;
        """,
        user_id,
        within_days,
        limit,
    )
    return [dict(r) for r in rows]


def _status_filter_sql(status_filter: str) -> str:
    """Return a constant parameterized SQL predicate for the validated status filter."""
    if status_filter == "live":
        return "AND s.status IN ('active', 'reviewing')"
    if status_filter == "drafts":
        return "AND s.status = 'draft' AND s.host_id = $1"
    if status_filter == "cancelled":
        return "AND s.status = 'cancelled'"
    if status_filter == "unpaid":
        return """
          AND s.status = 'finalized'
          AND (
            EXISTS (
              SELECT 1
              FROM public.participant_settlements ps
              JOIN public.session_participants sp_s
                ON sp_s.id = ps.participant_id
              WHERE ps.session_id = s.id
                AND COALESCE(ps.final_amount_paise, 0) > 0
                AND ps.pay_status IN ('unpaid', 'pending')
                AND (sp_s.user_id = $1 OR (s.host_id = $1 AND sp_s.role <> 'host'))
                AND NOT EXISTS (
                  SELECT 1 FROM public.session_transfers st_chk
                  WHERE st_chk.session_id = s.id
                )
            )
            OR EXISTS (
              SELECT 1
              FROM public.session_transfers st
              WHERE st.session_id = s.id
                AND st.pay_status IN ('unpaid', 'pending')
                AND (st.from_user_id = $1 OR st.to_user_id = $1 OR s.host_id = $1)
            )
          )
        """
    if status_filter == "settled":
        return """
          AND s.status = 'finalized'
          AND (
            (
              EXISTS (
                SELECT 1 FROM public.session_transfers st_has
                WHERE st_has.session_id = s.id
              )
              AND NOT EXISTS (
                SELECT 1 FROM public.session_transfers st_open
                WHERE st_open.session_id = s.id
                  AND st_open.pay_status IN ('unpaid', 'pending')
                  AND (
                    st_open.from_user_id = $1
                    OR st_open.to_user_id = $1
                    OR s.host_id = $1
                  )
              )
            )
            OR (
              NOT EXISTS (
                SELECT 1 FROM public.session_transfers st_none
                WHERE st_none.session_id = s.id
              )
              AND NOT EXISTS (
                SELECT 1
                FROM public.participant_settlements ps
                JOIN public.session_participants sp_s
                  ON sp_s.id = ps.participant_id
                WHERE ps.session_id = s.id
                  AND COALESCE(ps.final_amount_paise, 0) > 0
                  AND ps.pay_status IN ('unpaid', 'pending')
                  AND (sp_s.user_id = $1 OR (s.host_id = $1 AND sp_s.role <> 'host'))
              )
            )
          )
        """
    return "AND (s.status <> 'draft' OR s.host_id = $1)"


def _category_filter_sql(category_filter: str) -> str:
    """Return a constant SQL predicate for the validated category filter."""
    if category_filter == "travel":
        return "AND s.category IN ('travel_transit', 'travel_ride')"
    if category_filter == "food":
        return "AND s.category = 'food'"
    if category_filter == "subscription":
        return "AND s.category = 'subscription'"
    if category_filter == "other_purchase":
        return "AND s.category = 'other_purchase'"
    if category_filter == "other_ticket":
        return "AND s.category = 'other_ticket'"
    return ""


async def list_user_sessions_history(
    conn: asyncpg.Connection,
    user_id: str,
    *,
    status_filter: str,
    category_filter: str,
    include_events: bool,
    cursor_ts: datetime | None,
    cursor_id: str | None,
    limit: int,
) -> list[dict[str, Any]]:
    """Keyset-paginated chronological ledger of sessions matching validated filters."""
    event_clause = (
        ""
        if include_events
        else "AND NOT (s.status = 'finalized' AND s.event_id IS NOT NULL)"
    )
    status_clause = _status_filter_sql(status_filter)
    category_clause = _category_filter_sql(category_filter)
    params: list[Any] = [user_id]
    cursor_clause = ""
    if cursor_ts is not None and cursor_id is not None:
        params.extend([cursor_ts, cursor_id])
        cursor_clause = "AND (s.updated_at, s.id) < ($2::timestamptz, $3::uuid)"
    params.append(limit + 1)
    limit_idx = len(params)

    rows = await conn.fetch(
        f"""
        SELECT {_ACTIVITY_SESSION_COLUMNS}
        FROM public.sessions s
        WHERE EXISTS (
            SELECT 1 FROM public.session_participants sp_me
            WHERE sp_me.session_id = s.id AND sp_me.user_id = $1
          )
          {event_clause}
          {status_clause}
          {category_clause}
          {cursor_clause}
        ORDER BY s.updated_at DESC, s.id DESC
        LIMIT ${limit_idx};
        """,  # noqa: S608
        *params,
    )
    return [dict(r) for r in rows]
