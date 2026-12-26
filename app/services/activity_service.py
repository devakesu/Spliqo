"""Service layer for the unified Activity tab overview and keyset-paginated history.

MONEY & PRIVACY INVARIANTS:
- All amounts are integer paise only (zero floats).
- Balance Strip sums strictly `finalized` liabilities (`participant_settlements`
  or `session_transfers`, never both for the same session).
- Subscription overdue bundles are already counted inside finalized sessions and
  are NEVER double-counted into `you_owe_paise` / `owed_to_you_paise`.
- Non-host callers never receive other participants' settlement rows.
"""

import base64
import json
import uuid
from dataclasses import dataclass, field
from datetime import datetime
from typing import Any, cast

import asyncpg

from app.core.config import settings
from app.core.database import get_db_connection
from app.core.errors import SpliqoBaseError
from app.repositories import activity_repo, subscriptions_repo
from app.schemas.activity import (
    ActivityBalanceSummary,
    ActivityHistoryResponse,
    ActivityNudgeKind,
    ActivityOverviewResponse,
    ActivitySessionItem,
    ActivityTransferItem,
    ActivityUpcomingSubscriptionItem,
)
from app.schemas.subscriptions import (
    HostPendingMemberBundleResponse,
    OverdueCycleItemResponse,
    OverdueHostBundleResponse,
    SubscriptionCycleSummaryResponse,
)

_ALLOWED_NUDGE_KINDS = frozenset(
    {"cycle_created", "variable_bill_due", "day_3", "day_7", "manual_host"},
)


def _parse_bill_metadata(raw: Any) -> dict[str, str]:
    """Safely normalize JSONB bill_metadata into a string-to-string dict."""
    if isinstance(raw, str):
        try:
            decoded = json.loads(raw)
        except json.JSONDecodeError:
            return {}
        raw = decoded
    if not isinstance(raw, dict):
        return {}
    return {
        str(k): str(v)
        for k, v in cast("dict[Any, Any]", raw).items()
        if isinstance(k, str) and isinstance(v, str)
    }


def _to_nudge_kind(raw: str | None) -> ActivityNudgeKind | None:
    if raw is not None and raw in _ALLOWED_NUDGE_KINDS:
        return cast("ActivityNudgeKind", raw)
    return None


def _encode_cursor(ts: datetime, session_id: str) -> str:
    payload = json.dumps({"ts": ts.isoformat(), "id": session_id}).encode("utf-8")
    return base64.urlsafe_b64encode(payload).decode("ascii").rstrip("=")


def _decode_cursor(cursor: str | None) -> tuple[datetime | None, str | None]:
    if cursor is None or not cursor.strip():
        return None, None
    try:
        padded = cursor.strip() + "=" * (-len(cursor.strip()) % 4)
        decoded = json.loads(base64.urlsafe_b64decode(padded.encode("ascii")))
        if not isinstance(decoded, dict):
            raise ValueError("cursor must be an object")
        raw_ts = cast("dict[str, Any]", decoded).get("ts")
        raw_id = cast("dict[str, Any]", decoded).get("id")
        if not isinstance(raw_ts, str) or not isinstance(raw_id, str):
            raise ValueError("cursor missing fields")
        ts = datetime.fromisoformat(raw_ts)
        parsed_id = str(uuid.UUID(raw_id))
        return ts, parsed_id
    except (ValueError, TypeError, json.JSONDecodeError) as exc:
        raise SpliqoBaseError(
            code="invalid_cursor",
            message="Invalid pagination cursor.",
            status_code=422,
        ) from exc


def _build_cycle_summary(row: dict[str, Any]) -> SubscriptionCycleSummaryResponse:
    host_id = str(row["host_id"])
    template_host_id = str(row.get("template_host_id") or host_id)
    return SubscriptionCycleSummaryResponse(
        session_id=str(row["session_id"]),
        template_id=str(row["template_id"]) if row.get("template_id") else None,
        cycle_key=row.get("cycle_key"),
        title=str(row["title"]),
        status=str(row["status"]),
        total_paise=int(row["total_paise"]),
        host_id=host_id,
        host_display_name=str(row.get("host_display_name") or "Host"),
        is_payer_overridden=(host_id != template_host_id),
        participant_count=int(row.get("participant_count") or 0),
        settled_count=int(row.get("settled_count") or 0),
        my_amount_paise=row.get("my_amount_paise"),
        my_pay_status=row.get("my_pay_status"),
        created_at=row.get("created_at"),
    )


