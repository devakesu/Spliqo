"""Service for Phase 4 Multi-Expense Events, Debt Simplification, and Event Settlements.

DEFERRED: Events & Group Trips is gated off behind settings.enable_events_feature (Coming Soon).

CONCURRENCY & SECURITY INVARIANTS:
- Global lock order: events -> sessions -> session_participants -> item_claims (STANDARDS.md §8.7).
- Money is strictly integer paise across all balance and transfer calculations.
- Privacy: event_settlements returned to non-organizers only contain rows where
  the caller is from_user_id or to_user_id.
- Zero-custody UPI hand-off: payee VPA/phone decrypted ONLY inside payment-intent
  for the unpaid debtor.
"""

import hashlib
import secrets
from collections import defaultdict
from datetime import UTC, datetime, timedelta
from typing import Any

from app.core.config import settings
from app.core.database import get_db_connection
from app.core.errors import (
    ConflictError,
    FeatureDisabledError,
    ForbiddenError,
    NotFoundError,
    SpliqoBaseError,
)
from app.core.infra.logging import capture_invariant_violation
from app.core.security.fle import compute_blind_index, get_envelope_encryptor
from app.domain.debt_simplifier import (
    compute_pairwise_transfers,
    simplify_debts,
)
from app.repositories import (
    audit_repo,
    events_repo,
    idempotency_repo,
    sessions_repo,
    settlements_repo,
    users_repo,
)
from app.schemas.events import (
    AddEventMembersRequest,
    AttachSessionRequest,
    CreateEventRequest,
    EventDetailResponse,
    EventInvitePreviewResponse,
    EventInviteResponse,
    EventMemberResponse,
    EventNetBalanceResponse,
    EventPaymentIntentResponse,
    EventPreviewTransferResponse,
    EventSessionSummaryResponse,
    EventSettlementResponse,
    EventsHubResponse,
    EventSummaryResponse,
    JoinEventRequest,
    JoinEventResponse,
    SettleEventResponse,
    UpdateEventRequest,
)
from app.services.payments_service import _format_indian_upi_phone
from app.services.sessions_service import _parse_bill_metadata


def require_events_feature_enabled() -> None:
    """DEFERRED: Gate Events & Group Trips endpoints and session event linking."""
    if not settings.enable_events_feature:
        raise FeatureDisabledError(
            message="Events & Group Trips is coming soon.",
        )


_MAX_EVENTS_PER_USER = 50
_MAX_EVENT_MEMBERS = 30
_INVITE_TTL_DAYS = 14


def _iso(val: Any) -> str | None:
    return val.isoformat() if isinstance(val, datetime) else None


def _format_amount_paise(amount_paise: int) -> str:
    return f"{amount_paise // 100}.{amount_paise % 100:02d}"


def _to_member_response(row: dict[str, Any]) -> EventMemberResponse:
    return EventMemberResponse(
        id=str(row["id"]),
        event_id=str(row["event_id"]),
        user_id=str(row["user_id"]) if row.get("user_id") is not None else None,
        role=row["role"],
        display_name=str(row["display_name"]),
        is_active=bool(row["is_active"]),
        is_placeholder=row.get("user_id") is None,
        joined_at=_iso(row.get("joined_at")) or "",
    )


def _to_settlement_response(row: dict[str, Any]) -> EventSettlementResponse:
    return EventSettlementResponse(
        id=str(row["id"]),
        event_id=str(row["event_id"]),
        from_member_id=str(row["from_member_id"]),
        to_member_id=str(row["to_member_id"]),
        from_user_id=(
            str(row["from_user_id"]) if row.get("from_user_id") is not None else None
        ),
        to_user_id=(
            str(row["to_user_id"]) if row.get("to_user_id") is not None else None
        ),
        from_name=str(row["from_name"]),
        to_name=str(row["to_name"]),
        amount_paise=int(row["amount_paise"]),
        pay_status=str(row["pay_status"]),  # type: ignore[arg-type]
        marked_pending_at=_iso(row.get("marked_pending_at")),
        confirmed_at=_iso(row.get("confirmed_at")),
        created_at=_iso(row.get("created_at")),
        updated_at=_iso(row.get("updated_at")),
    )


def _resolve_member_id_for_participant(
    participant: dict[str, Any],
    members_by_user: dict[str, str],
    members_by_phone: dict[str, str],
    members_by_name: dict[str, str],
) -> str | None:
    uid = participant.get("user_id")
    if uid is not None and str(uid) in members_by_user:
        return members_by_user[str(uid)]
    bidx = participant.get("phone_number_bidx")
    if bidx is not None and str(bidx) in members_by_phone:
        return members_by_phone[str(bidx)]
    name_key = str(participant.get("display_name") or "").strip().lower()
    return members_by_name.get(name_key)


def _sum_session_paid(
    session_row: dict[str, Any],
    s_parts: list[dict[str, Any]],
    s_payers: list[dict[str, Any]],
    pid_to_mid: dict[str, str],
) -> dict[str, int]:
    s_paid: dict[str, int] = defaultdict(int)
    pos_payers = [pr for pr in s_payers if int(pr["paid_paise"]) > 0]
    if pos_payers:
        for pr in pos_payers:
            mid = pid_to_mid.get(str(pr["participant_id"]))
            if mid is not None:
                s_paid[mid] += int(pr["paid_paise"])
        return s_paid
    host_p = next((p for p in s_parts if p["role"] == "host"), None)
    if host_p is not None:
        host_mid = pid_to_mid.get(str(host_p["id"]))
        if host_mid is not None:
            s_paid[host_mid] += int(session_row["total_paise"])
    return s_paid


