"""Service layer for Phase 3 Subscriptions (Fixed & Variable Recurring).

SECURITY & MONEY INVARIANTS:
- Integer paise and integer weights only; zero floats anywhere in money math.
- Host and member authorization verified strictly from DB + verified JWT `sub`.
- Template payout methods are FLE-encrypted (AAD `template:{id}:{host_id}`) and
  re-encrypted per spawned cycle (`{session_id}:{cycle_host_id}`).
- Phone numbers are HMAC blind-indexed immediately; never stored plaintext.
- Multi-session locks acquire in ascending session UUID order (§8.7).
- `recurring_members` are soft-deactivated (`is_active = false`) on churn.
- Every state change, spawn, override, and batch payment writes an audit row.
"""

import hashlib
import secrets
from datetime import UTC, date, datetime, timedelta, timezone
from typing import Any, Literal

from app.core.config import settings
from app.core.database import get_db_connection
from app.core.errors import (
    ConflictError,
    ForbiddenError,
    NotFoundError,
    SpliqoBaseError,
)
from app.core.infra.logging import capture_invariant_violation
from app.core.security.fle import compute_blind_index, get_envelope_encryptor
from app.domain.subscriptions import (
    calculate_subscription_split,
    compute_next_run_date,
    format_cycle_key,
)
from app.integrations.gemini import ReceiptUploadPart
from app.integrations.gemini_subscription import parse_utility_bill_documents
from app.repositories import (
    audit_repo,
    claims_repo,
    idempotency_repo,
    sessions_repo,
    settlements_repo,
    subscriptions_repo,
    users_repo,
)
from app.schemas.subscriptions import (
    CombinedConfirmPaymentRequest,
    CombinedMarkPendingRequest,
    CombinedPaymentActionResponse,
    CombinedPaymentIntentRequest,
    CombinedPaymentIntentResponse,
    CreateTemplateInviteRequest,
    CreateTemplateInviteResponse,
    CreateTemplateRequest,
    CronProcessSubscriptionsResponse,
    EndTemplateResponse,
    FinalizeVariableCycleRequest,
    HostPendingMemberBundleResponse,
    JoinTemplateRequest,
    JoinTemplateResponse,
    OverdueCycleItemResponse,
    OverdueHostBundleResponse,
    OverdueSummaryResponse,
    OverrideCyclePayerRequest,
    OverrideCyclePayerResponse,
    ParseUtilityBillResponse,
    PreviewTemplateInviteResponse,
    RecurringMemberInput,
    RecurringMemberResponse,
    RecurringTemplateResponse,
    RevokeTemplateInvitesResponse,
    SubscriptionCycleSummaryResponse,
    SubscriptionsHubResponse,
    TemplateDetailResponse,
    TemplatePayoutMethodInput,
    UpdateTemplateRequest,
)
from app.services.payments_service import (
    _determine_new_pay_status,
    _format_amount_paise,
    _format_indian_upi_phone,
    build_payment_reference,
    mask_upi_id,
)
from app.services.users_service import mask_phone_number

MAX_TEMPLATES_PER_HOST = 50


def _mask_payout(method_type: str, value: str) -> str:
    return mask_upi_id(value) if method_type == "upi_id" else mask_phone_number(value)


async def _check_idempotency(
    conn: Any,
    user_id: str,
    raw_key: str | None,
    endpoint: str,
    req_hash: str,
) -> dict[str, Any] | None:
    clean_key = idempotency_repo.validate_idempotency_key(raw_key)
    if not clean_key:
        return None
    existing = await idempotency_repo.get_idempotency_record(
        conn,
        user_id,
        clean_key,
        endpoint,
    )
    if existing is None:
        return None
    idempotency_repo.ensure_idempotency_hash_match(existing, req_hash)
    body: Any = existing.get("response_body")
    if not isinstance(body, dict):
        return None
    return {str(k): v for k, v in body.items()}  # pyright: ignore[reportUnknownVariableType,reportUnknownArgumentType]


async def _store_idempotency(
    conn: Any,
    user_id: str,
    raw_key: str | None,
    endpoint: str,
    req_hash: str,
    status_code: int,
    response_body: dict[str, Any],
) -> None:
    clean_key = idempotency_repo.validate_idempotency_key(raw_key)
    if not clean_key:
        return
    await idempotency_repo.save_idempotency_record(
        conn,
        actor_id=user_id,
        idempotency_key=clean_key,
        endpoint=endpoint,
        request_hash=req_hash,
        status_code=status_code,
        response_body=response_body,
    )


def _today_ist() -> date:
    """Return today's date in IST (UTC+05:30) matching the 09:00 IST cron cadence."""
    from datetime import timedelta

    ist = timezone(timedelta(hours=5, minutes=30))
    return datetime.now(ist).date()


def _initial_run_date(billing_day: int, first_run_date: date | None) -> date:
    if first_run_date is not None:
        return first_run_date
    today = _today_ist()
    import calendar

    last_day = calendar.monthrange(today.year, today.month)[1]
    candidate = date(today.year, today.month, min(billing_day, last_day))
    if candidate >= today:
        return candidate
    return compute_next_run_date(today, "monthly", billing_day)


def _build_template_response(
    row: dict[str, Any],
    viewer_id: str,
) -> RecurringTemplateResponse:
    host_id = str(row["host_id"])
    return RecurringTemplateResponse(
        id=str(row["id"]),
        host_id=host_id,
        title=str(row["title"]),
        icon_key=str(row["icon_key"]),
        mode=str(row["mode"]),
        split_rule=str(row["split_rule"]),
        default_amount_paise=row.get("default_amount_paise"),
        cadence=str(row["cadence"]),
        billing_day=int(row["billing_day"]),
        next_run_date=row["next_run_date"],
        is_active=bool(row["is_active"]),
        is_draft=bool(row.get("is_draft") or False),
        is_host=(host_id == viewer_id),
        ended_at=row.get("ended_at"),
        active_member_count=int(row.get("active_member_count") or 0),
        unpaid_cycles_count=int(row.get("unpaid_cycles_count") or 0),
        has_payout_method=bool(row.get("has_payout_method")),
        latest_cycle_key=row.get("latest_cycle_key"),
        latest_cycle_status=row.get("latest_cycle_status"),
        created_at=row.get("created_at"),
        updated_at=row.get("updated_at"),
    )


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


async def _prepare_member_rows(
    conn: Any,
    host_id: str,
    split_rule: str,
    inputs: list[RecurringMemberInput],
) -> list[dict[str, Any]]:
    """Resolve phone blind indexes to existing Spliqo users and enforce one host."""
    bidx_map: dict[int, str] = {}
    for idx, m in enumerate(inputs):
        if m.phone_number:
            bidx_map[idx] = compute_blind_index(
                plaintext=m.phone_number,
                key=settings.fle_blind_index_key,
            )

    matched_users = await subscriptions_repo.lookup_user_ids_by_phone_bidx(
        conn,
        list(bidx_map.values()),
    )

    prepared: list[dict[str, Any]] = []
    has_host = False
    for idx, m in enumerate(inputs):
        bidx = bidx_map.get(idx)
        resolved_user = (
            str(m.user_id) if m.user_id else (matched_users.get(bidx) if bidx else None)
        )
        is_host = bool(m.is_host or (resolved_user == host_id))
        if is_host:
            resolved_user = host_id
            has_host = True
        role = "host" if is_host else "participant"
        share_val = 1 if split_rule == "equal" else int(m.share_value)
        prepared.append(
            {
                "id": str(m.id) if m.id else None,
                "user_id": resolved_user,
                "role": role,
                "display_name": m.display_name,
                # SECURITY: Clear blind index once resolved to a Spliqo user.
                "phone_number_bidx": None if resolved_user else bidx,
                "rule": split_rule,
                "share_value": share_val,
            },
        )

    if not has_host:
        prepared.insert(
            0,
            {
                "id": None,
                "user_id": host_id,
                "role": "host",
                "display_name": "Host",
                "phone_number_bidx": None,
                "rule": split_rule,
                "share_value": 1,
            },
        )
    return prepared