def _group_overdue_by_host(
    rows: list[dict[str, Any]],
) -> list[OverdueHostBundleResponse]:
    grouped: dict[str, dict[str, Any]] = {}
    for r in rows:
        host_id = str(r["host_id"])
        bucket = grouped.setdefault(
            host_id,
            {
                "host_id": host_id,
                "host_display_name": str(r.get("host_display_name") or "Host"),
                "total_amount_paise": 0,
                "cycles": [],
            },
        )
        amt = int(r["amount_paise"])
        bucket["total_amount_paise"] += amt
        bucket["cycles"].append(
            OverdueCycleItemResponse(
                session_id=str(r["session_id"]),
                template_id=str(r["template_id"]) if r.get("template_id") else None,
                template_title=str(r["template_title"]),
                icon_key=str(r.get("icon_key") or "subscription"),
                cycle_key=r.get("cycle_key"),
                amount_paise=amt,
                pay_status=str(r["pay_status"]),
                created_at=r.get("created_at"),
            ),
        )
    return [OverdueHostBundleResponse(**b) for b in grouped.values()]


def _group_host_pending_by_member(
    rows: list[dict[str, Any]],
) -> list[HostPendingMemberBundleResponse]:
    grouped: dict[str, dict[str, Any]] = {}
    for r in rows:
        key = str(r.get("member_user_id") or r.get("member_display_name"))
        bucket = grouped.setdefault(
            key,
            {
                "member_user_id": (
                    str(r["member_user_id"]) if r.get("member_user_id") else None
                ),
                "member_display_name": str(r.get("member_display_name") or "Member"),
                "total_amount_paise": 0,
                "cycles": [],
            },
        )
        amt = int(r["amount_paise"])
        bucket["total_amount_paise"] += amt
        bucket["cycles"].append(
            {
                "session_id": str(r["session_id"]),
                "participant_id": str(r["participant_id"]),
                "template_title": str(r["template_title"]),
                "cycle_key": r.get("cycle_key"),
                "amount_paise": amt,
            },
        )
    return [HostPendingMemberBundleResponse(**b) for b in grouped.values()]


def _group_by_session(rows: list[dict[str, Any]]) -> dict[str, list[dict[str, Any]]]:
    grouped: dict[str, list[dict[str, Any]]] = {}
    for r in rows:
        grouped.setdefault(str(r["session_id"]), []).append(r)
    return grouped


def _extract_participant_summary(
    participants: list[dict[str, Any]],
    user_id: str,
    host_id: str,
) -> dict[str, Any]:
    completed_count = 0
    host_name = "Host"
    my_role = "host" if host_id == user_id else "participant"
    my_pid: str | None = None
    my_done = False
    my_accepted = my_role == "host"
    for p in participants:
        if p.get("selection_completed_at") is not None:
            completed_count += 1
        role = str(p.get("role") or "participant")
        if role == "host":
            raw_name = str(p.get("display_name") or "").strip()
            if raw_name:
                host_name = raw_name
        if p.get("user_id") is not None and str(p["user_id"]) == user_id:
            my_pid = str(p["id"])
            my_role = role
            my_done = p.get("selection_completed_at") is not None
            my_accepted = role == "host" or p.get("accepted_at") is not None
    return {
        "participant_count": max(1, len(participants)),
        "completed_count": completed_count,
        "host_display_name": host_name,
        "my_role": my_role,
        "my_pid": my_pid,
        "my_done": my_done,
        "my_accepted": my_accepted,
    }