def _accumulate_session_ledger(
    *,
    session_row: dict[str, Any],
    s_parts: list[dict[str, Any]],
    s_settlements: list[dict[str, Any]],
    s_payers: list[dict[str, Any]],
    members_by_user: dict[str, str],
    members_by_phone: dict[str, str],
    members_by_name: dict[str, str],
    paid: dict[str, int],
    consumed: dict[str, int],
) -> dict[str, int] | None:
    if session_row["status"] != "finalized" or not s_parts:
        return None
    pid_to_mid = {
        str(p["id"]): mid
        for p in s_parts
        if (
            mid := _resolve_member_id_for_participant(
                p,
                members_by_user,
                members_by_phone,
                members_by_name,
            )
        )
        is not None
    }
    s_consumed: dict[str, int] = defaultdict(int)
    for ps in s_settlements:
        mid = pid_to_mid.get(str(ps["participant_id"]))
        if mid is not None:
            s_consumed[mid] += int(ps.get("final_amount_paise") or 0)
    s_paid = _sum_session_paid(session_row, s_parts, s_payers, pid_to_mid)
    s_net: dict[str, int] = {}
    for mid in set(s_paid) | set(s_consumed):
        p_amt = s_paid.get(mid, 0)
        c_amt = s_consumed.get(mid, 0)
        paid[mid] = paid.get(mid, 0) + p_amt
        consumed[mid] = consumed.get(mid, 0) + c_amt
        s_net[mid] = p_amt - c_amt
    return s_net if sum(s_net.values()) == 0 else None


def _compute_ledger(
    *,
    members: list[dict[str, Any]],
    sessions: list[dict[str, Any]],
    participants_by_session: dict[str, list[dict[str, Any]]],
    settlements_by_session: dict[str, list[dict[str, Any]]],
    payers_by_session: dict[str, list[dict[str, Any]]],
) -> tuple[dict[str, int], dict[str, int], dict[str, int], list[dict[str, int]]]:
    """Compute exact integer-paise paid, consumed, net maps, and per-session net dicts."""
    paid: dict[str, int] = {str(m["id"]): 0 for m in members}
    consumed: dict[str, int] = {str(m["id"]): 0 for m in members}
    members_by_user = {
        str(m["user_id"]): str(m["id"]) for m in members if m.get("user_id") is not None
    }
    members_by_phone = {
        str(m["phone_number_bidx"]): str(m["id"])
        for m in members
        if m.get("phone_number_bidx") is not None
    }
    members_by_name = {
        str(m["display_name"]).strip().lower(): str(m["id"]) for m in members
    }
    session_nets: list[dict[str, int]] = []
    for s in sessions:
        sid = str(s["id"])
        s_net = _accumulate_session_ledger(
            session_row=s,
            s_parts=participants_by_session.get(sid, []),
            s_settlements=settlements_by_session.get(sid, []),
            s_payers=payers_by_session.get(sid, []),
            members_by_user=members_by_user,
            members_by_phone=members_by_phone,
            members_by_name=members_by_name,
            paid=paid,
            consumed=consumed,
        )
        if s_net is not None:
            session_nets.append(s_net)
    net = {mid: paid[mid] - consumed[mid] for mid in paid}
    return paid, consumed, net, session_nets


async def ensure_session_participants_in_event(
    conn: Any,
    event_id: str,
    participants: list[dict[str, Any]],
) -> None:
    """Auto-add missing session participants into event_members when attaching a session."""
    members = await events_repo.list_event_members(conn, event_id, active_only=True)
    by_user = {str(m["user_id"]) for m in members if m.get("user_id") is not None}
    by_phone = {
        str(m["phone_number_bidx"])
        for m in members
        if m.get("phone_number_bidx") is not None
    }
    by_name = {str(m["display_name"]).strip().lower() for m in members}
    active_count = len(members)

    for p in participants:
        uid = str(p["user_id"]) if p.get("user_id") is not None else None
        bidx = (
            str(p["phone_number_bidx"])
            if p.get("phone_number_bidx") is not None
            else None
        )
        name_key = str(p["display_name"]).strip().lower()
        if (uid and uid in by_user) or (bidx and bidx in by_phone):
            continue
        if uid is None and bidx is None and name_key in by_name:
            continue
        if active_count >= _MAX_EVENT_MEMBERS:
            raise ConflictError("Event cannot exceed 30 members.")
        await events_repo.add_event_member(
            conn,
            event_id=event_id,
            user_id=uid,
            role="participant",
            display_name=str(p["display_name"]),
            phone_number_bidx=bidx,
        )
        if uid:
            by_user.add(uid)
        if bidx:
            by_phone.add(bidx)
        by_name.add(name_key)
        active_count += 1


async def _authorize_event_member(
    conn: Any,
    event_id: str,
    user_id: str,
) -> tuple[dict[str, Any], bool]:
    event_row = await events_repo.get_event_by_id(conn, event_id)
    if not event_row or event_row["status"] == "cancelled":
        raise NotFoundError("Event not found.")
    is_org = str(event_row["created_by"]) == user_id
    if not is_org:
        member = await events_repo.get_active_member_by_user(conn, event_id, user_id)
        if member is None:
            raise NotFoundError("Event not found.")
    return event_row, is_org


async def _load_batch_event_data(
    conn: Any,
    event_ids: list[str],
) -> tuple[
    dict[str, list[dict[str, Any]]],
    dict[str, list[dict[str, Any]]],
    dict[str, list[dict[str, Any]]],
    dict[str, list[dict[str, Any]]],
    dict[str, list[dict[str, Any]]],
    dict[str, list[dict[str, Any]]],
]:
    members_rows = await events_repo.list_event_members_for_events(conn, event_ids)
    sessions_rows = await events_repo.list_sessions_for_events(conn, event_ids)
    settlements_rows = await events_repo.list_event_settlements_batch(conn, event_ids)
    session_ids = [str(s["id"]) for s in sessions_rows]
    parts_rows = await events_repo.list_session_participants_batch(conn, session_ids)
    ps_rows = await events_repo.list_participant_settlements_batch(conn, session_ids)
    payer_rows = await events_repo.list_session_payers_batch(conn, session_ids)

    members_by_ev: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for m in members_rows:
        members_by_ev[str(m["event_id"])].append(m)
    sessions_by_ev: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for s in sessions_rows:
        sessions_by_ev[str(s["event_id"])].append(s)
    es_by_ev: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for es in settlements_rows:
        es_by_ev[str(es["event_id"])].append(es)
    parts_by_sess: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for p in parts_rows:
        parts_by_sess[str(p["session_id"])].append(p)
    ps_by_sess: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for ps in ps_rows:
        ps_by_sess[str(ps["session_id"])].append(ps)
    payers_by_sess: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for pr in payer_rows:
        payers_by_sess[str(pr["session_id"])].append(pr)

    return (
        members_by_ev,
        sessions_by_ev,
        es_by_ev,
        parts_by_sess,
        ps_by_sess,
        payers_by_sess,
    )


