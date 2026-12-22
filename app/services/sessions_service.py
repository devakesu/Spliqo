"""Service for session lifecycle, draft activation, host resolution, and finalization."""

import json
from typing import Any

from app.core.config import settings
from app.core.database import get_db_connection
from app.core.errors import (
    ConflictError,
    ForbiddenError,
    NotFoundError,
    ReconciliationError,
    SpliqoBaseError,
    UnresolvedItemsError,
)
from app.core.security.fle import compute_blind_index, get_envelope_encryptor
from app.domain.allocation import calculate_split
from app.integrations.gemini import ReceiptUploadPart, parse_receipt_documents
from app.repositories import (
    audit_repo,
    claims_repo,
    invites_repo,
    sessions_repo,
    settlements_repo,
    users_repo,
)
from app.schemas.sessions import (
    BillItemResponse,
    CreateDraftItemSchema,
    CreateDraftSessionRequest,
    FinalizeSessionRequest,
    FinalizeSessionResponse,
    ParsedGroupItemResponse,
    ParseReceiptResponse,
    PatchDraftSessionRequest,
    ResolveUnclaimedRequest,
    SessionResponse,
    UpdateDraftSessionRequest,
)
from app.services.payments_service import mask_upi_id
from app.services.users_service import mask_phone_number


def _parse_bill_metadata(raw: Any) -> dict[str, str]:
    """Decode JSONB bill_metadata column into a clean dict[str, str]."""
    if raw is None:
        return {}
    data: Any = raw
    if isinstance(raw, str):
        try:
            data = json.loads(raw)
        except json.JSONDecodeError:
            return {}
    if not isinstance(data, dict):
        return {}
    result: dict[str, str] = {}
    for k, v in data.items():  # pyright: ignore[reportUnknownVariableType]
        if isinstance(k, str) and isinstance(v, str):
            result[k] = v
    return result


def _redact_audit_session(session_row: dict[str, Any]) -> dict[str, Any]:
    """Omit receipt bill_metadata values from audit logs (STANDARDS.md §18.5)."""
    return {k: v for k, v in session_row.items() if k != "bill_metadata"}


def _build_session_response(
    session_row: dict[str, Any],
    items: list[dict[str, Any]],
) -> SessionResponse:
    """Map DB session row and bill items into a typed SessionResponse DTO."""
    return SessionResponse(
        id=str(session_row["id"]),
        host_id=str(session_row["host_id"]),
        title=session_row["title"],
        currency=session_row["currency"],
        subtotal_paise=session_row["subtotal_paise"],
        tax_paise=session_row["tax_paise"],
        service_charge_paise=session_row["service_charge_paise"],
        discount_paise=session_row["discount_paise"],
        round_off_paise=session_row["round_off_paise"],
        total_paise=session_row["total_paise"],
        status=session_row["status"],
        revision=session_row["revision"],
        bill_metadata=_parse_bill_metadata(session_row.get("bill_metadata")),
        items=[BillItemResponse(**item) for item in items],
    )


async def parse_and_create_draft(
    user_id: str,
    documents: list[ReceiptUploadPart],
    host_display_name: str = "Host",
) -> ParseReceiptResponse:
    """Parse receipt image(s) or PDF via Gemini Vision and persist a draft session."""
    result = await parse_receipt_documents(documents)
    parsed_data = result.parsed

    draft_request = CreateDraftSessionRequest(
        title=result.session_title or parsed_data.merchant_name,
        subtotal_paise=parsed_data.subtotal_paise,
        tax_paise=parsed_data.tax_paise,
        service_charge_paise=parsed_data.service_charge_paise,
        discount_paise=parsed_data.discount_paise,
        round_off_paise=parsed_data.round_off_paise,
        total_paise=parsed_data.total_paise,
        host_display_name=host_display_name,
        bill_metadata=result.bill_metadata,
        items=[
            CreateDraftItemSchema(
                name=item.name,
                price_paise=item.price_paise,
                position=idx,
            )
            for idx, item in enumerate(result.expanded_items)
        ],
    )

    session_resp = await create_draft(user_id=user_id, data=draft_request)

    # SECURITY: Log only metadata counts (never receipt text, values, or image bytes).
    async with get_db_connection() as conn:
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="receipt_parsed",
            resource_type="session",
            resource_id=session_resp.id,
            after_state={
                "model_id": result.model_id,
                "prompt_version": result.prompt_version,
                "file_count": len(documents),
                "mime_types": [doc.content_type for doc in documents],
                "flags": result.flags,
                "validation_outcome": "ok_with_flags" if result.flags else "ok",
                "item_count": len(result.expanded_items),
                "metadata_count": len(result.bill_metadata),
            },
        )

    grouped_items = [
        ParsedGroupItemResponse(
            name=item.name,
            quantity=item.quantity,
            unit_price_paise=item.unit_price_paise,
            line_total_paise=(
                item.line_total_paise
                if item.line_total_paise is not None
                else item.unit_price_paise * item.quantity
            ),
        )
        for item in parsed_data.items
    ]

    return ParseReceiptResponse(
        session=session_resp,
        needs_review=True,
        flags=result.flags,
        parsed_items=grouped_items,
        detected_gst_bps=result.detected_gst_bps,
        model_id=result.model_id,
    )


