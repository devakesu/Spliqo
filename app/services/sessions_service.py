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
from app.integrations.gemini_travel import (
    ParsedTravelTicketData,
    TicketFingerprint,
    parse_travel_documents,
)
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
    ExistingTicketFingerprint,
    FinalizeSessionRequest,
    FinalizeSessionResponse,
    ParsedGroupItemResponse,
    ParsedTravelPassengerResponse,
    ParsedTravelTicketResponse,
    ParseReceiptResponse,
    ParseTravelTicketsResponse,
    PatchDraftSessionRequest,
    ResolveUnclaimedRequest,
    SessionResponse,
    TicketFingerprintResponse,
    TravelDuplicateWarningResponse,
    UpdateDraftSessionRequest,
    UpdateTicketAssignmentsRequest,
    UpdateTicketAssignmentsResponse,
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
        category=str(session_row.get("category") or "food"),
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


def _normalize_ticket_metadata(ticket: ParsedTravelTicketData) -> dict[str, str]:
    meta: dict[str, str] = {}
    seen: set[str] = set()
    for entry in ticket.bill_metadata:
        lk = entry.key.lower()
        if lk in seen or len(meta) >= 30:
            continue
        seen.add(lk)
        meta[entry.key] = entry.value
    return meta


def _map_parsed_travel_ticket(
    ticket: ParsedTravelTicketData,
) -> ParsedTravelTicketResponse:
    return ParsedTravelTicketResponse(
        operator_name=ticket.operator_name,
        transit_mode=ticket.transit_mode,
        boarding=ticket.boarding,
        destination=ticket.destination,
        route_summary=ticket.route_summary,
        ticket_type=ticket.ticket_type,
        pnr_or_ref=ticket.pnr_or_ref,
        journey_date=ticket.journey_date,
        passengers=[
            ParsedTravelPassengerResponse(
                name=p.name,
                fare_paise=p.fare_paise,
                boarding=p.boarding or ticket.boarding,
                destination=p.destination or ticket.destination,
                seat_or_class=p.seat_or_class,
                booking_status=p.booking_status,
                ticket_ref=p.ticket_ref,
            )
            for p in ticket.passengers
        ],
        flat_fees_paise=ticket.flat_fees_paise,
        pg_charges_paise=ticket.pg_charges_paise,
        gst_paise=ticket.gst_paise,
        discount_paise=ticket.discount_paise,
        round_off_paise=ticket.round_off_paise,
        total_paise=ticket.total_paise,
        bill_metadata=_normalize_ticket_metadata(ticket),
    )