async def get_events_hub(user_id: str) -> EventsHubResponse:
    """Return grouped open, settling, and settled events for the caller."""
    async with get_db_connection() as conn:
        events = await events_repo.list_events_for_user(conn, user_id)
        if not events:
            return EventsHubResponse()
        event_ids = [str(e["id"]) for e in events]
        (
            members_by_ev,
            sessions_by_ev,
            es_by_ev,
            parts_by_sess,
            ps_by_sess,
            payers_by_sess,
        ) = await _load_batch_event_data(conn, event_ids)

    open_list: list[EventSummaryResponse] = []
    settling_list: list[EventSummaryResponse] = []
    settled_list: list[EventSummaryResponse] = []

    for e in events:
        eid = str(e["id"])
        members = members_by_ev.get(eid, [])
        sessions = sessions_by_ev.get(eid, [])
        es_rows = es_by_ev.get(eid, [])
        _, _, net, _ = _compute_ledger(
            members=members,
            sessions=sessions,
            participants_by_session=parts_by_sess,
            settlements_by_session=ps_by_sess,
            payers_by_session=payers_by_sess,
        )
        my_member = next(
            (m for m in members if str(m.get("user_id") or "") == user_id),
            None,
        )
        my_net = net.get(str(my_member["id"]), 0) if my_member else 0
        total_spend = sum(
            int(s["total_paise"]) for s in sessions if s["status"] == "finalized"
        )
        unresolved = sum(1 for s in sessions if s["status"] != "finalized")
        pending_count = sum(
            1
            for es in es_rows
            if es["pay_status"] != "paid"
            and (
                str(e["created_by"]) == user_id
                or str(es.get("from_user_id") or "") == user_id
                or str(es.get("to_user_id") or "") == user_id
            )
        )
        summary = EventSummaryResponse(
            id=eid,
            title=str(e["title"]),
            icon_key=str(e["icon_key"]),  # type: ignore[arg-type]
            created_by=str(e["created_by"]),
            status=str(e["status"]),  # type: ignore[arg-type]
            simplify_debts=bool(e["simplify_debts"]),
            is_organizer=str(e["created_by"]) == user_id,
            member_count=len(members),
            session_count=len(sessions),
            unresolved_session_count=unresolved,
            total_spend_paise=total_spend,
            my_net_paise=my_net,
            pending_transfer_count=pending_count,
            settled_at=_iso(e.get("settled_at")),
            created_at=_iso(e.get("created_at")),
            updated_at=_iso(e.get("updated_at")),
        )
        if e["status"] == "open":
            open_list.append(summary)
        elif e["status"] == "settling":
            settling_list.append(summary)
        else:
            settled_list.append(summary)

    return EventsHubResponse(
        open_events=open_list,
        settling_events=settling_list,
        settled_events=settled_list,
    )


async def _add_members_by_contacts(
    conn: Any,
    event_id: str,
    member_inputs: list[Any],
) -> list[dict[str, Any]]:
    added: list[dict[str, Any]] = []
    existing = await events_repo.list_event_members(conn, event_id, active_only=True)
    active_count = len(existing)
    seen_users = {str(m["user_id"]) for m in existing if m.get("user_id") is not None}
    seen_phones = {
        str(m["phone_number_bidx"])
        for m in existing
        if m.get("phone_number_bidx") is not None
    }

    for entry in member_inputs:
        bidx = compute_blind_index(
            plaintext=entry.phone_number,
            key=settings.fle_blind_index_key,
        )
        if bidx in seen_phones:
            continue
        user_row = await users_repo.get_user_by_phone_bidx(conn, bidx)
        uid = str(user_row["id"]) if user_row else None
        if uid and uid in seen_users:
            continue
        if active_count >= _MAX_EVENT_MEMBERS:
            raise ConflictError("Event cannot exceed 30 members.")
        created = await events_repo.add_event_member(
            conn,
            event_id=event_id,
            user_id=uid,
            role="participant",
            display_name=entry.display_name,
            phone_number_bidx=bidx,
        )
        added.append(created)
        active_count += 1
        seen_phones.add(bidx)
        if uid:
            seen_users.add(uid)
    return added


async def create_event(
    user_id: str,
    data: CreateEventRequest,
    *,
    idempotency_key: str | None = None,
) -> EventDetailResponse:
    key = idempotency_repo.validate_idempotency_key(idempotency_key)
    endpoint = "POST:/v1/events"
    req_hash = idempotency_repo.compute_request_hash(data.model_dump(mode="json"))

    async with get_db_connection() as conn, conn.transaction():
        if key is not None:
            replay = await idempotency_repo.get_idempotency_record(
                conn,
                user_id,
                key,
                endpoint,
            )
            if replay is not None:
                idempotency_repo.ensure_idempotency_hash_match(replay, req_hash)
                return EventDetailResponse.model_validate(replay["response_body"])

        count = await events_repo.count_events_by_creator(conn, user_id)
        if count >= _MAX_EVENTS_PER_USER:
            raise ConflictError("Maximum number of active events reached.")

        event_row = await events_repo.create_event(
            conn,
            title=data.title,
            icon_key=data.icon_key,
            created_by=user_id,
            simplify_debts=data.simplify_debts,
        )
        eid = str(event_row["id"])
        await events_repo.add_event_member(
            conn,
            event_id=eid,
            user_id=user_id,
            role="host",
            display_name=data.host_display_name,
        )
        if data.members:
            await _add_members_by_contacts(conn, eid, data.members)

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_created",
            resource_type="event",
            resource_id=eid,
            after_state={
                "title": data.title,
                "icon_key": data.icon_key,
                "simplify_debts": data.simplify_debts,
                "initial_member_count": len(data.members) + 1,
            },
        )
        detail = await _build_event_detail(conn, event_row, user_id)
        if key is not None:
            await idempotency_repo.save_idempotency_record(
                conn,
                actor_id=user_id,
                idempotency_key=key,
                endpoint=endpoint,
                request_hash=req_hash,
                status_code=201,
                response_body=detail.model_dump(),
            )
        return detail