async def create_draft(
    user_id: str,
    data: CreateDraftSessionRequest,
) -> SessionResponse:
    """Create a new draft session and line items."""
    # Validate items sum to subtotal_paise
    items_sum = sum(item.price_paise for item in data.items)
    if items_sum != data.subtotal_paise:
        raise ReconciliationError("Sum of line items must equal subtotal_paise.")

    # Validate equation: total = subtotal + tax + service - discount + round_off
    expected_total = (
        data.subtotal_paise
        + data.tax_paise
        + data.service_charge_paise
        - data.discount_paise
        + data.round_off_paise
    )
    if expected_total != data.total_paise:
        raise ReconciliationError(
            "Session adjustments do not reconcile with total_paise.",
        )

    async with get_db_connection() as conn, conn.transaction():
        session_row, items = await sessions_repo.create_session_with_items(
            conn=conn,
            host_id=user_id,
            title=data.title,
            subtotal_paise=data.subtotal_paise,
            tax_paise=data.tax_paise,
            service_charge_paise=data.service_charge_paise,
            discount_paise=data.discount_paise,
            round_off_paise=data.round_off_paise,
            total_paise=data.total_paise,
            host_display_name=data.host_display_name,
            items=[item.model_dump() for item in data.items],
            bill_metadata=data.bill_metadata,
        )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_draft_created",
            resource_type="session",
            resource_id=str(session_row["id"]),
            after_state=_redact_audit_session(session_row),
        )

        return _build_session_response(session_row, items)


async def update_draft(
    user_id: str,
    session_id: str,
    data: UpdateDraftSessionRequest,
) -> SessionResponse:
    """Update line items and adjustments in an existing draft session before activation."""
    # 1. Validate line items sum to subtotal_paise (Section 4.2)
    items_sum = sum(item.price_paise for item in data.items)
    if items_sum != data.subtotal_paise:
        raise ReconciliationError("Sum of line items must equal subtotal_paise.")

    # 2. Validate equation: total = subtotal + tax + service - discount + round_off
    expected_total = (
        data.subtotal_paise
        + data.tax_paise
        + data.service_charge_paise
        - data.discount_paise
        + data.round_off_paise
    )
    if expected_total != data.total_paise:
        raise ReconciliationError(
            "Session adjustments do not reconcile with total_paise.",
        )

    async with get_db_connection() as conn, conn.transaction():
        # Lock session for update to verify state
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can update draft session items.")

        if session_row["status"] != "draft":
            raise ConflictError(
                f"Cannot edit session in '{session_row['status']}' state.",
            )

        updated_row, items = await sessions_repo.update_draft_session_with_items(
            conn=conn,
            session_id=session_id,
            title=data.title,
            subtotal_paise=data.subtotal_paise,
            tax_paise=data.tax_paise,
            service_charge_paise=data.service_charge_paise,
            discount_paise=data.discount_paise,
            round_off_paise=data.round_off_paise,
            total_paise=data.total_paise,
            items=[item.model_dump() for item in data.items],
            bill_metadata=data.bill_metadata,
        )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_draft_updated",
            resource_type="session",
            resource_id=session_id,
            after_state=_redact_audit_session(updated_row),
        )

        return _build_session_response(updated_row, items)


_MAX_RECEIPT_TOTAL_PAISE = 10_000_000