def _compute_settlement_stats(
    settlements: list[dict[str, Any]],
    *,
    is_host: bool,
    my_pid: str | None,
) -> dict[str, Any]:
    my_amount: int | None = None
    my_pref = "undecided"
    my_status = "unpaid"
    unpaid_count = 0
    pay_later_count = 0
    pending_count = 0
    settled_count = 0
    outstanding_paise = 0

    for st in settlements:
        pid = str(st["participant_id"])
        amt = int(st.get("final_amount_paise") or 0)
        pref = str(st.get("pay_preference") or "undecided")
        status = str(st.get("pay_status") or "unpaid")
        if my_pid is not None and pid == my_pid:
            my_amount = amt
            my_pref = pref
            my_status = status
        if not is_host or str(st.get("participant_role")) == "host":
            continue
        if status == "paid" or amt <= 0:
            settled_count += 1
        elif status == "pending":
            pending_count += 1
            outstanding_paise += amt
        else:
            unpaid_count += 1
            outstanding_paise += amt
            if pref == "pay_later":
                pay_later_count += 1

    return {
        "my_final_amount_paise": my_amount,
        "my_pay_preference": my_pref,
        "my_pay_status": my_status,
        "unpaid_count": unpaid_count,
        "pay_later_count": pay_later_count,
        "pending_confirmation_count": pending_count,
        "settled_count": settled_count,
        "outstanding_paise": outstanding_paise,
    }


def _compute_transfer_stats(
    transfers: list[dict[str, Any]],
    user_id: str,
) -> dict[str, Any]:
    """Summarize visible transfers for a session (used when `has_transfers` is True)."""
    unpaid_count = 0
    pending_count = 0
    settled_count = 0
    outstanding_paise = 0
    my_outgoing_paise = 0
    my_outgoing_status = "paid"

    for t in transfers:
        status = str(t.get("pay_status") or "unpaid")
        amt = int(t.get("amount_paise") or 0)
        from_uid = str(t["from_user_id"]) if t.get("from_user_id") else None
        if status == "paid":
            settled_count += 1
        elif status == "pending":
            pending_count += 1
            outstanding_paise += amt
        else:
            unpaid_count += 1
            outstanding_paise += amt
        if from_uid == user_id and status != "paid":
            my_outgoing_paise += amt
            if status == "unpaid" or my_outgoing_status == "paid":
                my_outgoing_status = status

    return {
        "my_final_amount_paise": my_outgoing_paise if my_outgoing_paise > 0 else None,
        "my_pay_preference": "pay_to_host" if my_outgoing_paise > 0 else "undecided",
        "my_pay_status": my_outgoing_status,
        "unpaid_count": unpaid_count,
        "pay_later_count": 0,
        "pending_confirmation_count": pending_count,
        "settled_count": settled_count,
        "outstanding_paise": outstanding_paise,
    }


def _build_session_item(
    session_row: dict[str, Any],
    *,
    user_id: str,
    participants: list[dict[str, Any]],
    settlements: list[dict[str, Any]],
    transfers: list[dict[str, Any]],
    has_transfers: bool,
    nudge: tuple[str, datetime] | None,
    assigned_names: list[str],
) -> ActivitySessionItem:
    host_id = str(session_row["host_id"])
    status = str(session_row["status"])
    p_info = _extract_participant_summary(participants, user_id, host_id)
    is_host = p_info["my_role"] == "host"

    if has_transfers:
        stats = _compute_transfer_stats(transfers, user_id)
    else:
        stats = _compute_settlement_stats(
            settlements,
            is_host=is_host,
            my_pid=p_info["my_pid"],
        )

    is_settled = False
    if status == "finalized":
        if has_transfers or is_host:
            is_settled = (
                stats["unpaid_count"] == 0 and stats["pending_confirmation_count"] == 0
            )
        else:
            amt = stats["my_final_amount_paise"]
            is_settled = amt is None or amt <= 0 or stats["my_pay_status"] == "paid"

    nudge_kind: ActivityNudgeKind | None = None
    nudge_at: datetime | None = None
    if nudge is not None:
        raw_kind, raw_at = nudge
        show_nudge = (status == "draft" and raw_kind == "variable_bill_due") or (
            status == "finalized"
            and (
                (not is_host and stats["my_pay_status"] == "unpaid")
                or (is_host and stats["unpaid_count"] > 0)
            )
        )
        if show_nudge:
            nudge_kind = _to_nudge_kind(raw_kind)
            nudge_at = raw_at

    return ActivitySessionItem(
        session_id=str(session_row["id"]),
        title=str(session_row["title"]),
        category=str(session_row.get("category") or "food"),  # type: ignore[arg-type]
        status=status,  # type: ignore[arg-type]
        total_paise=int(session_row["total_paise"]),
        my_role=p_info["my_role"],
        is_host=is_host,
        my_accepted=p_info["my_accepted"],
        my_selection_completed=p_info["my_done"],
        participant_count=p_info["participant_count"],
        completed_count=p_info["completed_count"],
        host_display_name=p_info["host_display_name"],
        template_id=(
            str(session_row["template_id"]) if session_row.get("template_id") else None
        ),
        cycle_key=session_row.get("cycle_key"),
        bill_metadata=_parse_bill_metadata(session_row.get("bill_metadata")),
        has_transfers=has_transfers,
        my_final_amount_paise=stats["my_final_amount_paise"],
        my_pay_preference=stats["my_pay_preference"],
        my_pay_status=stats["my_pay_status"],
        unpaid_count=stats["unpaid_count"],
        pay_later_count=stats["pay_later_count"],
        pending_confirmation_count=stats["pending_confirmation_count"],
        settled_count=stats["settled_count"],
        outstanding_paise=stats["outstanding_paise"],
        is_settled=is_settled,
        latest_nudge_kind=nudge_kind,
        latest_nudge_at=nudge_at,
        my_assigned_item_names=assigned_names,
        created_at=session_row.get("created_at"),
        updated_at=session_row.get("updated_at"),
        finalized_at=session_row.get("finalized_at"),
    )


