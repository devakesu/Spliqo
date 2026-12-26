"""Service for Phase 4 Casual Purchases (Quick Split), Split Checkout Payers,
Standalone Multi-Payer Transfers, and Event Ticket OCR.
"""

from typing import Any

from app.core.config import settings
from app.core.database import get_db_connection
from app.core.errors import (
    ConflictError,
    FeatureDisabledError,
    ForbiddenError,
    NotFoundError,
    ReconciliationError,
    SpliqoBaseError,
)
from app.core.infra.logging import capture_invariant_violation
from app.core.security.fle import compute_blind_index, get_envelope_encryptor
from app.domain.debt_simplifier import compute_casual_shares, simplify_debts
from app.integrations.gemini import ReceiptUploadPart
from app.integrations.gemini_event_ticket import parse_event_ticket_documents
from app.integrations.gemini_travel import TicketFingerprint
from app.repositories import (
    audit_repo,
    claims_repo,
    events_repo,
    idempotency_repo,
    sessions_repo,
    settlements_repo,
    users_repo,
)
from app.schemas.sessions import (
    CreateQuickSplitRequest,
    CreateQuickSplitResponse,
    ExistingTicketFingerprint,
    ParsedEventAddonLineResponse,
    ParsedEventTicketLineResponse,
    ParseEventTicketResponse,
    QuickSplitMemberInput,
    SessionPayerResponse,
    SessionTransferPaymentIntentResponse,
    SessionTransferResponse,
    TicketFingerprintResponse,
    TravelDuplicateWarningResponse,
    UpdateSessionPayersRequest,
)
from app.services.payments_service import _format_indian_upi_phone, mask_upi_id
from app.services.sessions_service import _build_session_response
from app.services.users_service import mask_phone_number


def _format_amount_paise(amount_paise: int) -> str:
    return f"{amount_paise // 100}.{amount_paise % 100:02d}"


def _to_transfer_response(row: dict[str, Any]) -> SessionTransferResponse:
    mp = row.get("marked_pending_at")
    cf = row.get("confirmed_at")
    return SessionTransferResponse(
        id=str(row["id"]),
        session_id=str(row["session_id"]),
        from_participant_id=str(row["from_participant_id"]),
        to_participant_id=str(row["to_participant_id"]),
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
        marked_pending_at=mp.isoformat() if mp is not None else None,
        confirmed_at=cf.isoformat() if cf is not None else None,
    )


async def parse_event_tickets(
    user_id: str,
    documents: list[ReceiptUploadPart],
    existing_fingerprints: list[ExistingTicketFingerprint],
) -> ParseEventTicketResponse:
    """Parse BookMyShow / District / Concert / Fest tickets with duplicate checks."""
    fps = [
        TicketFingerprint(
            image_sha256=fp.image_sha256,
            image_dhash=fp.image_dhash,
            ticket_ref=fp.ticket_ref,
            passenger_name=fp.passenger_name,
            fare_paise=fp.fare_paise,
        )
        for fp in existing_fingerprints
    ]
    result = await parse_event_ticket_documents(
        documents,
        existing_fingerprints=fps,
    )

    async with get_db_connection() as conn:
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="event_ticket_parsed",
            resource_type="user",
            resource_id=user_id,
            after_state={
                "model_id": result.model_id,
                "prompt_version": result.prompt_version,
                "file_count": len(documents),
                "ticket_count": len(result.data.tickets),
                "addon_count": len(result.data.addons),
                "duplicate_warning_count": len(result.duplicate_warnings),
            },
        )

    return ParseEventTicketResponse(
        event_title=result.data.event_title,
        venue=result.data.venue,
        platform=result.data.platform,
        event_kind=result.data.event_kind,
        event_date=result.data.event_date,
        show_time=result.data.show_time,
        booking_ref=result.data.booking_ref,
        tickets=[
            ParsedEventTicketLineResponse(
                tier_name=t.tier_name,
                seat_label=t.seat_label,
                price_paise=t.price_paise,
                quantity=t.quantity,
            )
            for t in result.data.tickets
        ],
        addons=[
            ParsedEventAddonLineResponse(
                name=a.name,
                price_paise=a.price_paise,
                quantity=a.quantity,
            )
            for a in result.data.addons
        ],
        convenience_fees_paise=result.data.convenience_fees_paise,
        tax_paise=result.data.tax_paise,
        discount_paise=result.data.discount_paise,
        total_paise=result.data.total_paise,
        image_fingerprints=[
            TicketFingerprintResponse(
                image_sha256=fp.image_sha256,
                image_dhash=fp.image_dhash,
            )
            for fp in result.fingerprints
        ],
        duplicate_warnings=[
            TravelDuplicateWarningResponse(
                code=w.code,
                message=w.message,
                ticket_index=w.ticket_index,
                matched_ref=w.matched_ref,
            )
            for w in result.duplicate_warnings
        ],
        needs_review=True,
        model_id=result.model_id,
    )