def _validate_patch_payload(data: PatchDraftSessionRequest) -> set[str]:
    """Validate that a partial draft patch contains at least one non-null field."""
    changed_fields = set(data.model_fields_set) - {"expected_revision"}
    if not changed_fields:
        raise SpliqoBaseError(
            code="empty_patch",
            message="At least one field must be provided to update.",
            status_code=400,
        )
    for field_name in sorted(changed_fields):
        if getattr(data, field_name) is None:
            raise SpliqoBaseError(
                code="invalid_patch",
                message=f"Field '{field_name}' cannot be null.",
                status_code=422,
            )
    return changed_fields


def _resolve_patch_subtotal(
    session_row: dict[str, Any],
    data: PatchDraftSessionRequest,
) -> int:
    """Resolve and validate subtotal_paise for a partial draft patch."""
    if data.items is not None:
        # MONEY: integer paise sum of provided line items must match subtotal if given.
        items_sum = sum(item.price_paise for item in data.items)
        if data.subtotal_paise is not None and data.subtotal_paise != items_sum:
            raise ReconciliationError("Sum of line items must equal subtotal_paise.")
        return items_sum

    stored_subtotal = int(session_row["subtotal_paise"])
    if data.subtotal_paise is not None and data.subtotal_paise != stored_subtotal:
        raise ReconciliationError(
            "Cannot change subtotal_paise without providing items.",
        )
    return stored_subtotal


def _reconcile_patch_amounts(
    session_row: dict[str, Any],
    data: PatchDraftSessionRequest,
) -> tuple[int, int, int, int, int, int]:
    """Merge partial monetary changes with stored row values and reconcile total_paise."""
    # MONEY: pure integer paise arithmetic only.
    subtotal = _resolve_patch_subtotal(session_row, data)
    tax = int(session_row["tax_paise"]) if data.tax_paise is None else data.tax_paise
    service_charge = (
        int(session_row["service_charge_paise"])
        if data.service_charge_paise is None
        else data.service_charge_paise
    )
    discount = (
        int(session_row["discount_paise"])
        if data.discount_paise is None
        else data.discount_paise
    )
    round_off = (
        int(session_row["round_off_paise"])
        if data.round_off_paise is None
        else data.round_off_paise
    )
    total = subtotal + tax + service_charge - discount + round_off
    if total < 1 or total > _MAX_RECEIPT_TOTAL_PAISE:
        raise ReconciliationError(
            "Total bill must be between ₹0.01 and ₹1,00,000.00.",
        )
    if data.total_paise is not None and data.total_paise != total:
        raise ReconciliationError(
            "Session adjustments do not reconcile with total_paise.",
        )
    return subtotal, tax, service_charge, discount, round_off, total


async def patch_draft(
    user_id: str,
    session_id: str,
    data: PatchDraftSessionRequest,
) -> SessionResponse:
    """Partially update changed fields of a draft session with optimistic concurrency."""
    changed_fields = _validate_patch_payload(data)

    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can update draft session items.")

        if session_row["status"] != "draft":
            raise ConflictError(
                f"Cannot edit session in '{session_row['status']}' state.",
            )

        if (
            data.expected_revision is not None
            and int(session_row["revision"]) != data.expected_revision
        ):
            raise ConflictError(
                "Draft was updated elsewhere. Please reload and try again.",
                code="revision_conflict",
            )

        subtotal, tax, service_charge, discount, round_off, total = (
            _reconcile_patch_amounts(session_row, data)
        )

        updated_row, items = await sessions_repo.patch_draft_session(
            conn=conn,
            session_id=session_id,
            title=data.title,
            subtotal_paise=subtotal,
            tax_paise=tax,
            service_charge_paise=service_charge,
            discount_paise=discount,
            round_off_paise=round_off,
            total_paise=total,
            bill_metadata=data.bill_metadata,
            items=(
                [item.model_dump() for item in data.items]
                if data.items is not None
                else None
            ),
        )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_draft_updated",
            resource_type="session",
            resource_id=session_id,
            after_state={
                **_redact_audit_session(updated_row),
                "changed_fields": sorted(changed_fields),
            },
        )

        return _build_session_response(updated_row, items)