async def _encrypt_and_store_template_payout(
    conn: Any,
    template_id: str,
    host_id: str,
    payout: TemplatePayoutMethodInput,
) -> str:
    encryptor = get_envelope_encryptor()
    aad = f"template:{template_id}:{host_id}".encode()
    encrypted = await encryptor.encrypt(
        plaintext=payout.value,
        associated_data=aad,
    )
    bidx = compute_blind_index(
        plaintext=payout.value,
        key=settings.fle_blind_index_key,
    )
    await subscriptions_repo.upsert_template_payout_method(
        conn,
        template_id,
        payout.method_type,
        encrypted,
        bidx,
    )
    return _mask_payout(payout.method_type, payout.value)


async def _copy_payout_to_session(
    conn: Any,
    *,
    session_id: str,
    cycle_host_id: str,
    template_id: str | None,
    template_host_id: str | None,
    override_payout: TemplatePayoutMethodInput | None = None,
) -> None:
    """Persist cycle payout method bound to `{session_id}:{cycle_host_id}` AAD."""
    encryptor = get_envelope_encryptor()
    session_aad = f"{session_id}:{cycle_host_id}".encode()

    if override_payout is not None:
        enc = await encryptor.encrypt(
            plaintext=override_payout.value,
            associated_data=session_aad,
        )
        bidx = compute_blind_index(
            plaintext=override_payout.value,
            key=settings.fle_blind_index_key,
        )
        await settlements_repo.upsert_session_payout_method(
            conn,
            session_id,
            override_payout.method_type,
            enc,
            bidx,
        )
        return

    if template_id and template_host_id and cycle_host_id == template_host_id:
        tpl_method = await subscriptions_repo.get_template_payout_method(
            conn,
            template_id,
        )
        if tpl_method and tpl_method.get("value_encrypted"):
            plain = await encryptor.decrypt(
                payload=bytes(tpl_method["value_encrypted"]),
                associated_data=f"template:{template_id}:{template_host_id}".encode(),
            )
            enc = await encryptor.encrypt(
                plaintext=plain,
                associated_data=session_aad,
            )
            await settlements_repo.upsert_session_payout_method(
                conn,
                session_id,
                str(tpl_method["method_type"]),
                enc,
                str(tpl_method["value_bidx"]),
            )
            return

    # Fallback: pick new payer's first active saved UPI ID or payout phone
    host_aad = cycle_host_id.encode("utf-8")
    upi_rows = await settlements_repo.list_active_payout_profiles(conn, cycle_host_id)
    if upi_rows:
        plain = await encryptor.decrypt(
            payload=bytes(upi_rows[0]["upi_id_encrypted"]),
            associated_data=host_aad,
        )
        enc = await encryptor.encrypt(plaintext=plain, associated_data=session_aad)
        await settlements_repo.upsert_session_payout_method(
            conn,
            session_id,
            "upi_id",
            enc,
            str(upi_rows[0]["upi_id_bidx"]),
        )
        return

    user_row = await users_repo.get_user_profile(conn, cycle_host_id)
    if user_row and user_row.get("phone_number_encrypted"):
        plain = await encryptor.decrypt(
            payload=bytes(user_row["phone_number_encrypted"]),
            associated_data=host_aad,
        )
        enc = await encryptor.encrypt(plaintext=plain, associated_data=session_aad)
        await settlements_repo.upsert_session_payout_method(
            conn,
            session_id,
            "upi_phone",
            enc,
            str(user_row["phone_number_bidx"]),
        )


def _ensure_template_spawnable(template_row: dict[str, Any]) -> None:
    if template_row.get("ended_at") is not None:
        raise ConflictError("This subscription has ended.")
    if bool(template_row.get("is_draft") or False):
        raise ConflictError("Publish this draft subscription before running a cycle.")


async def spawn_cycle_for_template(
    conn: Any,
    template_row: dict[str, Any],
    *,
    run_date: date,
    advance_schedule: bool = True,
) -> tuple[str, str | None]:
    """Spawn one idempotent cycle session for a recurring template.

    Returns `(outcome, session_id)` where outcome is one of:
    `'fixed'`, `'variable'`, `'duplicate'`.
    """
    template_id = str(template_row["id"])
    _ensure_template_spawnable(template_row)
    host_id = str(template_row["host_id"])
    mode = str(template_row["mode"])
    cadence = str(template_row["cadence"])
    billing_day = int(template_row["billing_day"])
    split_rule = str(template_row["split_rule"])
    cycle_key = format_cycle_key(run_date, cadence)
    title = f"{template_row['title']} ({cycle_key})"[:80]

    active_members = await subscriptions_repo.list_template_members(
        conn,
        template_id,
        active_only=True,
    )
    if not active_members or not any(
        str(m.get("role") or "participant") != "host" for m in active_members
    ):
        raise ConflictError(
            "Add at least one other member before running a cycle.",
        )

    target_status = "finalized" if mode == "fixed" else "draft"
    total_paise = int(template_row["default_amount_paise"]) if mode == "fixed" else 0
    session_row = await subscriptions_repo.create_spawned_subscription_session(
        conn,
        host_id=host_id,
        template_id=template_id,
        cycle_key=cycle_key,
        title=title,
        total_paise=total_paise,
        status=target_status,
        bill_metadata={
            "Cycle": cycle_key,
            "Mode": mode.title(),
            "icon_key": str(template_row.get("icon_key") or "subscription"),
        },
    )

    if session_row is None:
        if advance_schedule:
            next_date = compute_next_run_date(run_date, cadence, billing_day)
            await subscriptions_repo.advance_template_next_run_date(
                conn,
                template_id,
                next_date,
            )
        return "duplicate", None

    session_id = str(session_row["id"])
    participants = await subscriptions_repo.bulk_insert_subscription_participants(
        conn,
        session_id,
        active_members,
    )

    if mode == "fixed":
        bill_item = await subscriptions_repo.create_subscription_bill_item(
            conn,
            session_id,
            title,
            total_paise,
        )
        member_shares = [
            (str(p["id"]), str(m["rule"]), int(m["share_value"]))
            for p, m in zip(participants, active_members, strict=True)
        ]
        try:
            final_amounts = calculate_subscription_split(
                total_paise=total_paise,
                split_rule=split_rule,
                member_shares=member_shares,
            )
        except RuntimeError as exc:
            capture_invariant_violation(
                "spawn_subscription_cycle",
                session_id=session_id,
                details={
                    "error": str(exc),
                    "total_paise": total_paise,
                    "split_rule": split_rule,
                    "member_count": len(member_shares),
                },
            )
            raise SpliqoBaseError(
                message="Request could not be processed.",
                code="internal_error",
                status_code=500,
            ) from exc
        await claims_repo.bulk_insert_host_claims(
            conn,
            session_id,
            [(str(bill_item["id"]), str(p["id"])) for p in participants],
        )
        auto_paid = {
            str(p["id"])
            for p in participants
            if p["role"] == "host" or final_amounts.get(str(p["id"]), 0) == 0
        }
        await settlements_repo.bulk_create_settlements(
            conn,
            session_id,
            final_amounts,
            auto_paid_participant_ids=auto_paid,
        )
        await _copy_payout_to_session(
            conn,
            session_id=session_id,
            cycle_host_id=host_id,
            template_id=template_id,
            template_host_id=host_id,
        )
        nudge_rows = [
            (session_id, str(p["id"]), "cycle_created")
            for p in participants
            if p["role"] != "host" and final_amounts.get(str(p["id"]), 0) > 0
        ]
        await subscriptions_repo.insert_nudges_idempotent(conn, nudge_rows)
    else:
        host_p = next((p for p in participants if p["role"] == "host"), None)
        if host_p:
            await subscriptions_repo.insert_nudges_idempotent(
                conn,
                [(session_id, str(host_p["id"]), "variable_bill_due")],
            )

    if advance_schedule:
        next_date = compute_next_run_date(run_date, cadence, billing_day)
        await subscriptions_repo.advance_template_next_run_date(
            conn,
            template_id,
            next_date,
        )

    await audit_repo.record_audit_event(
        conn=conn,
        actor_id=host_id,
        action="subscription_cycle_spawned",
        resource_type="session",
        resource_id=session_id,
        after_state={
            "template_id": template_id,
            "cycle_key": cycle_key,
            "mode": mode,
            "status": target_status,
            "total_paise": total_paise,
            "participant_count": len(participants),
        },
    )
    return mode, session_id