async def list_session_payers(
    user_id: str,
    session_id: str,
) -> list[SessionPayerResponse]:
    async with get_db_connection() as conn:
        participant = await sessions_repo.get_participant(conn, session_id, user_id)
        if not participant:
            raise NotFoundError("Session not found.")
        rows = await sessions_repo.list_session_payers(conn, session_id)
    return [SessionPayerResponse(**r) for r in rows]


async def upsert_session_payers(
    user_id: str,
    session_id: str,
    data: UpdateSessionPayersRequest,
) -> list[SessionPayerResponse]:
    """Host replaces upfront checkout payers while session is not finalized/cancelled."""
    total_paid = sum(p.paid_paise for p in data.payers)
    if total_paid > 10_000_000:
        raise ReconciliationError("Total paid exceeds the maximum receipt limit.")

    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")
        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can edit checkout payers.")
        if session_row["status"] not in ("draft", "active", "reviewing"):
            raise ConflictError(
                f"Cannot edit checkout payers in '{session_row['status']}' state.",
            )

        participants = await sessions_repo.list_participants(conn, session_id)
        valid_pids = {str(p["id"]) for p in participants}
        dedup: dict[str, int] = {}
        for p in data.payers:
            pid = str(p.participant_id)
            if pid not in valid_pids:
                raise NotFoundError(
                    "One or more participants do not belong to this session.",
                )
            if pid in dedup:
                raise SpliqoBaseError(
                    code="duplicate_payer",
                    message="Duplicate participant in checkout payers.",
                    status_code=422,
                )
            dedup[pid] = p.paid_paise

        saved = await sessions_repo.replace_session_payers(
            conn,
            session_id,
            [(pid, amt) for pid, amt in dedup.items()],
        )
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_payers_updated",
            resource_type="session",
            resource_id=session_id,
            after_state={"payer_count": len(saved), "total_paid_paise": total_paid},
        )
    return [SessionPayerResponse(**r) for r in saved]