async def get_session(user_id: str, session_id: str) -> SessionResponse:
    """Fetch session details with authorization membership check."""
    async with get_db_connection() as conn:
        session_row = await sessions_repo.get_session_by_id(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        # Check membership
        participant = await sessions_repo.get_participant(conn, session_id, user_id)
        if not participant:
            raise NotFoundError("Session not found.")  # Hide existence from non-members

        items = await sessions_repo.get_session_items(conn, session_id)
        return _build_session_response(session_row, items)


async def activate_session(user_id: str, session_id: str) -> SessionResponse:
    """Host action to activate a draft session after verifying items."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can activate the session.")

        if session_row["status"] != "draft":
            raise ConflictError(
                f"Cannot activate session in '{session_row['status']}' state.",
            )

        # Check reconciliation before activation (Section 4.2)
        items = await sessions_repo.get_session_items(conn, session_id)
        if sum(item["price_paise"] for item in items) != session_row["subtotal_paise"]:
            raise ReconciliationError(
                "Line items do not reconcile with session subtotal.",
            )

        updated_session = await sessions_repo.update_session_status(
            conn, session_id, "active",
        )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_activated",
            resource_type="session",
            resource_id=session_id,
            before_state=_redact_audit_session(session_row),
            after_state=_redact_audit_session(updated_session),
        )

        return _build_session_response(updated_session, items)


async def lock_session(user_id: str, session_id: str) -> SessionResponse:
    """Host action to force lock the room and transition to reviewing phase (STANDARDS.md Section 3.3)."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can lock the room.")

        if session_row["status"] != "active":
            raise ConflictError(
                f"Cannot lock session in '{session_row['status']}' state.",
            )

        participants = await sessions_repo.list_participants(conn, session_id)
        if len(participants) < 2:
            raise ConflictError(
                "At least 2 participants are required before locking the room.",
            )

        # Forced completion on host lock: mark incomplete participants complete (Section 3.3)
        incomplete_rows = await conn.fetch(
            """
            UPDATE public.session_participants
            SET selection_completed_at = now()
            WHERE session_id = $1 AND selection_completed_at IS NULL
            RETURNING id, user_id;
            """,
            session_id,
        )

        updated_session = await sessions_repo.update_session_status(
            conn, session_id, "reviewing",
        )
        items = await sessions_repo.get_session_items(conn, session_id)

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_locked",
            resource_type="session",
            resource_id=session_id,
            before_state=_redact_audit_session(session_row),
            after_state={
                **_redact_audit_session(updated_session),
                "forced": True,
                "forced_participants": [str(r["id"]) for r in incomplete_rows],
            },
        )

        return _build_session_response(updated_session, items)