async def create_template(
    user_id: str,
    data: CreateTemplateRequest,
    idempotency_key: str | None = None,
) -> TemplateDetailResponse:
    """Create a recurring subscription template and optionally spawn cycle #1."""
    endpoint = "POST /v1/subscriptions/templates"
    req_hash = idempotency_repo.compute_request_hash(data.model_dump(mode="json"))

    async with get_db_connection() as conn, conn.transaction():
        cached = await _check_idempotency(
            conn, user_id, idempotency_key, endpoint, req_hash,
        )
        if cached is not None:
            return TemplateDetailResponse.model_validate(cached)

        active_count = await subscriptions_repo.count_host_templates(conn, user_id)
        if active_count >= MAX_TEMPLATES_PER_HOST:
            raise ConflictError(
                f"Maximum of {MAX_TEMPLATES_PER_HOST} active subscriptions reached.",
            )

        if not data.is_draft and data.payout_method is None:
            raise SpliqoBaseError(
                code="validation_error",
                message="Select a default payout UPI method before creating this subscription.",
                status_code=422,
            )

        run_date = _initial_run_date(data.billing_day, data.first_run_date)
        template_row = await subscriptions_repo.create_template(
            conn,
            host_id=user_id,
            title=data.title,
            icon_key=data.icon_key,
            mode=data.mode,
            split_rule=data.split_rule,
            default_amount_paise=data.default_amount_paise,
            cadence=data.cadence,
            billing_day=data.billing_day,
            next_run_date=run_date,
            is_draft=data.is_draft,
        )
        template_id = str(template_row["id"])
        member_payloads = await _prepare_member_rows(
            conn,
            user_id,
            data.split_rule,
            data.members,
        )
        members = await subscriptions_repo.bulk_insert_template_members(
            conn,
            template_id,
            member_payloads,
        )

        masked_payout: str | None = None
        if data.payout_method is not None:
            masked_payout = await _encrypt_and_store_template_payout(
                conn,
                template_id,
                user_id,
                data.payout_method,
            )

        if data.spawn_first_cycle_now and not data.is_draft:
            await spawn_cycle_for_template(
                conn,
                template_row,
                run_date=run_date,
                advance_schedule=True,
            )
            template_row = (
                await subscriptions_repo.get_template_by_id(conn, template_id)
                or template_row
            )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_template_created",
            resource_type="recurring_template",
            resource_id=template_id,
            after_state={
                "mode": data.mode,
                "cadence": data.cadence,
                "billing_day": data.billing_day,
                "split_rule": data.split_rule,
                "default_amount_paise": data.default_amount_paise,
                "member_count": len(members),
                "has_payout_method": masked_payout is not None,
            },
        )

        cycles_rows = await subscriptions_repo.list_cycles_for_template(
            conn,
            template_id,
            user_id,
        )
        response = TemplateDetailResponse(
            template=_build_template_response(
                {
                    **template_row,
                    "active_member_count": sum(1 for m in members if m["is_active"]),
                    "has_payout_method": data.payout_method is not None,
                },
                user_id,
            ),
            members=[RecurringMemberResponse(**m) for m in members],
            cycles=[_build_cycle_summary(c) for c in cycles_rows],
        )

        await _store_idempotency(
            conn,
            user_id,
            idempotency_key,
            endpoint,
            req_hash,
            201,
            response.model_dump(mode="json"),
        )
        return response


async def list_subscriptions_hub(user_id: str) -> SubscriptionsHubResponse:
    """Return all templates, overdue bundles, host pending bundles, and variable drafts."""
    async with get_db_connection() as conn:
        tpl_rows = await subscriptions_repo.list_templates_for_user(conn, user_id)
        overdue_rows = await subscriptions_repo.list_unpaid_cycles_for_user(
            conn, user_id,
        )
        pending_rows = await subscriptions_repo.list_host_pending_subscription_cycles(
            conn,
            user_id,
        )
        draft_rows = await subscriptions_repo.list_pending_variable_drafts_for_host(
            conn,
            user_id,
        )

    return SubscriptionsHubResponse(
        templates=[_build_template_response(r, user_id) for r in tpl_rows],
        overdue_by_host=_group_overdue_by_host(overdue_rows),
        host_pending_by_member=_group_host_pending_by_member(pending_rows),
        pending_variable_drafts=[_build_cycle_summary(d) for d in draft_rows],
    )


async def get_template_detail(user_id: str, template_id: str) -> TemplateDetailResponse:
    """Fetch one recurring template, its members (incl. paused), and cycle ledger."""
    async with get_db_connection() as conn:
        tpl = await subscriptions_repo.get_template_by_id(conn, template_id)
        if not tpl:
            raise NotFoundError("Subscription not found.")
        members = await subscriptions_repo.list_template_members(conn, template_id)
        is_host = str(tpl["host_id"]) == user_id
        is_member = any(
            str(m["user_id"]) == user_id and m["is_active"]
            for m in members
            if m.get("user_id")
        )
        if not (is_host or is_member):
            raise NotFoundError("Subscription not found.")
        cycles = await subscriptions_repo.list_cycles_for_template(
            conn,
            template_id,
            user_id,
        )
        pm = await subscriptions_repo.get_template_payout_method(conn, template_id)

    return TemplateDetailResponse(
        template=_build_template_response(
            {
                **tpl,
                "active_member_count": sum(1 for m in members if m["is_active"]),
                "has_payout_method": pm is not None,
            },
            user_id,
        ),
        members=[RecurringMemberResponse(**m) for m in members],
        cycles=[_build_cycle_summary(c) for c in cycles],
    )