async def _hydrate_sessions(
    conn: asyncpg.Connection,
    session_rows: list[dict[str, Any]],
    user_id: str,
) -> list[ActivitySessionItem]:
    if not session_rows:
        return []
    session_ids = [str(r["id"]) for r in session_rows]
    participants = await activity_repo.list_participants_for_sessions(conn, session_ids)
    settlements = await activity_repo.list_visible_settlements_for_sessions(
        conn,
        session_ids,
        user_id,
    )
    transfer_session_ids = await activity_repo.list_session_ids_with_transfers(
        conn,
        session_ids,
    )
    transfers = (
        await activity_repo.list_transfers_for_sessions_visible(
            conn,
            sorted(transfer_session_ids),
            user_id,
        )
        if transfer_session_ids
        else []
    )
    nudges = await activity_repo.list_latest_nudges_for_sessions(
        conn,
        session_ids,
        user_id,
    )

    participants_by_sid = _group_by_session(participants)
    settlements_by_sid = _group_by_session(settlements)
    transfers_by_sid = _group_by_session(transfers)

    # Fetch assigned travel ticket/leg names only for unaccepted travel invites.
    pending_travel_sids: list[str] = []
    pending_travel_pids: list[str] = []
    for s in session_rows:
        cat = str(s.get("category") or "food")
        if cat not in ("travel_transit", "travel_ride"):
            continue
        sid = str(s["id"])
        for p in participants_by_sid.get(sid, []):
            is_me = p.get("user_id") is not None and str(p["user_id"]) == user_id
            if is_me and str(p.get("role")) != "host" and p.get("accepted_at") is None:
                pending_travel_sids.append(sid)
                pending_travel_pids.append(str(p["id"]))
    assigned_by_sid = await activity_repo.list_assigned_travel_item_names(
        conn,
        pending_travel_sids,
        pending_travel_pids,
    )

    return [
        _build_session_item(
            s,
            user_id=user_id,
            participants=participants_by_sid.get(str(s["id"]), []),
            settlements=settlements_by_sid.get(str(s["id"]), []),
            transfers=transfers_by_sid.get(str(s["id"]), []),
            has_transfers=str(s["id"]) in transfer_session_ids,
            nudge=nudges.get(str(s["id"])),
            assigned_names=assigned_by_sid.get(str(s["id"]), []),
        )
        for s in session_rows
    ]