async def _build_event_detail(
    conn: Any,
    event_row: dict[str, Any],
    user_id: str,
) -> EventDetailResponse:
    eid = str(event_row["id"])
    is_org = str(event_row["created_by"]) == user_id
    (
        members_by_ev,
        sessions_by_ev,
        es_by_ev,
        parts_by_sess,
        ps_by_sess,
        payers_by_sess,
    ) = await _load_batch_event_data(conn, [eid])
    members = members_by_ev.get(eid, [])
    sessions = sessions_by_ev.get(eid, [])
    es_rows = es_by_ev.get(eid, [])
    member_by_id = {str(m["id"]): m for m in members}

    paid, consumed, net, session_nets = _compute_ledger(
        members=members,
        sessions=sessions,
        participants_by_session=parts_by_sess,
        settlements_by_session=ps_by_sess,
        payers_by_session=payers_by_sess,
    )

    net_balances = [
        EventNetBalanceResponse(
            member_id=str(m["id"]),
            user_id=str(m["user_id"]) if m.get("user_id") is not None else None,
            display_name=str(m["display_name"]),
            paid_paise=paid.get(str(m["id"]), 0),
            consumed_paise=consumed.get(str(m["id"]), 0),
            net_paise=net.get(str(m["id"]), 0),
        )
        for m in members
    ]

    preview_transfers: list[EventPreviewTransferResponse] = []
    if sum(net.values()) == 0 and any(v != 0 for v in net.values()):
        computed = (
            simplify_debts(net)
            if event_row["simplify_debts"]
            else compute_pairwise_transfers(session_nets)
        )
        preview_transfers = [
            EventPreviewTransferResponse(
                from_member_id=t.from_id,
                to_member_id=t.to_id,
                from_name=str(member_by_id[t.from_id]["display_name"]),
                to_name=str(member_by_id[t.to_id]["display_name"]),
                amount_paise=t.amount_paise,
            )
            for t in computed
            if t.from_id in member_by_id and t.to_id in member_by_id
        ]

    session_summaries: list[EventSessionSummaryResponse] = []
    for s in sessions:
        sid = str(s["id"])
        s_parts = parts_by_sess.get(sid, [])
        host_p = next((p for p in s_parts if p["role"] == "host"), None)
        session_summaries.append(
            EventSessionSummaryResponse(
                session_id=sid,
                title=str(s["title"]),
                category=str(s.get("category") or "food"),  # type: ignore[arg-type]
                status=str(s["status"]),
                host_id=str(s["host_id"]),
                host_display_name=(str(host_p["display_name"]) if host_p else "Host"),
                total_paise=int(s["total_paise"]),
                participant_count=len(s_parts),
                bill_metadata=_parse_bill_metadata(s.get("bill_metadata")),
                created_at=_iso(s.get("created_at")),
                updated_at=_iso(s.get("updated_at")),
            ),
        )

    visible_es = [
        _to_settlement_response(es)
        for es in es_rows
        if is_org
        or str(es.get("from_user_id") or "") == user_id
        or str(es.get("to_user_id") or "") == user_id
    ]
    total_spend = sum(
        int(s["total_paise"]) for s in sessions if s["status"] == "finalized"
    )
    unresolved = sum(1 for s in sessions if s["status"] != "finalized")
    finalized_count = sum(1 for s in sessions if s["status"] == "finalized")

    return EventDetailResponse(
        id=eid,
        title=str(event_row["title"]),
        icon_key=str(event_row["icon_key"]),  # type: ignore[arg-type]
        created_by=str(event_row["created_by"]),
        status=str(event_row["status"]),  # type: ignore[arg-type]
        simplify_debts=bool(event_row["simplify_debts"]),
        is_organizer=is_org,
        total_spend_paise=total_spend,
        unresolved_session_count=unresolved,
        finalized_session_count=finalized_count,
        total_settlement_count=len(es_rows),
        paid_settlement_count=sum(1 for es in es_rows if es["pay_status"] == "paid"),
        pending_settlement_count=sum(
            1 for es in es_rows if es["pay_status"] == "pending"
        ),
        members=[_to_member_response(m) for m in members],
        sessions=session_summaries,
        net_balances=net_balances,
        preview_transfers=preview_transfers,
        settlements=visible_es,
        settled_at=_iso(event_row.get("settled_at")),
        created_at=_iso(event_row.get("created_at")),
        updated_at=_iso(event_row.get("updated_at")),
    )


async def get_event_detail(user_id: str, event_id: str) -> EventDetailResponse:
    async with get_db_connection() as conn:
        event_row, _ = await _authorize_event_member(conn, event_id, user_id)
        return await _build_event_detail(conn, event_row, user_id)


async def update_event(
    user_id: str,
    event_id: str,
    data: UpdateEventRequest,
) -> EventDetailResponse:
    async with get_db_connection() as conn, conn.transaction():
        event_row = await events_repo.lock_event_for_update(conn, event_id)
        if not event_row or event_row["status"] == "cancelled":
            raise NotFoundError("Event not found.")
        if str(event_row["created_by"]) != user_id:
            raise ForbiddenError("Only the event organizer can update settings.")
        if event_row["status"] != "open":
            raise ConflictError("Event settings can only be changed while open.")
        updated = await events_repo.update_event_fields(
            conn,
            event_id,
            title=data.title,
            icon_key=data.icon_key,
            simplify_debts=data.simplify_debts,
        )
        if not updated:
            raise NotFoundError("Event not found.")
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_updated",
            resource_type="event",
            resource_id=event_id,
            after_state=data.model_dump(exclude_none=True),
        )
        return await _build_event_detail(conn, updated, user_id)


async def add_event_members(
    user_id: str,
    event_id: str,
    data: AddEventMembersRequest,
) -> EventDetailResponse:
    async with get_db_connection() as conn, conn.transaction():
        event_row = await events_repo.lock_event_for_update(conn, event_id)
        if not event_row or event_row["status"] == "cancelled":
            raise NotFoundError("Event not found.")
        if str(event_row["created_by"]) != user_id:
            raise ForbiddenError("Only the organizer can add members.")
        if event_row["status"] != "open":
            raise ConflictError("Cannot add members after settlement has started.")
        added = await _add_members_by_contacts(conn, event_id, data.members)
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_members_added",
            resource_type="event",
            resource_id=event_id,
            after_state={"added_count": len(added)},
        )
        return await _build_event_detail(conn, event_row, user_id)