async def build_and_store_session_transfers(
    conn: Any,
    *,
    session_id: str,
    participants: list[dict[str, Any]],
    final_amounts: dict[str, int],
    payers: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    """Compute simplified transfers when multiple payers or a non-host sole payer exist."""
    host_p = next(p for p in participants if p["role"] == "host")
    host_pid = str(host_p["id"])
    positive_payers = [p for p in payers if int(p["paid_paise"]) > 0]
    if not positive_payers:
        return []
    if (
        len(positive_payers) == 1
        and str(positive_payers[0]["participant_id"]) == host_pid
    ):
        return []

    by_pid = {str(p["id"]): p for p in participants}
    paid_map = {str(p["id"]): 0 for p in participants}
    for pr in positive_payers:
        pid = str(pr["participant_id"])
        paid_map[pid] = paid_map.get(pid, 0) + int(pr["paid_paise"])

    net_map = {pid: paid_map[pid] - int(final_amounts.get(pid, 0)) for pid in by_pid}
    try:
        transfers = simplify_debts(net_map)
    except RuntimeError as exc:
        capture_invariant_violation(
            "build_session_transfers",
            session_id=session_id,
            details={
                "error": str(exc),
                "participant_count": len(participants),
            },
        )
        raise SpliqoBaseError(
            message="Request could not be processed.",
            code="internal_error",
            status_code=500,
        ) from exc
    rows = [
        {
            "from_participant_id": t.from_id,
            "to_participant_id": t.to_id,
            "from_user_id": (
                str(by_pid[t.from_id]["user_id"])
                if by_pid[t.from_id].get("user_id") is not None
                else None
            ),
            "to_user_id": (
                str(by_pid[t.to_id]["user_id"])
                if by_pid[t.to_id].get("user_id") is not None
                else None
            ),
            "from_name": str(by_pid[t.from_id]["display_name"]),
            "to_name": str(by_pid[t.to_id]["display_name"]),
            "amount_paise": t.amount_paise,
        }
        for t in transfers
    ]
    return await sessions_repo.replace_session_transfers(conn, session_id, rows)


def _validate_quick_split_inputs(
    data: CreateQuickSplitRequest,
) -> tuple[QuickSplitMemberInput, list[QuickSplitMemberInput], dict[str, int]]:
    hosts = [m for m in data.members if m.is_host]
    if len(hosts) != 1:
        raise SpliqoBaseError(
            code="invalid_quick_split_host",
            message="Exactly one host member must be included.",
            status_code=422,
        )
    host_member = hosts[0]
    share_members = [m for m in data.members if not (data.exclude_payer and m.is_host)]
    if not share_members:
        raise SpliqoBaseError(
            code="no_split_members",
            message="At least one person must share this purchase.",
            status_code=422,
        )

    share_inputs = {m.key: m.share_value for m in share_members}
    try:
        shares = compute_casual_shares(data.total_paise, data.split_mode, share_inputs)
    except ValueError as exc:
        raise ReconciliationError(f"Could not compute shares: {exc}") from exc
    except RuntimeError as exc:
        capture_invariant_violation(
            "quick_split",
            session_id="draft",
            details={
                "error": str(exc),
                "split_mode": data.split_mode,
                "total_paise": data.total_paise,
                "member_count": len(share_inputs),
            },
        )
        raise SpliqoBaseError(
            message="Request could not be processed.",
            code="internal_error",
            status_code=500,
        ) from exc

    if data.split_payment_at_checkout:
        paid_sum = sum(m.paid_paise for m in data.members)
        if paid_sum != data.total_paise:
            raise ReconciliationError(
                "Checkout payer amounts must equal the total purchase amount.",
            )
    return host_member, share_members, shares


async def _persist_quick_split_participants(
    conn: Any,
    *,
    session_id: str,
    host_id: str,
    host_member: QuickSplitMemberInput,
    members: list[QuickSplitMemberInput],
) -> tuple[dict[str, str], list[dict[str, Any]]]:
    """Insert non-host participants (matching Spliqo users via phone blind index)."""
    host_p = await sessions_repo.get_participant(conn, session_id, host_id)
    if not host_p:
        raise RuntimeError("Host participant missing after session creation.")
    key_to_pid: dict[str, str] = {host_member.key: str(host_p["id"])}
    for m in members:
        if m.is_host:
            continue
        linked_uid: str | None = str(m.user_id) if m.user_id is not None else None
        phone_bidx: str | None = None
        if m.phone_number:
            phone_bidx = compute_blind_index(
                plaintext=m.phone_number,
                key=settings.fle_blind_index_key,
            )
            if linked_uid is None:
                found_user = await users_repo.get_user_by_phone_bidx(conn, phone_bidx)
                if found_user is not None:
                    linked_uid = str(found_user["id"])
        row = await conn.fetchrow(
            """
            INSERT INTO public.session_participants (
              session_id, user_id, role, display_name,
              phone_number_bidx, selection_completed_at, accepted_at
            )
            VALUES ($1, $2, 'participant', $3, $4, now(), CASE WHEN $2 IS NOT NULL THEN now() ELSE NULL END)
            RETURNING id;
            """,
            session_id,
            linked_uid,
            m.display_name,
            phone_bidx,
        )
        if row:
            key_to_pid[m.key] = str(row["id"])

    await conn.execute(
        """
        UPDATE public.session_participants
        SET selection_completed_at = now()
        WHERE session_id = $1 AND role = 'host';
        """,
        session_id,
    )
    all_participants = await sessions_repo.list_participants(conn, session_id)
    return key_to_pid, all_participants


async def _persist_quick_split_payout(
    conn: Any,
    *,
    session_id: str,
    user_id: str,
    data: CreateQuickSplitRequest,
) -> str | None:
    if data.payout_method_type is None or data.payout_method_value is None:
        return None
    encryptor = get_envelope_encryptor()
    value = data.payout_method_value
    value_bidx = compute_blind_index(
        plaintext=value,
        key=settings.fle_blind_index_key,
    )
    enc = await encryptor.encrypt(
        plaintext=value,
        associated_data=f"{session_id}:{user_id}".encode(),
    )
    await settlements_repo.upsert_session_payout_method(
        conn=conn,
        session_id=session_id,
        method_type=data.payout_method_type,
        value_encrypted=enc,
        value_bidx=value_bidx,
    )
    return (
        mask_phone_number(value)
        if data.payout_method_type == "upi_phone"
        else mask_upi_id(value)
    )


async def _verify_open_event_membership(
    conn: Any,
    user_id: str,
    event_id_str: str | None,
) -> None:
    if event_id_str is None:
        return
    if not settings.enable_events_feature:
        # DEFERRED: Events & Group Trips is gated off (Coming Soon).
        raise FeatureDisabledError(message="Events & Group Trips is coming soon.")
    event_row = await events_repo.lock_event_for_share(conn, event_id_str)
    if not event_row:
        raise NotFoundError("Event not found.")
    is_member = str(event_row["created_by"]) == user_id or (
        await events_repo.get_active_member_by_user(conn, event_id_str, user_id)
        is not None
    )
    if not is_member:
        raise NotFoundError("Event not found.")
    if event_row["status"] != "open":
        raise ConflictError("Cannot add expenses to an event that is no longer open.")


def _build_quick_split_items(
    data: CreateQuickSplitRequest,
    shares_by_key: dict[str, int],
) -> list[tuple[str, dict[str, Any]]]:
    member_by_key = {m.key: m for m in data.members}
    non_zero_items: list[tuple[str, dict[str, Any]]] = []
    for pos, (m_key, share_paise) in enumerate(
        (k, v) for k, v in shares_by_key.items() if v > 0
    ):
        m_name = member_by_key[m_key].display_name
        non_zero_items.append(
            (
                m_key,
                {
                    "name": f"{m_name}'s share"[:80],
                    "price_paise": share_paise,
                    "position": pos,
                    "item_kind": "casual_share",
                },
            ),
        )
    return non_zero_items


async def _persist_quick_split_settlement_and_transfers(
    conn: Any,
    *,
    session_id: str,
    data: CreateQuickSplitRequest,
    host_member: QuickSplitMemberInput,
    key_to_pid: dict[str, str],
    all_participants: list[dict[str, Any]],
    shares_by_key: dict[str, int],
    is_standalone: bool,
) -> tuple[dict[str, int], list[dict[str, Any]]]:
    final_amounts = {
        key_to_pid[m.key]: int(shares_by_key.get(m.key, 0)) for m in data.members
    }
    auto_paid = {
        key_to_pid[host_member.key],
        *(pid for pid, amt in final_amounts.items() if amt == 0),
    }
    await settlements_repo.bulk_create_settlements(
        conn,
        session_id,
        final_amounts,
        auto_paid_participant_ids=auto_paid,
    )
    transfer_rows: list[dict[str, Any]] = []
    if data.split_payment_at_checkout:
        payer_tuples = [
            (key_to_pid[m.key], m.paid_paise) for m in data.members if m.paid_paise > 0
        ]
        saved_payers = await sessions_repo.replace_session_payers(
            conn,
            session_id,
            payer_tuples,
        )
        if is_standalone:
            transfer_rows = await build_and_store_session_transfers(
                conn,
                session_id=session_id,
                participants=all_participants,
                final_amounts=final_amounts,
                payers=saved_payers,
            )
    return final_amounts, transfer_rows


async def create_and_finalize_quick_split(
    user_id: str,
    data: CreateQuickSplitRequest,
    *,
    idempotency_key: str | None = None,
) -> CreateQuickSplitResponse:
    """Atomic Casual Purchase Quick Split creation, allocation, and finalisation."""
    key = idempotency_repo.validate_idempotency_key(idempotency_key)
    endpoint = "POST:/v1/sessions/quick-split"
    req_hash = idempotency_repo.compute_request_hash(data.model_dump(mode="json"))

    host_member, _share_members, shares_by_key = _validate_quick_split_inputs(data)
    event_id_str = str(data.event_id) if data.event_id is not None else None
    is_standalone = event_id_str is None

    if (
        is_standalone
        and not data.split_payment_at_checkout
        and (data.payout_method_type is None or data.payout_method_value is None)
    ):
        raise SpliqoBaseError(
            code="payout_method_required",
            message="Please select a payout UPI method before finalizing.",
            status_code=422,
        )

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
                return CreateQuickSplitResponse.model_validate(replay["response_body"])

        await _verify_open_event_membership(conn, user_id, event_id_str)
        non_zero_items = _build_quick_split_items(data, shares_by_key)
        session_row, inserted_items = await sessions_repo.create_session_with_items(
            conn=conn,
            host_id=user_id,
            title=data.title,
            subtotal_paise=data.total_paise,
            tax_paise=0,
            service_charge_paise=0,
            discount_paise=0,
            round_off_paise=0,
            total_paise=data.total_paise,
            host_display_name=data.host_display_name,
            items=[item for _, item in non_zero_items],
            bill_metadata={
                "split_mode": data.split_mode,
                "exclude_payer": "true" if data.exclude_payer else "false",
                "icon_key": data.icon_key,
                "quick_split": "true",
            },
            category="other_purchase",
            event_id=event_id_str,
        )
        session_id = str(session_row["id"])
        key_to_pid, all_participants = await _persist_quick_split_participants(
            conn,
            session_id=session_id,
            host_id=user_id,
            host_member=host_member,
            members=data.members,
        )
        if event_id_str is not None:
            from app.services.events_service import (
                ensure_session_participants_in_event,
            )

            await ensure_session_participants_in_event(
                conn,
                event_id_str,
                all_participants,
            )
        sorted_items = sorted(inserted_items, key=lambda r: int(r["position"]))
        claim_pairs = [
            (str(sorted_items[idx]["id"]), key_to_pid[m_key])
            for idx, (m_key, _) in enumerate(non_zero_items)
        ]
        if claim_pairs:
            await claims_repo.bulk_insert_host_claims(conn, session_id, claim_pairs)

        (
            final_amounts,
            transfer_rows,
        ) = await _persist_quick_split_settlement_and_transfers(
            conn,
            session_id=session_id,
            data=data,
            host_member=host_member,
            key_to_pid=key_to_pid,
            all_participants=all_participants,
            shares_by_key=shares_by_key,
            is_standalone=is_standalone,
        )
        masked_payout = (
            await _persist_quick_split_payout(
                conn,
                session_id=session_id,
                user_id=user_id,
                data=data,
            )
            if is_standalone
            else None
        )
        updated_session = await sessions_repo.update_session_status(
            conn,
            session_id,
            "finalized",
        )
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="quick_split_finalized",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "split_mode": data.split_mode,
                "exclude_payer": data.exclude_payer,
                "split_payment_at_checkout": data.split_payment_at_checkout,
                "event_id": event_id_str,
                "total_paise": data.total_paise,
                "member_count": len(data.members),
                "transfer_count": len(transfer_rows),
                "masked_payout": masked_payout,
            },
        )
        response = CreateQuickSplitResponse(
            session=_build_session_response(updated_session, sorted_items),
            final_amounts=final_amounts,
            transfers=[_to_transfer_response(r) for r in transfer_rows],
        )
        if key is not None:
            await idempotency_repo.save_idempotency_record(
                conn,
                actor_id=user_id,
                idempotency_key=key,
                endpoint=endpoint,
                request_hash=req_hash,
                status_code=201,
                response_body=response.model_dump(),
            )
        return response