async def reopen_session(user_id: str, session_id: str) -> SessionResponse:
    """Host action to reopen the room before finalisation or when settlements have not started (STANDARDS.md Section 3.3)."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can reopen the room.")

        if session_row["status"] == "reviewing":
            # Reopen from reviewing -> active: reset participants' completion so they can edit selections
            await conn.execute(
                """
                UPDATE public.session_participants
                SET selection_completed_at = NULL
                WHERE session_id = $1;
                """,
                session_id,
            )
            updated_session = await sessions_repo.update_session_status(
                conn, session_id, "active",
            )
        elif session_row["status"] == "finalized":
            # Section 3.3: only if no non-host settlement row has left 'unpaid'
            active_settlements_count = await conn.fetchval(
                """
                SELECT count(*) FROM public.participant_settlements ps
                JOIN public.session_participants sp ON sp.id = ps.participant_id
                WHERE ps.session_id = $1
                  AND sp.role <> 'host'
                  AND ps.pay_status <> 'unpaid';
                """,
                session_id,
            )
            if active_settlements_count and active_settlements_count > 0:
                raise ConflictError(
                    "Cannot reopen session with settlements in progress.",
                )
            updated_session = await sessions_repo.update_session_status(
                conn, session_id, "reviewing",
            )
        else:
            raise ConflictError(
                f"Cannot reopen session in '{session_row['status']}' state.",
            )

        items = await sessions_repo.get_session_items(conn, session_id)

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_reopened",
            resource_type="session",
            resource_id=session_id,
            before_state=_redact_audit_session(session_row),
            after_state=_redact_audit_session(updated_session),
        )

        return _build_session_response(updated_session, items)


def _build_claims_for_action(
    action: str,
    target_item_ids: list[str],
    participants: list[dict[str, Any]],
    target_participant_id: str | None,
) -> list[tuple[str, str]]:
    """Build list of (item_id, participant_id) tuples based on resolution action."""
    if action == "assign_to_participant":
        if not target_participant_id:
            raise ConflictError(
                "target_participant_id required for assign_to_participant action.",
            )
        return [(item_id, target_participant_id) for item_id in target_item_ids]

    if action == "split_all":
        return [
            (item_id, str(p["id"])) for item_id in target_item_ids for p in participants
        ]

    if action == "host_absorb":
        host_participant = next((p for p in participants if p["role"] == "host"), None)
        if not host_participant:
            raise RuntimeError("Host participant row not found.")
        host_id = str(host_participant["id"])
        return [(item_id, host_id) for item_id in target_item_ids]

    return []


async def _get_existing_final_amounts(
    conn: Any,
    session_id: str,
) -> dict[str, int]:
    """Fetch stored settlements for an already finalized session (idempotent replay)."""
    participants = await sessions_repo.list_participants(conn, session_id)
    existing: dict[str, int] = {}
    for p in participants:
        st = await settlements_repo.get_settlement(conn, str(p["id"]))
        if st and st["final_amount_paise"] is not None:
            existing[str(p["id"])] = st["final_amount_paise"]
    return existing


async def resolve_unclaimed_items(
    user_id: str,
    session_id: str,
    data: ResolveUnclaimedRequest,
) -> dict[str, Any]:
    """Host action in reviewing phase to allocate unclaimed items."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can resolve unclaimed items.")

        if session_row["status"] != "reviewing":
            raise ConflictError(
                "Unclaimed items can only be resolved during the reviewing phase.",
            )

        items = await sessions_repo.get_session_items(conn, session_id)
        claims = await claims_repo.get_claims_by_session(conn, session_id)
        participants = await sessions_repo.list_participants(conn, session_id)

        all_unclaimed = [str(i["id"]) for i in items if not claims.get(str(i["id"]))]
        target_item_ids = [
            i for i in (data.item_ids or all_unclaimed) if i in all_unclaimed
        ]

        if not target_item_ids:
            return {"resolved_count": 0, "message": "No unclaimed items to resolve."}

        new_claims = _build_claims_for_action(
            action=data.action,
            target_item_ids=target_item_ids,
            participants=participants,
            target_participant_id=data.target_participant_id,
        )

        await claims_repo.bulk_insert_host_claims(conn, session_id, new_claims)

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action=f"unclaimed_resolved_{data.action}",
            resource_type="session",
            resource_id=session_id,
            after_state={"resolved_items": target_item_ids, "action": data.action},
        )

        return {
            "resolved_count": len(target_item_ids),
            "action": data.action,
            "resolved_item_ids": target_item_ids,
        }


async def _persist_session_payout_method(
    conn: Any,
    session_id: str,
    user_id: str,
    data: FinalizeSessionRequest,
) -> str:
    """Encrypt & persist the single payout method for the session and save to profile if new."""
    encryptor = get_envelope_encryptor()
    value = data.payout_method_value
    value_bidx = compute_blind_index(
        plaintext=value,
        key=settings.fle_blind_index_key,
    )
    # SECURITY: Session-scoped AAD prevents ciphertext transplantation across sessions.
    session_encrypted = await encryptor.encrypt(
        plaintext=value,
        associated_data=f"{session_id}:{user_id}".encode(),
    )
    await settlements_repo.upsert_session_payout_method(
        conn=conn,
        session_id=session_id,
        method_type=data.payout_method_type,
        value_encrypted=session_encrypted,
        value_bidx=value_bidx,
    )

    profile_aad = user_id.encode("utf-8")
    if data.payout_method_type == "upi_phone":
        existing_user = await users_repo.get_user_profile(conn, user_id)
        if not existing_user or existing_user.get("phone_number_bidx") != value_bidx:
            profile_encrypted = await encryptor.encrypt(
                plaintext=value,
                associated_data=profile_aad,
            )
            await users_repo.upsert_user_phone(
                conn=conn,
                user_id=user_id,
                phone_encrypted=profile_encrypted,
                phone_bidx=value_bidx,
            )
        return mask_phone_number(value)

    profile_encrypted = await encryptor.encrypt(
        plaintext=value,
        associated_data=profile_aad,
    )
    await settlements_repo.append_payout_upi_if_new(
        conn=conn,
        user_id=user_id,
        upi_encrypted=profile_encrypted,
        upi_bidx=value_bidx,
    )
    return mask_upi_id(value)