def _to_transfer_item(
    row: dict[str, Any],
    user_id: str,
) -> ActivityTransferItem:
    from_uid = str(row["from_user_id"]) if row.get("from_user_id") else None
    direction = "outgoing" if from_uid == user_id else "incoming"
    return ActivityTransferItem(
        transfer_id=str(row["transfer_id"]),
        session_id=str(row["session_id"]),
        session_title=str(row["session_title"]),
        session_category=str(row.get("session_category") or "other_purchase"),  # type: ignore[arg-type]
        bill_metadata=_parse_bill_metadata(row.get("bill_metadata")),
        from_name=str(row["from_name"]),
        to_name=str(row["to_name"]),
        direction=direction,  # type: ignore[arg-type]
        amount_paise=int(row["amount_paise"]),
        pay_status=str(row["pay_status"]),  # type: ignore[arg-type]
        marked_pending_at=row.get("marked_pending_at"),
        updated_at=row.get("updated_at"),
    )


def _accumulate_guest_session_balance(
    balances: ActivityBalanceSummary,
    item: ActivitySessionItem,
) -> None:
    amt = int(item.my_final_amount_paise or 0)
    if amt <= 0:
        return
    if item.my_pay_status == "unpaid":
        balances.you_owe_paise += amt
        balances.you_owe_count += 1
        if item.my_pay_preference == "pay_later":
            balances.pay_later_paise += amt
            balances.pay_later_count += 1
    elif item.my_pay_status == "pending":
        balances.awaiting_confirmation_outgoing_paise += amt
        balances.awaiting_confirmation_outgoing_count += 1


def _accumulate_session_balance(
    balances: ActivityBalanceSummary,
    item: ActivitySessionItem,
    host_pending_paise_by_sid: dict[str, int],
) -> None:
    """Update Balance Strip for one standard finalized session (zero double-counting)."""
    if item.status != "finalized" or item.has_transfers:
        return
    if not item.is_host:
        _accumulate_guest_session_balance(balances, item)
        return
    if item.outstanding_paise > 0:
        balances.owed_to_you_paise += item.outstanding_paise
        balances.owed_to_you_count += 1
    if item.pending_confirmation_count > 0:
        balances.pending_confirmations_incoming_count += item.pending_confirmation_count
        balances.pending_confirmations_incoming_paise += host_pending_paise_by_sid.get(
            item.session_id,
            0,
        )


def _accumulate_transfer_balance(
    balances: ActivityBalanceSummary,
    tr: ActivityTransferItem,
) -> None:
    """Update Balance Strip for one active multi-payer transfer."""
    if tr.direction == "outgoing":
        if tr.pay_status == "unpaid":
            balances.you_owe_paise += tr.amount_paise
            balances.you_owe_count += 1
        elif tr.pay_status == "pending":
            balances.awaiting_confirmation_outgoing_paise += tr.amount_paise
            balances.awaiting_confirmation_outgoing_count += 1
        return

    balances.owed_to_you_paise += tr.amount_paise
    balances.owed_to_you_count += 1
    if tr.pay_status == "pending":
        balances.pending_confirmations_incoming_count += 1
        balances.pending_confirmations_incoming_paise += tr.amount_paise


@dataclass
class _OverviewBuckets:
    pending_confirmations_sessions: list[ActivitySessionItem] = field(
        default_factory=list[ActivitySessionItem],
    )
    unaccepted_invites: list[ActivitySessionItem] = field(
        default_factory=list[ActivitySessionItem],
    )
    host_reviewing_sessions: list[ActivitySessionItem] = field(
        default_factory=list[ActivitySessionItem],
    )
    pay_later_sessions: list[ActivitySessionItem] = field(
        default_factory=list[ActivitySessionItem],
    )
    unpaid_sessions: list[ActivitySessionItem] = field(
        default_factory=list[ActivitySessionItem],
    )
    awaiting_confirmation_sessions: list[ActivitySessionItem] = field(
        default_factory=list[ActivitySessionItem],
    )
    waiting_to_collect_sessions: list[ActivitySessionItem] = field(
        default_factory=list[ActivitySessionItem],
    )
    live_sessions: list[ActivitySessionItem] = field(
        default_factory=list[ActivitySessionItem],
    )
    draft_sessions: list[ActivitySessionItem] = field(
        default_factory=list[ActivitySessionItem],
    )