async def _resolve_template_update_state(
    conn: Any,
    template_id: str,
    tpl: dict[str, Any],
    data: UpdateTemplateRequest,
) -> tuple[str, int | None, bool, bool]:
    mode = str(tpl["mode"])
    new_rule = data.split_rule or str(tpl["split_rule"])
    new_amount = (
        data.default_amount_paise
        if data.default_amount_paise is not None
        else tpl["default_amount_paise"]
    )
    if mode == "variable":
        if new_rule == "fixed_paise":
            raise SpliqoBaseError(
                code="validation_error",
                message="Variable subscriptions cannot use fixed_paise split rule.",
                status_code=422,
            )
        new_amount = None

    new_is_draft = (
        data.is_draft
        if data.is_draft is not None
        else bool(tpl.get("is_draft") or False)
    )
    if not new_is_draft:
        if mode == "fixed" and (new_amount is None or new_amount < 1):
            raise SpliqoBaseError(
                code="validation_error",
                message="Enter a valid amount before activating this subscription.",
                status_code=422,
            )
        existing_pm = await subscriptions_repo.get_template_payout_method(
            conn,
            template_id,
        )
        if data.payout_method is None and existing_pm is None:
            raise SpliqoBaseError(
                code="validation_error",
                message="Select a default payout UPI method before activating this subscription.",
                status_code=422,
            )

    new_is_active = (
        False
        if new_is_draft
        else (
            data.is_active
            if data.is_active is not None
            else bool(tpl["is_active"])
        )
    )
    return new_rule, new_amount, new_is_draft, new_is_active


async def update_template(
    user_id: str,
    template_id: str,
    data: UpdateTemplateRequest,
) -> TemplateDetailResponse:
    """Host updates template settings or members (removed members are soft-deactivated)."""
    async with get_db_connection() as conn, conn.transaction():
        tpl = await subscriptions_repo.lock_template_for_update(conn, template_id)
        if not tpl:
            raise NotFoundError("Subscription not found.")
        if str(tpl["host_id"]) != user_id:
            raise ForbiddenError("Only the subscription host can edit it.")
        if tpl.get("ended_at") is not None:
            raise ConflictError("This subscription has ended.")

        was_draft = bool(tpl.get("is_draft") or False)
        new_rule, new_amount, new_is_draft, new_is_active = (
            await _resolve_template_update_state(conn, template_id, tpl, data)
        )

        updated = await subscriptions_repo.update_template_fields(
            conn,
            template_id,
            title=data.title or str(tpl["title"]),
            icon_key=data.icon_key or str(tpl["icon_key"]),
            split_rule=new_rule,
            default_amount_paise=new_amount,
            cadence=data.cadence or str(tpl["cadence"]),
            billing_day=data.billing_day or int(tpl["billing_day"]),
            is_active=new_is_active,
            is_draft=new_is_draft,
        )

        if data.members is not None:
            if (
                new_rule == "fixed_paise"
                and new_amount is not None
                and sum(m.share_value for m in data.members) != new_amount
            ):
                raise SpliqoBaseError(
                    code="validation_error",
                    message="Fixed member shares must sum exactly to default_amount_paise.",
                    status_code=422,
                )
            member_payloads = await _prepare_member_rows(
                conn,
                user_id,
                new_rule,
                data.members,
            )
            removed_ids = (
                {str(mid) for mid in data.removed_member_ids}
                if data.removed_member_ids is not None
                else None
            )
            members = await subscriptions_repo.soft_replace_template_members(
                conn,
                template_id,
                member_payloads,
                removed_member_ids=removed_ids,
            )
        else:
            members = await subscriptions_repo.list_template_members(conn, template_id)

        if data.payout_method is not None:
            await _encrypt_and_store_template_payout(
                conn,
                template_id,
                user_id,
                data.payout_method,
            )

        # Spawn first cycle when publishing an auto-saved draft with
        # `spawn_first_cycle_now=True`.
        if was_draft and not new_is_draft and data.spawn_first_cycle_now:
            await spawn_cycle_for_template(
                conn,
                updated,
                run_date=updated["next_run_date"],
                advance_schedule=True,
            )
            updated = (
                await subscriptions_repo.get_template_by_id(conn, template_id)
                or updated
            )

        pm = await subscriptions_repo.get_template_payout_method(conn, template_id)
        cycles = await subscriptions_repo.list_cycles_for_template(
            conn,
            template_id,
            user_id,
        )
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_template_updated",
            resource_type="recurring_template",
            resource_id=template_id,
            after_state={
                "is_active": updated["is_active"],
                "split_rule": new_rule,
                "default_amount_paise": new_amount,
            },
        )

    return TemplateDetailResponse(
        template=_build_template_response(
            {
                **updated,
                "active_member_count": sum(1 for m in members if m["is_active"]),
                "has_payout_method": pm is not None,
            },
            user_id,
        ),
        members=[RecurringMemberResponse(**m) for m in members],
        cycles=[_build_cycle_summary(c) for c in cycles],
    )


async def run_cycle_now(
    user_id: str,
    template_id: str,
    idempotency_key: str | None = None,
) -> dict[str, Any]:
    """Host manually triggers the next cycle for a template (idempotent)."""
    endpoint = f"POST /v1/subscriptions/templates/{template_id}/run-now"
    req_hash = idempotency_repo.compute_request_hash({"template_id": template_id})

    async with get_db_connection() as conn, conn.transaction():
        cached = await _check_idempotency(
            conn, user_id, idempotency_key, endpoint, req_hash,
        )
        if cached is not None:
            return dict(cached)

        tpl = await subscriptions_repo.lock_template_for_update(conn, template_id)
        if not tpl:
            raise NotFoundError("Subscription not found.")
        if str(tpl["host_id"]) != user_id:
            raise ForbiddenError("Only the subscription host can run a cycle.")

        outcome, session_id = await spawn_cycle_for_template(
            conn,
            tpl,
            run_date=tpl["next_run_date"],
            advance_schedule=True,
        )
        payload: dict[str, Any] = {
            "outcome": outcome,
            "session_id": session_id,
            "template_id": template_id,
        }
        await _store_idempotency(
            conn,
            user_id,
            idempotency_key,
            endpoint,
            req_hash,
            200,
            payload,
        )
        return payload