async def finalize_session(
    user_id: str,
    session_id: str,
    data: FinalizeSessionRequest,
) -> FinalizeSessionResponse:
    """Authoritative server finalization transaction (Sections 3.1, 8.7 & 11.2)."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can finalize the session.")

        if session_row["status"] == "finalized":
            existing = await _get_existing_final_amounts(conn, session_id)
            return FinalizeSessionResponse(
                session_id=session_id,
                status="finalized",
                final_amounts=existing,
            )

        if session_row["status"] != "reviewing":
            raise ConflictError(
                f"Session must be in 'reviewing' state to finalize (current: '{session_row['status']}').",
            )

        # 2. Verify all participants completed
        participants = await sessions_repo.list_participants(conn, session_id)
        incomplete = [p for p in participants if p["selection_completed_at"] is None]
        if incomplete:
            raise ConflictError(
                f"{len(incomplete)} participant(s) have not completed selection.",
            )

        # 3. Read items and claims
        session_items = await sessions_repo.get_session_items(conn, session_id)
        items_dict = {
            str(item["id"]): int(item["price_paise"]) for item in session_items
        }
        claims_dict = await claims_repo.get_claims_by_session(conn, session_id)

        # 4. Assert zero unclaimed items
        unclaimed = [i for i in items_dict if not claims_dict.get(i)]
        if unclaimed:
            raise UnresolvedItemsError(unclaimed)

        # 5. Execute authoritative pure allocation engine
        participant_ids = [str(p["id"]) for p in participants]
        final_amounts = calculate_split(
            items=items_dict,
            claims=claims_dict,
            participants=participant_ids,
            subtotal_paise=int(session_row["subtotal_paise"]),
            total_paise=int(session_row["total_paise"]),
        )

        # 6. Store final settlements
        await settlements_repo.bulk_create_settlements(conn, session_id, final_amounts)

        # 7. Host already paid restaurant -> host settlement set to 'paid' (Section 3.6)
        host_p = next(p for p in participants if p["role"] == "host")
        await settlements_repo.update_pay_status(conn, str(host_p["id"]), "paid")

        # 8. Store host's single chosen payout method (and auto-save to profile if new)
        masked_payout = await _persist_session_payout_method(
            conn=conn,
            session_id=session_id,
            user_id=user_id,
            data=data,
        )

        # 9. Advance status to 'finalized'
        await sessions_repo.update_session_status(conn, session_id, "finalized")

        # 10. Record audit trail (masked payout identifier only)
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_finalized",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "final_amounts": final_amounts,
                "payout_method_type": data.payout_method_type,
                "masked_payout_value": masked_payout,
            },
        )

        return FinalizeSessionResponse(
            session_id=session_id,
            status="finalized",
            final_amounts=final_amounts,
        )


async def cancel_session(
    user_id: str,
    session_id: str,
) -> SessionResponse:
    """Host action to cancel a draft, active, or reviewing session and revoke invites."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can cancel this session.")

        if session_row["status"] not in ("draft", "active", "reviewing"):
            raise ConflictError(
                f"Cannot cancel session in '{session_row['status']}' state.",
            )

        revoked_count = await invites_repo.revoke_active_invites(conn, session_id)
        updated_session = await sessions_repo.update_session_status(
            conn, session_id, "cancelled",
        )
        items = await sessions_repo.get_session_items(conn, session_id)

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_cancelled",
            resource_type="session",
            resource_id=session_id,
            before_state=_redact_audit_session(session_row),
            after_state={
                **_redact_audit_session(updated_session),
                "revoked_invites_count": revoked_count,
            },
        )

        return _build_session_response(updated_session, items)


async def delete_session(
    user_id: str,
    session_id: str,
) -> dict[str, str]:
    """Host action to permanently delete a draft or active session."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can delete this session.")

        if session_row["status"] not in ("draft", "active"):
            raise ConflictError("Only draft and active splits can be deleted.")

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_deleted",
            resource_type="session",
            resource_id=session_id,
            before_state=_redact_audit_session(session_row),
        )

        deleted = await sessions_repo.delete_session(conn, session_id)
        if not deleted:
            raise ConflictError("Session could not be deleted.")

        return {"status": "deleted", "session_id": session_id}