def _classify_finalized_session(
    buckets: _OverviewBuckets,
    item: ActivitySessionItem,
    *,
    overdue_sub_sids: set[str],
    host_pending_sub_sids: set[str],
) -> None:
    if item.is_host:
        if item.pending_confirmation_count > 0:
            if item.session_id not in host_pending_sub_sids:
                buckets.pending_confirmations_sessions.append(item)
        elif item.unpaid_count > 0:
            buckets.waiting_to_collect_sessions.append(item)
        return
    if item.session_id in overdue_sub_sids or (item.my_final_amount_paise or 0) <= 0:
        return
    if item.my_pay_status == "pending":
        buckets.awaiting_confirmation_sessions.append(item)
    elif item.my_pay_status == "unpaid":
        target = (
            buckets.pay_later_sessions
            if item.my_pay_preference == "pay_later"
            else buckets.unpaid_sessions
        )
        target.append(item)


def _classify_overview_session(
    buckets: _OverviewBuckets,
    item: ActivitySessionItem,
    *,
    overdue_sub_sids: set[str],
    host_pending_sub_sids: set[str],
    variable_draft_sids: set[str],
) -> None:
    if item.status == "draft":
        if item.is_host and item.session_id not in variable_draft_sids:
            buckets.draft_sessions.append(item)
        return
    if item.status in ("active", "reviewing"):
        if not item.is_host and not item.my_accepted:
            buckets.unaccepted_invites.append(item)
        elif item.status == "reviewing" and item.is_host:
            buckets.host_reviewing_sessions.append(item)
        else:
            buckets.live_sessions.append(item)
        return
    if item.status == "finalized" and not item.has_transfers:
        _classify_finalized_session(
            buckets,
            item,
            overdue_sub_sids=overdue_sub_sids,
            host_pending_sub_sids=host_pending_sub_sids,
        )


def _compute_host_pending_paise_map(
    settlements: list[dict[str, Any]],
    user_id: str,
) -> dict[str, int]:
    """Sum pending confirmation paise per session for host-owned sessions."""
    totals: dict[str, int] = {}
    for st in settlements:
        if str(st.get("participant_role")) == "host":
            continue
        if str(st.get("participant_user_id") or "") == user_id:
            continue
        if str(st.get("pay_status")) != "pending":
            continue
        amt = int(st.get("final_amount_paise") or 0)
        if amt <= 0:
            continue
        sid = str(st["session_id"])
        totals[sid] = totals.get(sid, 0) + amt
    return totals