async def remove_event_member(
    user_id: str,
    event_id: str,
    member_id: str,
) -> EventDetailResponse:
    async with get_db_connection() as conn, conn.transaction():
        event_row = await events_repo.lock_event_for_update(conn, event_id)
        if not event_row or event_row["status"] == "cancelled":
            raise NotFoundError("Event not found.")
        if str(event_row["created_by"]) != user_id:
            raise ForbiddenError("Only the organizer can remove members.")
        if event_row["status"] != "open":
            raise ConflictError("Cannot remove members after settlement has started.")

        members = await events_repo.list_event_members(conn, event_id, active_only=True)
        target = next((m for m in members if str(m["id"]) == member_id), None)
        if not target:
            raise NotFoundError("Member not found.")
        if target["role"] == "host":
            raise ConflictError("The event organizer cannot be removed.")

        sessions = await events_repo.list_sessions_for_events(conn, [event_id])
        session_ids = [str(s["id"]) for s in sessions]
        parts = await events_repo.list_session_participants_batch(conn, session_ids)
        target_uid = str(target["user_id"]) if target.get("user_id") else None
        target_bidx = (
            str(target["phone_number_bidx"])
            if target.get("phone_number_bidx")
            else None
        )
        target_name = str(target["display_name"]).strip().lower()
        referenced = any(
            (target_uid and str(p.get("user_id") or "") == target_uid)
            or (target_bidx and str(p.get("phone_number_bidx") or "") == target_bidx)
            or (
                target_uid is None
                and str(p.get("display_name") or "").strip().lower() == target_name
            )
            for p in parts
        )
        if referenced:
            raise ConflictError(
                "Cannot remove a member who is already part of an expense in this event.",
            )

        await events_repo.deactivate_event_member(conn, event_id, member_id)
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_member_removed",
            resource_type="event",
            resource_id=event_id,
            after_state={"member_id": member_id},
        )
        return await _build_event_detail(conn, event_row, user_id)


async def cancel_event(user_id: str, event_id: str) -> dict[str, str]:
    async with get_db_connection() as conn, conn.transaction():
        event_row = await events_repo.lock_event_for_update(conn, event_id)
        if not event_row:
            raise NotFoundError("Event not found.")
        if str(event_row["created_by"]) != user_id:
            raise ForbiddenError("Only the organizer can delete or cancel this event.")
        if event_row["status"] != "open":
            raise ConflictError("Only open events can be cancelled.")
        sessions = await events_repo.lock_event_sessions_for_update(conn, event_id)
        for s in sessions:
            await sessions_repo.set_session_event_id(conn, str(s["id"]), None)
        await events_repo.update_event_status(
            conn,
            event_id,
            expected_status="open",
            new_status="cancelled",
        )
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_cancelled",
            resource_type="event",
            resource_id=event_id,
        )
    return {"event_id": event_id, "status": "cancelled"}


async def create_event_invite(
    user_id: str,
    event_id: str,
) -> EventInviteResponse:
    async with get_db_connection() as conn, conn.transaction():
        event_row = await events_repo.lock_event_for_update(conn, event_id)
        if not event_row or event_row["status"] == "cancelled":
            raise NotFoundError("Event not found.")
        is_member = str(event_row["created_by"]) == user_id or (
            await events_repo.get_active_member_by_user(conn, event_id, user_id)
            is not None
        )
        if not is_member:
            raise NotFoundError("Event not found.")
        if event_row["status"] != "open":
            raise ConflictError("Invites are only available while the event is open.")
        raw_token = secrets.token_urlsafe(32)
        token_hash = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()
        expires_at = datetime.now(UTC) + timedelta(days=_INVITE_TTL_DAYS)
        await events_repo.create_event_invite(
            conn,
            event_id=event_id,
            created_by=user_id,
            token_hash=token_hash,
            expires_at=expires_at,
        )
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_invite_created",
            resource_type="event",
            resource_id=event_id,
        )
    return EventInviteResponse(
        event_id=event_id,
        token=raw_token,
        expires_at=expires_at.isoformat(),
    )


async def preview_event_invite(
    user_id: str,
    token: str,
) -> EventInvitePreviewResponse:
    token_hash = hashlib.sha256(token.strip().encode("utf-8")).hexdigest()
    async with get_db_connection() as conn:
        invite = await events_repo.get_event_invite_by_hash(conn, token_hash)
        if not invite or invite["revoked_at"] is not None:
            raise NotFoundError("Invalid or expired event invite.")
        expires_at = invite["expires_at"]
        if isinstance(expires_at, datetime) and expires_at < datetime.now(UTC):
            raise NotFoundError("This event invite has expired.")
        if invite["max_uses"] is not None and invite["use_count"] >= invite["max_uses"]:
            raise ConflictError("This event invite has reached its usage limit.")
        eid = str(invite["event_id"])
        event_row = await events_repo.get_event_by_id(conn, eid)
        if not event_row or event_row["status"] != "open":
            raise ConflictError("This event is no longer accepting new members.")
        members = await events_repo.list_event_members(conn, eid, active_only=True)
        org = next((m for m in members if m["role"] == "host"), None)
        already = str(event_row["created_by"]) == user_id or any(
            str(m.get("user_id") or "") == user_id for m in members
        )
    return EventInvitePreviewResponse(
        event_id=eid,
        title=str(event_row["title"]),
        icon_key=str(event_row["icon_key"]),  # type: ignore[arg-type]
        organizer_name=str(org["display_name"]) if org else "Organizer",
        member_count=len(members),
        status=str(event_row["status"]),  # type: ignore[arg-type]
        already_member=already,
    )


def _validate_invite_row(invite: dict[str, Any] | None) -> dict[str, Any]:
    if not invite or invite["revoked_at"] is not None:
        raise NotFoundError("Invalid or expired event invite.")
    expires_at = invite["expires_at"]
    if isinstance(expires_at, datetime) and expires_at < datetime.now(UTC):
        raise NotFoundError("This event invite has expired.")
    if invite["max_uses"] is not None and invite["use_count"] >= invite["max_uses"]:
        raise ConflictError("This event invite has reached its usage limit.")
    return invite