async def parse_utility_bill_for_cycle(
    user_id: str,
    session_id: str,
    documents: list[ReceiptUploadPart],
) -> ParseUtilityBillResponse:
    """Host scans/imports a utility bill for a variable subscription draft cycle."""
    async with get_db_connection() as conn:
        session_row = await sessions_repo.get_session_by_id(conn, session_id)
        if not session_row:
            raise NotFoundError("Cycle session not found.")
        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the cycle host can scan the bill.")
        if (
            str(session_row.get("category")) != "subscription"
            or session_row["status"] != "draft"
        ):
            raise ConflictError(
                "Bill scanning is only available on draft subscription cycles.",
            )

    result = await parse_utility_bill_documents(documents)

    # SECURITY: Audit counts/flags only; never log bill text or images.
    async with get_db_connection() as conn:
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_utility_bill_parsed",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "model_id": result.model_id,
                "prompt_version": result.prompt_version,
                "file_count": len(documents),
                "total_paise": result.parsed.total_paise,
            },
        )

    return ParseUtilityBillResponse(
        provider_name=result.parsed.provider_name,
        total_paise=result.parsed.total_paise,
        billing_period=result.parsed.billing_period,
        due_date=result.parsed.due_date,
        bill_metadata=result.bill_metadata,
        flags=result.flags,
        needs_review=True,
        model_id=result.model_id,
    )


async def _resolve_variable_cycle_shares(
    conn: Any,
    participants: list[dict[str, Any]],
    tpl: dict[str, Any] | None,
    override_map: dict[str, int],
) -> tuple[str, list[tuple[str, str, int]]]:
    if override_map:
        return "weight", [
            (str(p["id"]), "weight", override_map.get(str(p["id"]), 1))
            for p in participants
        ]
    if tpl and str(tpl["split_rule"]) == "weight":
        tpl_members = await subscriptions_repo.list_template_members(
            conn,
            str(tpl["id"]),
            active_only=True,
        )
        by_user = {
            str(m["user_id"]): int(m["share_value"])
            for m in tpl_members
            if m.get("user_id")
        }
        by_name = {str(m["display_name"]): int(m["share_value"]) for m in tpl_members}
        return "weight", [
            (
                str(p["id"]),
                "weight",
                by_user.get(str(p["user_id"]), by_name.get(str(p["display_name"]), 1))
                if p.get("user_id")
                else by_name.get(str(p["display_name"]), 1),
            )
            for p in participants
        ]
    return "equal", [(str(p["id"]), "equal", 1) for p in participants]


async def finalize_variable_cycle(
    user_id: str,
    session_id: str,
    data: FinalizeVariableCycleRequest,
    idempotency_key: str | None = None,
) -> dict[str, Any]:
    """Host enters bill total + optional weight overrides and flips draft -> finalized."""
    endpoint = f"POST /v1/subscriptions/cycles/{session_id}/finalize-variable"
    req_hash = idempotency_repo.compute_request_hash(data.model_dump(mode="json"))

    async with get_db_connection() as conn, conn.transaction():
        cached = await _check_idempotency(
            conn, user_id, idempotency_key, endpoint, req_hash,
        )
        if cached is not None:
            return dict(cached)

        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Cycle session not found.")
        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the cycle host can finalize this bill.")
        if str(session_row.get("category")) != "subscription":
            raise ConflictError("Endpoint applies only to subscription cycles.")
        if session_row["status"] != "draft":
            raise ConflictError("This cycle has already been finalized.")

        participants = await sessions_repo.list_participants(conn, session_id)
        if not any(
            str(p.get("role") or "participant") != "host" for p in participants
        ):
            raise ConflictError(
                "Add at least one other member before finalising this bill.",
            )
        tpl = (
            await subscriptions_repo.get_template_by_id(
                conn,
                str(session_row["template_id"]),
            )
            if session_row.get("template_id")
            else None
        )
        override_map = {
            str(o.participant_id): int(o.weight) for o in data.weight_overrides
        }
        effective_rule, member_shares = await _resolve_variable_cycle_shares(
            conn,
            participants,
            tpl,
            override_map,
        )
        try:
            final_amounts = calculate_subscription_split(
                total_paise=data.total_paise,
                split_rule=effective_rule,
                member_shares=member_shares,
            )
        except RuntimeError as exc:
            capture_invariant_violation(
                "finalize_variable_cycle",
                session_id=session_id,
                details={
                    "error": str(exc),
                    "total_paise": data.total_paise,
                    "split_rule": effective_rule,
                    "member_count": len(member_shares),
                },
            )
            raise SpliqoBaseError(
                message="Request could not be processed.",
                code="internal_error",
                status_code=500,
            ) from exc

        # Update session totals & status draft -> finalized
        import json

        await conn.execute(
            """
            UPDATE public.sessions
            SET subtotal_paise = $2,
                total_paise = $2,
                bill_metadata = bill_metadata || $3::jsonb,
                status = 'finalized',
                finalized_at = now(),
                revision = revision + 1,
                updated_at = now()
            WHERE id = $1;
            """,
            session_id,
            data.total_paise,
            json.dumps(data.bill_metadata),
        )
        bill_item = await subscriptions_repo.create_subscription_bill_item(
            conn,
            session_id,
            str(session_row["title"]),
            data.total_paise,
        )
        await claims_repo.bulk_insert_host_claims(
            conn,
            session_id,
            [(str(bill_item["id"]), str(p["id"])) for p in participants],
        )
        auto_paid = {
            str(p["id"])
            for p in participants
            if p["role"] == "host" or final_amounts.get(str(p["id"]), 0) == 0
        }
        await settlements_repo.bulk_create_settlements(
            conn,
            session_id,
            final_amounts,
            auto_paid_participant_ids=auto_paid,
        )
        await _copy_payout_to_session(
            conn,
            session_id=session_id,
            cycle_host_id=user_id,
            template_id=str(tpl["id"]) if tpl else None,
            template_host_id=str(tpl["host_id"]) if tpl else None,
            override_payout=data.payout_method,
        )
        nudge_rows = [
            (session_id, str(p["id"]), "cycle_created")
            for p in participants
            if p["role"] != "host" and final_amounts.get(str(p["id"]), 0) > 0
        ]
        await subscriptions_repo.insert_nudges_idempotent(conn, nudge_rows)

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_variable_finalized",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "total_paise": data.total_paise,
                "split_rule": effective_rule,
                "participant_count": len(participants),
                "has_weight_overrides": bool(override_map),
            },
        )

        payload: dict[str, Any] = {
            "session_id": session_id,
            "status": "finalized",
            "total_paise": data.total_paise,
            "final_amounts": final_amounts,
        }
        await _store_idempotency(
            conn,
            user_id,
            idempotency_key,
            endpoint,
            req_hash,
            200,
            payload,
        )
        return payload


async def _validate_cycle_override_eligibility(
    conn: Any,
    session_row: dict[str, Any],
    session_id: str,
    user_id: str,
) -> tuple[dict[str, Any] | None, str]:
    if str(session_row.get("category")) != "subscription":
        raise ConflictError("Payer override is only supported on subscription cycles.")
    tpl = (
        await subscriptions_repo.get_template_by_id(
            conn,
            str(session_row["template_id"]),
        )
        if session_row.get("template_id")
        else None
    )
    old_host_id = str(session_row["host_id"])
    template_host_id = str(tpl["host_id"]) if tpl else old_host_id
    if user_id not in (old_host_id, template_host_id):
        raise ForbiddenError(
            "Only the cycle host or subscription host can override the payer.",
        )
    if session_row["status"] not in ("draft", "finalized"):
        raise ConflictError("Payer cannot be changed in this session status.")
    if session_row["status"] == "finalized":
        active_count = await settlements_repo.count_non_host_active_settlements(
            conn,
            session_id,
        )
        if active_count > 0:
            raise ConflictError(
                "Cannot override payer after a member has already started payment.",
            )
    return tpl, template_host_id