async def get_activity_overview(user_id: str) -> ActivityOverviewResponse:
    """Build the unified Action overview across all categories, states, and reminders."""
    include_events = settings.enable_events_feature
    async with get_db_connection() as conn:
        actionable_rows = await activity_repo.list_actionable_sessions_for_user(
            conn,
            user_id,
            include_events=include_events,
        )
        total_history_count = await activity_repo.count_user_sessions(
            conn,
            user_id,
            include_events=include_events,
        )
        transfer_rows = await activity_repo.list_active_transfers_for_user(
            conn,
            user_id,
            include_events=include_events,
        )
        upcoming_rows = await activity_repo.list_upcoming_templates_for_user(
            conn,
            user_id,
        )
        overdue_rows = await subscriptions_repo.list_unpaid_cycles_for_user(
            conn,
            user_id,
        )
        host_pending_rows = (
            await subscriptions_repo.list_host_pending_subscription_cycles(
                conn,
                user_id,
            )
        )
        variable_draft_rows = (
            await subscriptions_repo.list_pending_variable_drafts_for_host(
                conn,
                user_id,
            )
        )
        items = await _hydrate_sessions(conn, actionable_rows, user_id)
        settlements = await activity_repo.list_visible_settlements_for_sessions(
            conn,
            [str(r["id"]) for r in actionable_rows],
            user_id,
        )

    overdue_bundles = _group_overdue_by_host(overdue_rows)
    host_pending_bundles = _group_host_pending_by_member(host_pending_rows)
    pending_variable_bills = [_build_cycle_summary(d) for d in variable_draft_rows]

    overdue_sub_sids = {str(r["session_id"]) for r in overdue_rows}
    host_pending_sub_sids = {str(r["session_id"]) for r in host_pending_rows}
    variable_draft_sids = {str(r["session_id"]) for r in variable_draft_rows}
    host_pending_paise_by_sid = _compute_host_pending_paise_map(settlements, user_id)

    overdue_nudges: dict[str, ActivityNudgeKind] = {
        item.session_id: item.latest_nudge_kind
        for item in items
        if item.session_id in overdue_sub_sids and item.latest_nudge_kind is not None
    }

    transfer_items = [_to_transfer_item(r, user_id) for r in transfer_rows]
    balances = ActivityBalanceSummary()
    buckets = _OverviewBuckets()

    for item in items:
        _accumulate_session_balance(balances, item, host_pending_paise_by_sid)
        _classify_overview_session(
            buckets,
            item,
            overdue_sub_sids=overdue_sub_sids,
            host_pending_sub_sids=host_pending_sub_sids,
            variable_draft_sids=variable_draft_sids,
        )
    for tr in transfer_items:
        _accumulate_transfer_balance(balances, tr)

    upcoming_items = [
        ActivityUpcomingSubscriptionItem(
            template_id=str(r["template_id"]),
            title=str(r["title"]),
            icon_key=str(r.get("icon_key") or "subscription"),
            mode=str(r["mode"]),  # type: ignore[arg-type]
            cadence=str(r["cadence"]),  # type: ignore[arg-type]
            default_amount_paise=(
                int(r["default_amount_paise"])
                if r.get("default_amount_paise") is not None
                else None
            ),
            next_run_date=r["next_run_date"],
            is_host=str(r["host_id"]) == user_id,
            active_member_count=int(r.get("active_member_count") or 0),
        )
        for r in upcoming_rows
    ]

    return ActivityOverviewResponse(
        balances=balances,
        pending_confirmations_sessions=buckets.pending_confirmations_sessions,
        pending_confirmations_transfers=[
            t
            for t in transfer_items
            if t.direction == "incoming" and t.pay_status == "pending"
        ],
        host_pending_subscriptions=host_pending_bundles,
        unaccepted_invites=buckets.unaccepted_invites,
        pending_variable_bills=pending_variable_bills,
        host_reviewing_sessions=buckets.host_reviewing_sessions,
        overdue_subscriptions=overdue_bundles,
        overdue_subscription_nudges=overdue_nudges,
        pay_later_sessions=buckets.pay_later_sessions,
        unpaid_sessions=buckets.unpaid_sessions,
        outgoing_transfers=[t for t in transfer_items if t.direction == "outgoing"],
        awaiting_confirmation_sessions=buckets.awaiting_confirmation_sessions,
        waiting_to_collect_sessions=buckets.waiting_to_collect_sessions,
        incoming_unpaid_transfers=[
            t
            for t in transfer_items
            if t.direction == "incoming" and t.pay_status == "unpaid"
        ],
        live_sessions=buckets.live_sessions,
        draft_sessions=buckets.draft_sessions,
        upcoming_subscriptions=upcoming_items,
        total_history_count=total_history_count,
    )


async def list_activity_history(
    user_id: str,
    *,
    status_filter: str = "all",
    category_filter: str = "all",
    cursor: str | None = None,
    limit: int = 25,
) -> ActivityHistoryResponse:
    """Return a keyset-paginated chronological ledger of visible user sessions."""
    cursor_ts, cursor_id = _decode_cursor(cursor)
    bounded_limit = max(1, min(limit, 50))
    include_events = settings.enable_events_feature

    async with get_db_connection() as conn:
        rows = await activity_repo.list_user_sessions_history(
            conn,
            user_id,
            status_filter=status_filter,
            category_filter=category_filter,
            include_events=include_events,
            cursor_ts=cursor_ts,
            cursor_id=cursor_id,
            limit=bounded_limit,
        )
        has_more = len(rows) > bounded_limit
        page_rows = rows[:bounded_limit]
        items = await _hydrate_sessions(conn, page_rows, user_id)

    next_cursor: str | None = None
    if has_more and page_rows:
        last = page_rows[-1]
        last_ts = last.get("updated_at")
        if isinstance(last_ts, datetime):
            next_cursor = _encode_cursor(last_ts, str(last["id"]))

    return ActivityHistoryResponse(
        items=items,
        next_cursor=next_cursor,
        has_more=has_more,
    )