async def join_event_via_invite(
    user_id: str,
    data: JoinEventRequest,
) -> JoinEventResponse:
    token_hash = hashlib.sha256(data.token.encode("utf-8")).hexdigest()
    async with get_db_connection() as conn, conn.transaction():
        # Global lock order: events -> event_invites (STANDARDS.md §8.7).
        # Peek without locking first to learn event_id, then lock event BEFORE invite.
        invite_peek = _validate_invite_row(
            await events_repo.get_event_invite_by_hash(
                conn,
                token_hash,
                for_update=False,
            ),
        )
        eid = str(invite_peek["event_id"])
        event_row = await events_repo.lock_event_for_update(conn, eid)
        if not event_row or event_row["status"] != "open":
            raise ConflictError("This event is no longer open for joining.")

        invite = _validate_invite_row(
            await events_repo.get_event_invite_by_hash(
                conn,
                token_hash,
                for_update=True,
            ),
        )

        existing = await events_repo.get_active_member_by_user(conn, eid, user_id)
        if existing is not None:
            return JoinEventResponse(
                event_id=eid,
                member_id=str(existing["id"]),
                already_member=True,
            )

        linked_member = await _link_or_add_joined_member(conn, eid, user_id, data)
        await events_repo.increment_event_invite_use(conn, str(invite["id"]))
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_member_joined",
            resource_type="event",
            resource_id=eid,
            after_state={"member_id": str(linked_member["id"])},
        )
        return JoinEventResponse(
            event_id=eid,
            member_id=str(linked_member["id"]),
            already_member=False,
        )


async def _link_or_add_joined_member(
    conn: Any,
    eid: str,
    user_id: str,
    data: JoinEventRequest,
) -> dict[str, Any]:
    user_profile = await users_repo.get_user_profile(conn, user_id)
    profile_name = (
        str(user_profile["display_name"])
        if user_profile and user_profile.get("display_name")
        else None
    )
    resolved_name = data.display_name or profile_name or "Member"
    phone_bidx = (
        str(user_profile["phone_number_bidx"])
        if user_profile and user_profile.get("phone_number_bidx")
        else None
    )
    if phone_bidx:
        ph = await events_repo.get_active_member_by_phone_bidx(conn, eid, phone_bidx)
        if ph and ph.get("user_id") is None:
            linked = await events_repo.link_placeholder_event_member(
                conn,
                member_id=str(ph["id"]),
                user_id=user_id,
                display_name=resolved_name,
            )
            if linked is not None:
                await events_repo.link_placeholder_in_event_sessions(
                    conn,
                    event_id=eid,
                    phone_bidx=phone_bidx,
                    user_id=user_id,
                    display_name=resolved_name,
                )
                return linked
    members = await events_repo.list_event_members(conn, eid, active_only=True)
    if len(members) >= _MAX_EVENT_MEMBERS:
        raise ConflictError("This event has reached the maximum of 30 members.")
    return await events_repo.add_event_member(
        conn,
        event_id=eid,
        user_id=user_id,
        role="participant",
        display_name=resolved_name,
        phone_number_bidx=phone_bidx,
    )


async def _validate_session_attachable(
    conn: Any,
    *,
    user_id: str,
    event_id: str,
    session_id: str,
) -> dict[str, Any]:
    session_row = await sessions_repo.lock_session_for_update(conn, session_id)
    if not session_row:
        raise NotFoundError("Session not found.")
    if str(session_row["host_id"]) != user_id:
        raise ForbiddenError("Only the expense host can attach it to an event.")
    if str(session_row.get("category") or "food") == "subscription":
        raise SpliqoBaseError(
            code="invalid_category_operation",
            message="Subscriptions cannot be attached to an event.",
            status_code=422,
        )
    if (
        session_row.get("event_id") is not None
        and str(session_row["event_id"]) != event_id
    ):
        raise ConflictError("This expense is already linked to another event.")
    if session_row["status"] == "cancelled":
        raise ConflictError("Cancelled expenses cannot be attached to an event.")
    active_ps = await settlements_repo.count_non_host_active_settlements(
        conn,
        session_id,
    )
    active_st = await sessions_repo.count_non_unpaid_session_transfers(conn, session_id)
    if active_ps > 0 or active_st > 0:
        raise ConflictError("Cannot attach an expense after payments have started.")
    return session_row


async def attach_session_to_event(
    user_id: str,
    event_id: str,
    data: AttachSessionRequest,
) -> EventDetailResponse:
    session_id = str(data.session_id)
    async with get_db_connection() as conn, conn.transaction():
        # Global lock order: events -> sessions (STANDARDS.md §8.7)
        event_row = await events_repo.lock_event_for_update(conn, event_id)
        if not event_row or event_row["status"] == "cancelled":
            raise NotFoundError("Event not found.")
        is_member = str(event_row["created_by"]) == user_id or (
            await events_repo.get_active_member_by_user(conn, event_id, user_id)
            is not None
        )
        if not is_member:
            raise NotFoundError("Event not found.")
        if event_row["status"] != "open":
            raise ConflictError("Expenses can only be added while the event is open.")

        await _validate_session_attachable(
            conn,
            user_id=user_id,
            event_id=event_id,
            session_id=session_id,
        )
        existing = await events_repo.list_sessions_for_events(conn, [event_id])
        if len(existing) >= 50:
            raise ConflictError("This event has reached the maximum of 50 expenses.")

        await sessions_repo.delete_session_transfers(conn, session_id)
        await sessions_repo.set_session_event_id(conn, session_id, event_id)
        participants = await sessions_repo.list_participants(conn, session_id)
        await ensure_session_participants_in_event(conn, event_id, participants)

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_session_attached",
            resource_type="event",
            resource_id=event_id,
            after_state={"session_id": session_id},
        )
        return await _build_event_detail(conn, event_row, user_id)


async def detach_session_from_event(
    user_id: str,
    event_id: str,
    session_id: str,
) -> EventDetailResponse:
    async with get_db_connection() as conn, conn.transaction():
        event_row = await events_repo.lock_event_for_update(conn, event_id)
        if not event_row or event_row["status"] == "cancelled":
            raise NotFoundError("Event not found.")
        if event_row["status"] != "open":
            raise ConflictError("Expenses can only be removed while the event is open.")
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row or str(session_row.get("event_id") or "") != event_id:
            raise NotFoundError("Expense not found in this event.")
        if (
            str(event_row["created_by"]) != user_id
            and str(session_row["host_id"]) != user_id
        ):
            raise ForbiddenError(
                "Only the event organizer or expense host can remove it.",
            )
        await sessions_repo.set_session_event_id(conn, session_id, None)
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_session_detached",
            resource_type="event",
            resource_id=event_id,
            after_state={"session_id": session_id},
        )
        return await _build_event_detail(conn, event_row, user_id)