async def list_session_transfers(
    user_id: str,
    session_id: str,
) -> list[SessionTransferResponse]:
    async with get_db_connection() as conn:
        session_row = await sessions_repo.get_session_by_id(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")
        participant = await sessions_repo.get_participant(conn, session_id, user_id)
        if not participant:
            raise NotFoundError("Session not found.")
        rows = await sessions_repo.list_session_transfers(conn, session_id)
        is_host = str(session_row["host_id"]) == user_id
        visible = [
            r
            for r in rows
            if is_host
            or str(r.get("from_user_id") or "") == user_id
            or str(r.get("to_user_id") or "") == user_id
        ]
    return [_to_transfer_response(r) for r in visible]


async def get_session_transfer_payment_intent(
    user_id: str,
    session_id: str,
    transfer_id: str,
) -> SessionTransferPaymentIntentResponse:
    """Return decrypted UPI hand-off details strictly to the unpaid debtor."""
    encryptor = get_envelope_encryptor()
    async with get_db_connection() as conn:
        transfer = await sessions_repo.get_session_transfer(
            conn,
            session_id,
            transfer_id,
        )
        if not transfer:
            raise NotFoundError("Transfer not found.")
        if str(transfer.get("from_user_id") or "") != user_id:
            raise ForbiddenError("Only the payer can request payment details.")
        if transfer["pay_status"] != "unpaid":
            raise ConflictError("Transfer is no longer unpaid.")

        payee_uid = (
            str(transfer["to_user_id"])
            if transfer.get("to_user_id") is not None
            else None
        )
        if payee_uid is None:
            raise ConflictError(
                "This member has not joined Spliqo yet. Settle directly and let the host confirm.",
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

    amount = int(transfer["amount_paise"])
    ref_hex = transfer_id.replace("-", "").upper()[:5]
    return SessionTransferPaymentIntentResponse(
        transfer_id=transfer_id,
        session_id=session_id,
        payee_name=str(transfer["to_name"]),
        payout_method_type=method_type,  # type: ignore[arg-type]
        payout_method_value=value,
        amount_paise=amount,
        formatted_amount=_format_amount_paise(amount),
        reference_code=f"SPL-T{ref_hex}",
    )


async def mark_session_transfer_paid(
    user_id: str,
    session_id: str,
    transfer_id: str,
) -> SessionTransferResponse:
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")
        transfer = await sessions_repo.get_session_transfer(
            conn,
            session_id,
            transfer_id,
            for_update=True,
        )
        if not transfer:
            raise NotFoundError("Transfer not found.")
        if str(transfer.get("from_user_id") or "") != user_id:
            raise ForbiddenError("Only the payer can mark this transfer as paid.")
        if transfer["pay_status"] in ("pending", "paid"):
            return _to_transfer_response(transfer)
        updated = await sessions_repo.update_session_transfer_status(
            conn,
            transfer_id,
            expected_status="unpaid",
            new_status="pending",
        )
        if not updated:
            raise ConflictError("Could not update transfer status.")
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_transfer_marked_pending",
            resource_type="session_transfer",
            resource_id=transfer_id,
            after_state={"session_id": session_id, "pay_status": "pending"},
        )
        return _to_transfer_response(updated)


async def confirm_session_transfer(
    user_id: str,
    session_id: str,
    transfer_id: str,
    action: str,
) -> SessionTransferResponse:
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")
        transfer = await sessions_repo.get_session_transfer(
            conn,
            session_id,
            transfer_id,
            for_update=True,
        )
        if not transfer:
            raise NotFoundError("Transfer not found.")

        payee_uid = (
            str(transfer["to_user_id"])
            if transfer.get("to_user_id") is not None
            else None
        )
        is_allowed = (
            payee_uid == user_id
            if payee_uid is not None
            else str(session_row["host_id"]) == user_id
        )
        if not is_allowed:
            raise ForbiddenError("Only the payee can confirm or reject this transfer.")

        current = str(transfer["pay_status"])
        if action == "confirm_paid":
            if current == "paid":
                return _to_transfer_response(transfer)
            new_status = "paid"
        else:
            if current != "pending":
                raise ConflictError("Only pending transfers can be rejected.")
            new_status = "unpaid"

        updated = await sessions_repo.update_session_transfer_status(
            conn,
            transfer_id,
            expected_status=current,
            new_status=new_status,
        )
        if not updated:
            raise ConflictError("Transfer status changed concurrently.")
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action=f"session_transfer_{action}",
            resource_type="session_transfer",
            resource_id=transfer_id,
            after_state={"session_id": session_id, "pay_status": new_status},
        )
        return _to_transfer_response(updated)