async def parse_travel_tickets(
    user_id: str,
    documents: list[ReceiptUploadPart],
    existing_fingerprints: list[ExistingTicketFingerprint],
) -> ParseTravelTicketsResponse:
    """Parse Bus / Metro / Train ticket uploads with duplicate detection."""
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
    result = await parse_travel_documents(
        parts=documents,
        existing_fingerprints=fps,
    )

    # SECURITY: Audit counts & flags only; never log ticket text, passenger names, or images.
    async with get_db_connection() as conn:
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="travel_ticket_parsed",
            resource_type="user",
            resource_id=user_id,
            after_state={
                "model_id": result.model_id,
                "prompt_version": result.prompt_version,
                "file_count": len(documents),
                "ticket_count": len(result.tickets),
                "duplicate_warning_count": len(result.duplicate_warnings),
                "flags": result.flags,
            },
        )

    return ParseTravelTicketsResponse(
        tickets=[_map_parsed_travel_ticket(t) for t in result.tickets],
        image_fingerprints=[
            TicketFingerprintResponse(
                image_sha256=fp.image_sha256,
                image_dhash=fp.image_dhash,
            )
            for fp in result.image_fingerprints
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
        flags=result.flags,
        needs_review=True,
        model_id=result.model_id,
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


def _validate_item_kinds_for_category(
    category: str,
    items: list[CreateDraftItemSchema],
) -> None:
    """Enforce strict separation between food and travel_transit bill items."""
    if category == "food":
        if any(item.item_kind != "standard" for item in items):
            raise SpliqoBaseError(
                code="invalid_item_kind_for_category",
                message="Food splits can only contain standard bill items.",
                status_code=422,
            )
    elif category == "travel_transit" and any(
        item.item_kind not in ("ticket", "shared_fee") for item in items
    ):
        raise SpliqoBaseError(
            code="invalid_item_kind_for_category",
            message="Travel splits can only contain ticket and shared_fee items.",
            status_code=422,
        )


async def create_draft(
    user_id: str,
    data: CreateDraftSessionRequest,
) -> SessionResponse:
    """Create a new draft session and line items."""
    _validate_item_kinds_for_category(data.category, data.items)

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
            category=data.category,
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

        category = str(session_row.get("category") or "food")
        allowed_statuses = (
            ("draft", "active") if category == "travel_transit" else ("draft",)
        )
        if session_row["status"] not in allowed_statuses:
            raise ConflictError(
                f"Cannot edit session in '{session_row['status']}' state.",
            )

        _validate_item_kinds_for_category(category, data.items)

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

        # Keep shared_fee claims aligned when flat convenience fees are added/updated
        # without disturbing existing ticket claims.
        if category == "travel_transit" and any(
            str(i.get("item_kind")) == "shared_fee" for i in items
        ):
            participants = await sessions_repo.list_participants(conn, session_id)
            await _sync_shared_fee_claims(conn, session_id, items, participants)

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

        category = str(session_row.get("category") or "food")
        allowed_statuses = (
            ("draft", "active") if category == "travel_transit" else ("draft",)
        )
        if session_row["status"] not in allowed_statuses:
            raise ConflictError(
                f"Cannot edit session in '{session_row['status']}' state.",
            )

        if data.items is not None:
            _validate_item_kinds_for_category(category, data.items)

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
            # Reopen from reviewing -> active: reset authenticated participants only
            # so named placeholders remain complete and never block auto-advance.
            await conn.execute(
                """
                UPDATE public.session_participants
                SET selection_completed_at = NULL
                WHERE session_id = $1
                  AND user_id IS NOT NULL;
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


def _validate_assignment_targets(
    data: UpdateTicketAssignmentsRequest,
    valid_item_ids: set[str],
    valid_participant_ids: set[str],
) -> None:
    """Validate that every assigned item and participant belongs to the session."""
    for entry in data.assignments:
        if entry.item_id not in valid_item_ids:
            raise NotFoundError("One or more items do not belong to this session.")
        for pid in entry.participant_ids:
            if pid not in valid_participant_ids:
                raise NotFoundError(
                    "One or more participants do not belong to this session.",
                )


async def _sync_shared_fee_claims(
    conn: Any,
    session_id: str,
    items: list[dict[str, Any]],
    participants: list[dict[str, Any]],
) -> None:
    """Assign shared_fee items equally across all active ticket holders (or all members)."""
    fee_item_ids = [
        str(i["id"]) for i in items if str(i.get("item_kind")) == "shared_fee"
    ]
    if not fee_item_ids:
        return
    claims = await claims_repo.get_claims_by_session(conn, session_id)
    non_fee_ids = {
        str(i["id"]) for i in items if str(i.get("item_kind")) != "shared_fee"
    }
    holders = sorted(
        {
            pid
            for item_id, pids in claims.items()
            if item_id in non_fee_ids
            for pid in pids
        },
    )
    target_ids = holders or [str(p["id"]) for p in participants]
    for fee_id in fee_item_ids:
        await claims_repo.replace_item_claims_host(conn, session_id, fee_id, target_ids)


async def update_ticket_assignments(
    user_id: str,
    session_id: str,
    data: UpdateTicketAssignmentsRequest,
) -> UpdateTicketAssignmentsResponse:
    """Host action to assign travel tickets (draft, active, or reviewing) and sync shared fees."""
    async with get_db_connection() as conn, conn.transaction():
        # Global lock order: sessions -> session_participants -> item_claims (Section 8.7)
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")
        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can update ticket assignments.")
        if session_row["status"] not in ("draft", "active", "reviewing"):
            raise ConflictError(
                f"Cannot update assignments in '{session_row['status']}' state.",
            )

        items = await sessions_repo.get_session_items(conn, session_id)
        participants = await sessions_repo.list_participants(conn, session_id)
        _validate_assignment_targets(
            data,
            valid_item_ids={str(i["id"]) for i in items},
            valid_participant_ids={str(p["id"]) for p in participants},
        )

        for entry in data.assignments:
            await claims_repo.replace_item_claims_host(
                conn, session_id, entry.item_id, entry.participant_ids,
            )

        if data.sync_shared_fees:
            await _sync_shared_fee_claims(conn, session_id, items, participants)

        all_claims = await claims_repo.get_claims_by_session(conn, session_id)
        assigned_count = sum(1 for i in items if all_claims.get(str(i["id"])))
        total_claims = sum(len(v) for v in all_claims.values())

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="ticket_assignments_updated",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "updated_item_count": len(data.assignments),
                "assigned_item_count": assigned_count,
                "sync_shared_fees": data.sync_shared_fees,
            },
        )

        return UpdateTicketAssignmentsResponse(
            session_id=session_id,
            assigned_item_count=assigned_count,
            total_claim_count=total_claims,
        )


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