async def _compute_event_settlement_rows(
    conn: Any,
    event_row: dict[str, Any],
    sessions: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    event_id = str(event_row["id"])
    members = await events_repo.list_event_members(conn, event_id, active_only=True)
    if len(members) < 2:
        raise ConflictError("Add at least 2 members before settling this event.")
    member_by_id = {str(m["id"]): m for m in members}
    session_ids = [str(s["id"]) for s in sessions]
    parts_rows = await events_repo.list_session_participants_batch(conn, session_ids)
    ps_rows = await events_repo.list_participant_settlements_batch(conn, session_ids)
    payer_rows = await events_repo.list_session_payers_batch(conn, session_ids)

    parts_by_sess: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for p in parts_rows:
        parts_by_sess[str(p["session_id"])].append(p)
    ps_by_sess: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for ps in ps_rows:
        ps_by_sess[str(ps["session_id"])].append(ps)
    payers_by_sess: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for pr in payer_rows:
        payers_by_sess[str(pr["session_id"])].append(pr)

    _, _, net, session_nets = _compute_ledger(
        members=members,
        sessions=sessions,
        participants_by_session=parts_by_sess,
        settlements_by_session=ps_by_sess,
        payers_by_session=payers_by_sess,
    )
    if sum(net.values()) != 0:
        raise ConflictError("Event ledger is unbalanced and cannot be settled.")

    try:
        transfers = (
            simplify_debts(net)
            if event_row["simplify_debts"]
            else compute_pairwise_transfers(session_nets)
        )
    except RuntimeError as exc:
        capture_invariant_violation(
            "settle_event",
            session_id=str(event_row["id"]),
            details={
                "error": str(exc),
                "simplify_debts": bool(event_row["simplify_debts"]),
                "member_count": len(net),
                "session_count": len(sessions),
            },
        )
        raise SpliqoBaseError(
            message="Request could not be processed.",
            code="internal_error",
            status_code=500,
        ) from exc
    return [
        {
            "from_member_id": t.from_id,
            "to_member_id": t.to_id,
            "from_user_id": (
                str(member_by_id[t.from_id]["user_id"])
                if member_by_id[t.from_id].get("user_id") is not None
                else None
            ),
            "to_user_id": (
                str(member_by_id[t.to_id]["user_id"])
                if member_by_id[t.to_id].get("user_id") is not None
                else None
            ),
            "from_name": str(member_by_id[t.from_id]["display_name"]),
            "to_name": str(member_by_id[t.to_id]["display_name"]),
            "amount_paise": t.amount_paise,
        }
        for t in transfers
    ]


async def _execute_settle_event_tx(
    conn: Any,
    user_id: str,
    event_id: str,
) -> SettleEventResponse:
    event_row = await events_repo.lock_event_for_update(conn, event_id)
    if not event_row or event_row["status"] == "cancelled":
        raise NotFoundError("Event not found.")
    if str(event_row["created_by"]) != user_id:
        raise ForbiddenError("Only the event organizer can settle the event.")
    if event_row["status"] in ("settling", "settled"):
        existing_es = await events_repo.list_event_settlements(conn, event_id)
        return SettleEventResponse(
            event_id=event_id,
            status=str(event_row["status"]),  # type: ignore[arg-type]
            simplify_debts=bool(event_row["simplify_debts"]),
            transfer_count=len(existing_es),
            settlements=[_to_settlement_response(r) for r in existing_es],
        )

    sessions = await events_repo.lock_event_sessions_for_update(conn, event_id)
    if not sessions:
        raise ConflictError("Add at least one finalized expense before settling.")
    open_sessions = [s for s in sessions if s["status"] != "finalized"]
    if open_sessions:
        raise ConflictError(
            f"{len(open_sessions)} expense(s) are still open. Finalize or remove them first.",
            code="open_sessions_exist",
        )

    insert_rows = await _compute_event_settlement_rows(conn, event_row, sessions)
    saved = await events_repo.replace_event_settlements(conn, event_id, insert_rows)
    new_status = "settled" if not saved else "settling"
    await events_repo.update_event_status(
        conn,
        event_id,
        expected_status="open",
        new_status=new_status,
    )
    await audit_repo.record_audit_event(
        conn=conn,
        actor_id=user_id,
        action="event_settled_generated",
        resource_type="event",
        resource_id=event_id,
        after_state={
            "status": new_status,
            "simplify_debts": bool(event_row["simplify_debts"]),
            "transfer_count": len(saved),
            "session_count": len(sessions),
        },
    )
    return SettleEventResponse(
        event_id=event_id,
        status=new_status,  # type: ignore[arg-type]
        simplify_debts=bool(event_row["simplify_debts"]),
        transfer_count=len(saved),
        settlements=[_to_settlement_response(r) for r in saved],
    )


async def settle_event(
    user_id: str,
    event_id: str,
    *,
    idempotency_key: str | None = None,
) -> SettleEventResponse:
    """Lock event + all sessions, compute Net Balances, generate transfers, transition state."""
    key = idempotency_repo.validate_idempotency_key(idempotency_key)
    endpoint = f"POST:/v1/events/{event_id}/settle"
    req_hash = idempotency_repo.compute_request_hash({"event_id": event_id})

    async with get_db_connection() as conn, conn.transaction():
        if key is not None:
            replay = await idempotency_repo.get_idempotency_record(
                conn,
                user_id,
                key,
                endpoint,
            )
            if replay is not None:
                idempotency_repo.ensure_idempotency_hash_match(replay, req_hash)
                return SettleEventResponse.model_validate(replay["response_body"])

        response = await _execute_settle_event_tx(conn, user_id, event_id)
        if key is not None:
            await idempotency_repo.save_idempotency_record(
                conn,
                actor_id=user_id,
                idempotency_key=key,
                endpoint=endpoint,
                request_hash=req_hash,
                status_code=200,
                response_body=response.model_dump(),
            )
        return response


async def reopen_event(user_id: str, event_id: str) -> EventDetailResponse:
    async with get_db_connection() as conn, conn.transaction():
        event_row = await events_repo.lock_event_for_update(conn, event_id)
        if not event_row or event_row["status"] == "cancelled":
            raise NotFoundError("Event not found.")
        if str(event_row["created_by"]) != user_id:
            raise ForbiddenError("Only the organizer can reopen the event.")
        if event_row["status"] != "settling":
            raise ConflictError("Only settling events can be reopened.")
        non_unpaid = await events_repo.count_non_unpaid_event_settlements(
            conn,
            event_id,
        )
        if non_unpaid > 0:
            raise ConflictError(
                "Cannot reopen event once a transfer has been marked paid or confirmed.",
            )
        await events_repo.replace_event_settlements(conn, event_id, [])
        updated = await events_repo.update_event_status(
            conn,
            event_id,
            expected_status="settling",
            new_status="open",
        )
        if not updated:
            raise ConflictError("Event status changed concurrently.")
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_reopened",
            resource_type="event",
            resource_id=event_id,
        )
        return await _build_event_detail(conn, updated, user_id)