async def override_cycle_payer(
    user_id: str,
    session_id: str,
    data: OverrideCyclePayerRequest,
) -> OverrideCyclePayerResponse:
    """Change payer/host for ONE cycle without touching recurring_templates.host_id."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Cycle session not found.")
        old_host_id = str(session_row["host_id"])
        tpl, template_host_id = await _validate_cycle_override_eligibility(
            conn,
            session_row,
            session_id,
            user_id,
        )

        participants = await sessions_repo.list_participants(conn, session_id)
        target = next(
            (
                p
                for p in participants
                if str(p["id"]) == str(data.new_payer_participant_id)
            ),
            None,
        )
        if not target or target.get("user_id") is None:
            raise NotFoundError("Selected payer must be a Spliqo member in this cycle.")

        new_host_id = str(target["user_id"])
        await conn.execute(
            """
            UPDATE public.session_participants
            SET role = 'participant'
            WHERE session_id = $1 AND role = 'host';
            """,
            session_id,
        )
        await conn.execute(
            """
            UPDATE public.session_participants
            SET role = 'host', accepted_at = COALESCE(accepted_at, now())
            WHERE session_id = $1 AND id = $2;
            """,
            session_id,
            str(target["id"]),
        )
        await conn.execute(
            """
            UPDATE public.sessions
            SET host_id = $2, revision = revision + 1, updated_at = now()
            WHERE id = $1;
            """,
            session_id,
            new_host_id,
        )

        if session_row["status"] == "finalized":
            await conn.execute(
                """
                UPDATE public.participant_settlements
                SET pay_status = CASE
                    WHEN participant_id = $2 THEN 'paid'::public.pay_status
                    WHEN COALESCE(final_amount_paise, 0) = 0 THEN 'paid'::public.pay_status
                    ELSE 'unpaid'::public.pay_status
                  END,
                  pay_preference = 'undecided',
                  updated_at = now()
                WHERE session_id = $1;
                """,
                session_id,
                str(target["id"]),
            )
            await _copy_payout_to_session(
                conn,
                session_id=session_id,
                cycle_host_id=new_host_id,
                template_id=str(tpl["id"]) if tpl else None,
                template_host_id=template_host_id,
                override_payout=data.payout_method,
            )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_cycle_payer_overridden",
            resource_type="session",
            resource_id=session_id,
            before_state={"host_id": old_host_id},
            after_state={"host_id": new_host_id},
        )

    return OverrideCyclePayerResponse(
        session_id=session_id,
        new_host_id=new_host_id,
        new_host_display_name=str(target["display_name"]),
        template_host_id=template_host_id,
        is_payer_overridden=(new_host_id != template_host_id),
    )


async def get_overdue_summary(user_id: str) -> OverdueSummaryResponse:
    """Return grouped overdue cycles the caller owes and pending cycles to confirm."""
    async with get_db_connection() as conn:
        overdue_rows = await subscriptions_repo.list_unpaid_cycles_for_user(
            conn, user_id,
        )
        pending_rows = await subscriptions_repo.list_host_pending_subscription_cycles(
            conn,
            user_id,
        )
    return OverdueSummaryResponse(
        overdue_by_host=_group_overdue_by_host(overdue_rows),
        host_pending_by_member=_group_host_pending_by_member(pending_rows),
    )


async def _load_unpaid_member_settlement(
    conn: Any,
    session_row: dict[str, Any],
    user_id: str,
    *,
    for_update: bool = False,
) -> tuple[str, dict[str, Any], int]:
    sid = str(session_row["id"])
    if (
        str(session_row.get("category")) != "subscription"
        or session_row["status"] != "finalized"
    ):
        raise ConflictError("Only finalized subscription cycles can be bundled.")
    participant = await sessions_repo.get_participant(conn, sid, user_id)
    if not participant or participant["role"] == "host":
        raise NotFoundError("One or more cycles were not found.")
    pid = str(participant["id"])
    settlement = (
        await settlements_repo.get_settlement_for_update(conn, pid)
        if for_update
        else await settlements_repo.get_settlement(conn, pid)
    )
    if not settlement or settlement["pay_status"] != "unpaid":
        raise ConflictError("One or more selected cycles are no longer unpaid.")
    amt = int(settlement["final_amount_paise"] or 0)
    if amt <= 0:
        raise ConflictError("Selected cycle has no balance due.")
    return pid, settlement, amt


async def _decrypt_latest_host_payout(
    conn: Any,
    sessions: list[dict[str, Any]],
    host_id: str,
) -> tuple[Literal["upi_id", "upi_phone"] | None, str | None]:
    encryptor = get_envelope_encryptor()
    for s in reversed(sessions):
        sid = str(s["id"])
        sm = await settlements_repo.get_session_payout_method(conn, sid)
        if sm and sm.get("value_encrypted"):
            decrypted = await encryptor.decrypt(
                payload=bytes(sm["value_encrypted"]),
                associated_data=f"{sid}:{host_id}".encode(),
            )
            if str(sm["method_type"]) == "upi_phone":
                return "upi_phone", _format_indian_upi_phone(decrypted)
            return "upi_id", decrypted
    return None, None


async def get_combined_payment_intent(
    user_id: str,
    data: CombinedPaymentIntentRequest,
) -> CombinedPaymentIntentResponse:
    """Build one combined UPI hand-off intent for multiple overdue cycles owed to one host."""
    session_ids = sorted({str(sid) for sid in data.session_ids})
    async with get_db_connection() as conn:
        sessions = await subscriptions_repo.lock_sessions_ordered(conn, session_ids)
        if len(sessions) != len(session_ids):
            raise NotFoundError("One or more cycles were not found.")
        host_ids = {str(s["host_id"]) for s in sessions}
        if len(host_ids) != 1:
            raise ConflictError(
                "Combined payment must target cycles owed to the same host.",
            )
        host_id = next(iter(host_ids))

        total_paise = 0
        cycle_labels: list[str] = []
        for s in sessions:
            _pid, _st, amt = await _load_unpaid_member_settlement(conn, s, user_id)
            total_paise += amt
            cycle_labels.append(str(s.get("cycle_key") or s["title"]))

        payout_method_type, payout_method_value = await _decrypt_latest_host_payout(
            conn,
            sessions,
            host_id,
        )
        host_participants = await sessions_repo.list_participants(
            conn, str(sessions[0]["id"]),
        )
        host_p = next((p for p in host_participants if p["role"] == "host"), None)
        host_name = str(host_p["display_name"]) if host_p else "Host"

    return CombinedPaymentIntentResponse(
        host_id=host_id,
        payee_name=host_name,
        payout_method_type=payout_method_type,
        payout_method_value=payout_method_value,
        total_amount_paise=total_paise,
        formatted_amount=_format_amount_paise(total_paise),
        reference_code=build_payment_reference(session_ids[0]),
        session_ids=session_ids,
        cycle_labels=cycle_labels,
    )


async def mark_combined_payments_pending(
    user_id: str,
    data: CombinedMarkPendingRequest,
    idempotency_key: str | None = None,
) -> CombinedPaymentActionResponse:
    """Participant marks multiple overdue cycles as 'pending' in one transaction."""
    endpoint = "POST /v1/subscriptions/overdue/mark-pending"
    req_hash = idempotency_repo.compute_request_hash(data.model_dump(mode="json"))
    session_ids = sorted({str(sid) for sid in data.session_ids})

    async with get_db_connection() as conn, conn.transaction():
        cached = await _check_idempotency(
            conn, user_id, idempotency_key, endpoint, req_hash,
        )
        if cached is not None:
            return CombinedPaymentActionResponse.model_validate(cached)

        sessions = await subscriptions_repo.lock_sessions_ordered(conn, session_ids)
        if len(sessions) != len(session_ids):
            raise NotFoundError("One or more cycles were not found.")
        if len({str(s["host_id"]) for s in sessions}) != 1:
            raise ConflictError(
                "Combined payment must target cycles owed to the same host.",
            )

        updated_ids: list[str] = []
        for s in sessions:
            pid, _st, _amt = await _load_unpaid_member_settlement(
                conn,
                s,
                user_id,
                for_update=True,
            )
            await settlements_repo.update_pay_preference(conn, pid, "pay_to_host")
            await settlements_repo.update_pay_status(conn, pid, "pending")
            updated_ids.append(str(s["id"]))

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_combined_payment_pending",
            resource_type="session",
            resource_id=updated_ids[0],
            after_state={"session_ids": updated_ids, "count": len(updated_ids)},
        )
        response = CombinedPaymentActionResponse(
            updated_count=len(updated_ids),
            pay_status="pending",
            session_ids=updated_ids,
        )
        await _store_idempotency(
            conn,
            user_id,
            idempotency_key,
            endpoint,
            req_hash,
            200,
            response.model_dump(mode="json"),
        )
        return response


def _assert_host_confirmable_sessions(
    sessions: list[dict[str, Any]],
    expected_count: int,
    user_id: str,
) -> None:
    if len(sessions) != expected_count:
        raise NotFoundError("One or more cycles were not found.")
    for s in sessions:
        if str(s["host_id"]) != user_id:
            raise ForbiddenError("Only the host can confirm payments for these cycles.")
        if str(s.get("category")) != "subscription" or s["status"] != "finalized":
            raise ConflictError("Only finalized subscription cycles can be confirmed.")


async def confirm_combined_payments(
    user_id: str,
    data: CombinedConfirmPaymentRequest,
    idempotency_key: str | None = None,
) -> CombinedPaymentActionResponse:
    """Host confirms or rejects multiple pending subscription payments atomically."""
    endpoint = "POST /v1/subscriptions/overdue/confirm"
    req_hash = idempotency_repo.compute_request_hash(data.model_dump(mode="json"))
    session_ids = sorted({str(item.session_id) for item in data.items})

    async with get_db_connection() as conn, conn.transaction():
        cached = await _check_idempotency(
            conn, user_id, idempotency_key, endpoint, req_hash,
        )
        if cached is not None:
            return CombinedPaymentActionResponse.model_validate(cached)

        sessions = await subscriptions_repo.lock_sessions_ordered(conn, session_ids)
        _assert_host_confirmable_sessions(sessions, len(session_ids), user_id)

        target_status = "paid" if data.action == "confirm_paid" else "unpaid"
        updated_ids: list[str] = []
        for item in data.items:
            settlement = await settlements_repo.get_settlement_for_update(
                conn,
                str(item.participant_id),
            )
            if not settlement or str(settlement["session_id"]) != str(item.session_id):
                raise NotFoundError("Settlement record not found.")
            new_status = _determine_new_pay_status(
                data.action, str(settlement["pay_status"]),
            )
            await settlements_repo.update_pay_status(
                conn,
                str(item.participant_id),
                new_status,
            )
            updated_ids.append(str(item.session_id))

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action=f"subscription_combined_payment_{data.action}",
            resource_type="session",
            resource_id=session_ids[0],
            after_state={"session_ids": updated_ids, "count": len(updated_ids)},
        )
        response = CombinedPaymentActionResponse(
            updated_count=len(updated_ids),
            pay_status=target_status,
            session_ids=updated_ids,
        )
        await _store_idempotency(
            conn,
            user_id,
            idempotency_key,
            endpoint,
            req_hash,
            200,
            response.model_dump(mode="json"),
        )
        return response


async def process_subscriptions_cron(
    as_of_date: date | None = None,
) -> CronProcessSubscriptionsResponse:
    """Daily scheduler job: spawn due cycles & emit idempotent Day +3/+7 nudges."""
    effective_date = as_of_date or _today_ist()
    processed = 0
    spawned_fixed = 0
    spawned_variable = 0
    skipped = 0
    errors = 0

    async with get_db_connection() as conn:
        async with conn.transaction():
            due_templates = await subscriptions_repo.list_due_templates_for_cron(
                conn,
                effective_date,
            )
            for tpl in due_templates:
                processed += 1
                try:
                    async with conn.transaction():
                        outcome, _sid = await spawn_cycle_for_template(
                            conn,
                            tpl,
                            run_date=tpl["next_run_date"],
                            advance_schedule=True,
                        )
                    if outcome == "fixed":
                        spawned_fixed += 1
                    elif outcome == "variable":
                        spawned_variable += 1
                    else:
                        skipped += 1
                except Exception:  # noqa: BLE001
                    errors += 1

        # Auto-nudge unpaid cycles at Day +3 and Day +7 (idempotent)
        day3_targets = await subscriptions_repo.list_overdue_unpaid_for_nudge(
            conn,
            min_days_elapsed=3,
            nudge_kind="day_3",
        )
        nudges_day_3 = await subscriptions_repo.insert_nudges_idempotent(
            conn,
            [(sid, pid, "day_3") for sid, pid in day3_targets],
        )
        day7_targets = await subscriptions_repo.list_overdue_unpaid_for_nudge(
            conn,
            min_days_elapsed=7,
            nudge_kind="day_7",
        )
        nudges_day_7 = await subscriptions_repo.insert_nudges_idempotent(
            conn,
            [(sid, pid, "day_7") for sid, pid in day7_targets],
        )

    return CronProcessSubscriptionsResponse(
        as_of_date=effective_date,
        processed_templates=processed,
        spawned_fixed=spawned_fixed,
        spawned_variable=spawned_variable,
        skipped_duplicates=skipped,
        nudges_day_3=nudges_day_3,
        nudges_day_7=nudges_day_7,
        errors=errors,
    )


def _hash_template_invite_token(raw_token: str) -> str:
    return hashlib.sha256(raw_token.strip().encode("utf-8")).hexdigest()


async def create_template_invite(
    user_id: str,
    template_id: str,
    data: CreateTemplateInviteRequest | None = None,
) -> CreateTemplateInviteResponse:
    """Host generates a 256-bit invite token for QR / link joining (stored hashed)."""
    revoke_previous = bool(data.revoke_previous) if data is not None else False
    raw_token = secrets.token_urlsafe(32)
    token_hash = _hash_template_invite_token(raw_token)
    expires_at = datetime.now(UTC) + timedelta(days=30)

    async with get_db_connection() as conn, conn.transaction():
        tpl = await subscriptions_repo.lock_template_for_update(conn, template_id)
        if not tpl:
            raise NotFoundError("Subscription not found.")
        if str(tpl["host_id"]) != user_id:
            raise ForbiddenError("Only the subscription host can create invites.")
        if tpl.get("ended_at") is not None:
            raise ConflictError("This subscription has ended.")

        if revoke_previous:
            await subscriptions_repo.revoke_active_template_invites(conn, template_id)

        await subscriptions_repo.create_template_invite(
            conn,
            template_id=template_id,
            token_hash=token_hash,
            created_by=user_id,
            expires_at=expires_at,
        )
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_invite_created",
            resource_type="recurring_template",
            resource_id=template_id,
            after_state={"revoked_previous": revoke_previous},
        )

    return CreateTemplateInviteResponse(
        template_id=template_id,
        invite_token=raw_token,
        expires_at=expires_at,
    )


async def revoke_template_invites(
    user_id: str,
    template_id: str,
) -> RevokeTemplateInvitesResponse:
    """Host revokes all active invite tokens for a recurring template."""
    async with get_db_connection() as conn, conn.transaction():
        tpl = await subscriptions_repo.lock_template_for_update(conn, template_id)
        if not tpl:
            raise NotFoundError("Subscription not found.")
        if str(tpl["host_id"]) != user_id:
            raise ForbiddenError("Only the subscription host can revoke invites.")
        revoked_count = await subscriptions_repo.revoke_active_template_invites(
            conn,
            template_id,
        )
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_invites_revoked",
            resource_type="recurring_template",
            resource_id=template_id,
            after_state={"revoked_count": revoked_count},
        )
    return RevokeTemplateInvitesResponse(
        template_id=template_id,
        revoked_count=revoked_count,
    )


async def preview_template_invite(
    user_id: str,
    invite_token: str,
) -> PreviewTemplateInviteResponse:
    """Validate an invite token and return template summary without joining."""
    token_hash = _hash_template_invite_token(invite_token)
    async with get_db_connection() as conn:
        invite = await subscriptions_repo.get_active_template_invite(conn, token_hash)
        if not invite:
            raise NotFoundError("Invalid or expired subscription invite link.")
        template_id = str(invite["template_id"])
        tpl = await subscriptions_repo.get_template_by_id(conn, template_id)
        if not tpl:
            raise NotFoundError("Invalid or expired subscription invite link.")
        members = await subscriptions_repo.list_template_members(
            conn,
            template_id,
            active_only=True,
        )
        host_m = next((m for m in members if m.get("role") == "host"), None)
        already_member = (str(tpl["host_id"]) == user_id) or any(
            m.get("user_id") is not None and str(m["user_id"]) == user_id
            for m in members
        )
    return PreviewTemplateInviteResponse(
        template_id=template_id,
        title=str(tpl["title"]),
        icon_key=str(tpl["icon_key"]),
        mode=str(tpl["mode"]),
        cadence=str(tpl["cadence"]),
        default_amount_paise=tpl.get("default_amount_paise"),
        host_display_name=str(host_m["display_name"]) if host_m else "Host",
        member_count=len(members),
        already_member=already_member,
    )


async def join_template_via_invite(
    user_id: str,
    data: JoinTemplateRequest,
) -> JoinTemplateResponse:
    """Authenticated user joins a recurring subscription template via invite token."""
    token_hash = _hash_template_invite_token(data.invite_token)
    async with get_db_connection() as conn, conn.transaction():
        invite = await subscriptions_repo.get_active_template_invite(conn, token_hash)
        if not invite:
            raise NotFoundError("Invalid or expired subscription invite link.")
        template_id = str(invite["template_id"])
        tpl = await subscriptions_repo.lock_template_for_update(conn, template_id)
        if not tpl:
            raise NotFoundError("Invalid or expired subscription invite link.")
        if tpl.get("ended_at") is not None:
            raise ConflictError("This subscription has ended.")

        members = await subscriptions_repo.list_template_members(
            conn,
            template_id,
            active_only=True,
        )
        existing_active = next(
            (
                m
                for m in members
                if m.get("user_id") is not None and str(m["user_id"]) == user_id
            ),
            None,
        )
        if existing_active is not None:
            return JoinTemplateResponse(
                template_id=template_id,
                member_id=str(existing_active["id"]),
                title=str(tpl["title"]),
                already_member=True,
            )

        if len(members) >= 30:
            raise ConflictError("This subscription has reached the 30-member limit.")

        display_name = data.display_name
        if not display_name:
            profile = await users_repo.get_user_profile(conn, user_id)
            raw_name = str(profile["display_name"]).strip() if profile and profile.get("display_name") else ""
            display_name = raw_name[:40] if raw_name else "Member"

        member_row, already = await subscriptions_repo.add_or_reactivate_template_member(
            conn,
            template_id=template_id,
            user_id=user_id,
            display_name=display_name,
            split_rule=str(tpl["split_rule"]),
        )
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_member_joined",
            resource_type="recurring_template",
            resource_id=template_id,
            after_state={"member_id": str(member_row["id"]), "already_member": already},
        )
    return JoinTemplateResponse(
        template_id=template_id,
        member_id=str(member_row["id"]),
        title=str(tpl["title"]),
        already_member=already,
    )


async def end_template(
    user_id: str,
    template_id: str,
) -> EndTemplateResponse:
    """Host permanently ends a recurring subscription (history & unpaid ledgers stay intact)."""
    async with get_db_connection() as conn, conn.transaction():
        tpl = await subscriptions_repo.lock_template_for_update(conn, template_id)
        if not tpl:
            raise NotFoundError("Subscription not found.")
        if str(tpl["host_id"]) != user_id:
            raise ForbiddenError("Only the subscription host can end it.")

        ended_row = await subscriptions_repo.end_template_row(conn, template_id)
        revoked_count = await subscriptions_repo.revoke_active_template_invites(
            conn,
            template_id,
        )
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_template_ended",
            resource_type="recurring_template",
            resource_id=template_id,
            after_state={"revoked_invites_count": revoked_count},
        )

    return EndTemplateResponse(
        template_id=template_id,
        ended_at=ended_row["ended_at"],
        revoked_invites_count=revoked_count,
    )


async def delete_draft_template(
    user_id: str,
    template_id: str,
) -> None:
    """Host permanently deletes an unpublished subscription draft."""
    async with get_db_connection() as conn, conn.transaction():
        tpl = await subscriptions_repo.lock_template_for_update(conn, template_id)
        if not tpl:
            raise NotFoundError("Subscription draft not found.")
        if str(tpl["host_id"]) != user_id:
            raise ForbiddenError("Only the subscription host can delete this draft.")
        if not bool(tpl.get("is_draft") or False):
            raise ConflictError(
                "Only draft subscriptions can be deleted. Use End Subscription instead.",
            )
        deleted = await subscriptions_repo.delete_draft_template_row(conn, template_id)
        if not deleted:
            raise ConflictError("Only draft subscriptions can be deleted.")
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="subscription_draft_deleted",
            resource_type="recurring_template",
            resource_id=template_id,
            after_state={"deleted": True},
        )