async def get_event_settlement_payment_intent(
    user_id: str,
    event_id: str,
    settlement_id: str,
) -> EventPaymentIntentResponse:
    """Decrypt payee UPI details strictly for the unpaid debtor of an event transfer."""
    encryptor = get_envelope_encryptor()
    async with get_db_connection() as conn:
        event_row = await events_repo.get_event_by_id(conn, event_id)
        if not event_row or event_row["status"] != "settling":
            raise ConflictError("Event is not currently accepting settlements.")
        es = await events_repo.get_event_settlement(conn, event_id, settlement_id)
        if not es:
            raise NotFoundError("Transfer not found.")
        if str(es.get("from_user_id") or "") != user_id:
            raise ForbiddenError("Only the payer can request payment details.")
        if es["pay_status"] != "unpaid":
            raise ConflictError("This transfer is no longer unpaid.")

        payee_uid = str(es["to_user_id"]) if es.get("to_user_id") is not None else None
        if payee_uid is None:
            raise ConflictError(
                "This member has not joined Spliqo yet. Pay them directly and ask the organizer to confirm.",
                code="payee_payout_not_configured",
            )

        upi_rows = await settlements_repo.list_active_payout_profiles(conn, payee_uid)
        aad = payee_uid.encode("utf-8")
        if upi_rows:
            value = await encryptor.decrypt(
                payload=bytes(upi_rows[0]["upi_id_encrypted"]),
                associated_data=aad,
            )
            method_type = "upi_id"
        else:
            user_row = await users_repo.get_user_profile(conn, payee_uid)
            if not user_row or not user_row.get("phone_number_encrypted"):
                raise ConflictError(
                    "Payee has not configured a payout UPI method yet.",
                    code="payee_payout_not_configured",
                )
            value = _format_indian_upi_phone(
                await encryptor.decrypt(
                    payload=bytes(user_row["phone_number_encrypted"]),
                    associated_data=aad,
                ),
            )
            method_type = "upi_phone"

    amount = int(es["amount_paise"])
    ref_hex = settlement_id.replace("-", "").upper()[:5]
    return EventPaymentIntentResponse(
        settlement_id=settlement_id,
        event_id=event_id,
        payee_name=str(es["to_name"]),
        payout_method_type=method_type,  # type: ignore[arg-type]
        payout_method_value=value,
        amount_paise=amount,
        formatted_amount=_format_amount_paise(amount),
        reference_code=f"SPL-E{ref_hex}",
    )


async def mark_event_settlement_paid(
    user_id: str,
    event_id: str,
    settlement_id: str,
) -> EventSettlementResponse:
    async with get_db_connection() as conn, conn.transaction():
        event_row = await events_repo.lock_event_for_update(conn, event_id)
        if not event_row or event_row["status"] != "settling":
            raise ConflictError("Event is not in settling status.")
        es = await events_repo.get_event_settlement(
            conn,
            event_id,
            settlement_id,
            for_update=True,
        )
        if not es:
            raise NotFoundError("Transfer not found.")
        if str(es.get("from_user_id") or "") != user_id:
            raise ForbiddenError("Only the payer can mark this transfer as paid.")
        if es["pay_status"] in ("pending", "paid"):
            return _to_settlement_response(es)
        updated = await events_repo.update_event_settlement_status(
            conn,
            settlement_id,
            expected_status="unpaid",
            new_status="pending",
        )
        if not updated:
            raise ConflictError("Transfer status changed concurrently.")
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_settlement_marked_pending",
            resource_type="event_settlement",
            resource_id=settlement_id,
            after_state={"event_id": event_id, "pay_status": "pending"},
        )
        return _to_settlement_response(updated)


def _resolve_transfer_confirm_target(
    *,
    event_row: dict[str, Any],
    es: dict[str, Any],
    user_id: str,
    action: str,
) -> tuple[str, str | None]:
    payee_uid = str(es["to_user_id"]) if es.get("to_user_id") is not None else None
    is_allowed = (
        payee_uid == user_id
        if payee_uid is not None
        else str(event_row["created_by"]) == user_id
    )
    if not is_allowed:
        raise ForbiddenError("Only the payee can confirm or reject this transfer.")
    current = str(es["pay_status"])
    if action == "confirm_paid":
        return (current, None) if current == "paid" else (current, "paid")
    if current != "pending":
        raise ConflictError("Only pending transfers can be rejected.")
    return current, "unpaid"


async def confirm_event_settlement(
    user_id: str,
    event_id: str,
    settlement_id: str,
    action: str,
) -> EventSettlementResponse:
    async with get_db_connection() as conn, conn.transaction():
        event_row = await events_repo.lock_event_for_update(conn, event_id)
        if not event_row or event_row["status"] not in ("settling", "settled"):
            raise ConflictError("Event is not currently settling.")
        es = await events_repo.get_event_settlement(
            conn,
            event_id,
            settlement_id,
            for_update=True,
        )
        if not es:
            raise NotFoundError("Transfer not found.")

        current, new_status = _resolve_transfer_confirm_target(
            event_row=event_row,
            es=es,
            user_id=user_id,
            action=action,
        )
        if new_status is None:
            return _to_settlement_response(es)

        updated = await events_repo.update_event_settlement_status(
            conn,
            settlement_id,
            expected_status=current,
            new_status=new_status,
        )
        if not updated:
            raise ConflictError("Transfer status changed concurrently.")

        if new_status == "paid":
            remaining = await events_repo.count_unpaid_or_pending_event_settlements(
                conn,
                event_id,
            )
            if remaining == 0 and event_row["status"] == "settling":
                await events_repo.update_event_status(
                    conn,
                    event_id,
                    expected_status="settling",
                    new_status="settled",
                )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action=f"event_settlement_{action}",
            resource_type="event_settlement",
            resource_id=settlement_id,
            after_state={"event_id": event_id, "pay_status": new_status},
        )
        return _to_settlement_response(updated)
