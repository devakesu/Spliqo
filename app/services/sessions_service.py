"""Service for session lifecycle, draft activation, host resolution, and finalization."""

import json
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
    UnresolvedItemsError,
)
from app.core.infra.logging import capture_invariant_violation
from app.core.security.fle import compute_blind_index, get_envelope_encryptor
from app.domain.allocation import calculate_split
from app.domain.debt_simplifier import simplify_debts
from app.integrations.gemini import ReceiptUploadPart, parse_receipt_documents
from app.integrations.gemini_travel import (
    TicketFingerprint,
    parse_travel_documents,
)
from app.repositories import (
    audit_repo,
    claims_repo,
    events_repo,
    idempotency_repo,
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
    ParseReceiptResponse,
    ParseTravelTicketsResponse,
    PatchDraftSessionRequest,
    ResolveUnclaimedRequest,
    RideDetailsResponse,
    RideStopResponse,
    SessionResponse,
    TicketFingerprintResponse,
    TravelDuplicateWarningResponse,
    UpdateDraftSessionRequest,
    UpdateTicketAssignmentsRequest,
    UpdateTicketAssignmentsResponse,
)
from app.services._sessions_parsing import (
    map_parsed_travel_ticket as _map_parsed_travel_ticket,
)
from app.services._sessions_ride_validation import (
    enforce_ride_patch_guard as _enforce_ride_patch_guard,
)
from app.services._sessions_ride_validation import (
    validate_item_kinds_for_category as _validate_item_kinds_for_category,
)
from app.services._sessions_ride_validation import (
    validate_travel_ride_payload as _validate_travel_ride_payload,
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


def _build_ride_details_response(
    raw_ride: dict[str, Any] | None,
) -> RideDetailsResponse | None:
    if not raw_ride:
        return None
    stops = [
        RideStopResponse(
            id=str(s["id"]) if s.get("id") is not None else None,
            stop_order=int(s["stop_order"]),
            label=str(s["label"]),
            latitude_e6=s.get("latitude_e6"),
            longitude_e6=s.get("longitude_e6"),
            distance_from_prev_meters=s.get("distance_from_prev_meters"),
            distance_source=s.get("distance_source"),
        )
        for s in raw_ride.get("stops", [])
    ]
    return RideDetailsResponse(
        vehicle_type=str(raw_ride["vehicle_type"]),
        distance_mode=str(raw_ride["distance_mode"]),
        base_fare_paise=int(raw_ride["base_fare_paise"]),
        fuel_paise=int(raw_ride["fuel_paise"]),
        tolls_paise=int(raw_ride["tolls_paise"]),
        other_charges_paise=int(raw_ride["other_charges_paise"]),
        stops=stops,
    )


def _build_session_response(
    session_row: dict[str, Any],
    items: list[dict[str, Any]],
    ride_details: dict[str, Any] | None = None,
) -> SessionResponse:
    """Map DB session row and bill items into a typed SessionResponse DTO."""
    return SessionResponse(
        id=str(session_row["id"]),
        host_id=str(session_row["host_id"]),
        title=session_row["title"],
        category=str(session_row.get("category") or "food"),
        template_id=(
            str(session_row["template_id"])
            if session_row.get("template_id") is not None
            else None
        ),
        cycle_key=(
            str(session_row["cycle_key"])
            if session_row.get("cycle_key") is not None
            else None
        ),
        event_id=(
            str(session_row["event_id"])
            if session_row.get("event_id") is not None
            else None
        ),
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
        ride_details=_build_ride_details_response(ride_details),
    )


async def _load_ride_details_if_needed(
    conn: Any,
    session_row: dict[str, Any],
) -> dict[str, Any] | None:
    if str(session_row.get("category") or "food") != "travel_ride":
        return None
    return await sessions_repo.get_ride_details_with_stops(
        conn,
        str(session_row["id"]),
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
    category: str = "food",
    event_id: str | None = None,
) -> ParseReceiptResponse:
    """Parse receipt image(s) or PDF via Gemini Vision and persist a draft session."""
    import uuid as _uuid

    resolved_category = "other_purchase" if category == "other_purchase" else "food"
    parsed_event_id = _uuid.UUID(event_id) if event_id else None
    if parsed_event_id is not None and not settings.enable_events_feature:
        # DEFERRED: Events & Group Trips is gated off (Coming Soon).
        raise FeatureDisabledError(message="Events & Group Trips is coming soon.")
    result = await parse_receipt_documents(documents)
    parsed_data = result.parsed

    draft_request = CreateDraftSessionRequest(
        title=result.session_title or parsed_data.merchant_name,
        category=resolved_category,
        event_id=parsed_event_id,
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


async def _ensure_open_event_for_session_mutation(
    conn: Any,
    session_id: str,
    *,
    error_message: str,
) -> str | None:
    """Lock parent event (if linked) BEFORE session to preserve global lock order."""
    peek = await sessions_repo.get_session_by_id(conn, session_id)
    if not peek:
        raise NotFoundError("Session not found.")
    event_id = str(peek["event_id"]) if peek.get("event_id") else None
    if event_id is not None:
        event_row = await events_repo.lock_event_for_share(conn, event_id)
        if event_row and event_row["status"] != "open":
            raise ConflictError(error_message)
    return event_id


async def _validate_draft_event_link(
    conn: Any,
    *,
    user_id: str,
    category: str,
    event_id_str: str | None,
) -> None:
    if event_id_str is None:
        return
    if not settings.enable_events_feature:
        # DEFERRED: Events & Group Trips is gated off (Coming Soon).
        raise FeatureDisabledError(message="Events & Group Trips is coming soon.")
    if category == "subscription":
        raise SpliqoBaseError(
            code="invalid_category_operation",
            message="Subscriptions cannot be linked to an event.",
            status_code=422,
        )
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
    existing_sessions = await events_repo.list_sessions_for_events(conn, [event_id_str])
    if len(existing_sessions) >= 50:
        raise ConflictError("This event has reached the maximum of 50 expenses.")


async def create_draft(
    user_id: str,
    data: CreateDraftSessionRequest,
    *,
    idempotency_key: str | None = None,
) -> SessionResponse:
    """Create a new draft session and line items."""
    key = idempotency_repo.validate_idempotency_key(idempotency_key)
    endpoint = "POST:/v1/sessions/draft"
    req_hash = idempotency_repo.compute_request_hash(data.model_dump(mode="json"))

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

    ride_payload = _validate_travel_ride_payload(
        category=data.category,
        ride_details=data.ride_details,
        items=data.items,
        subtotal_paise=data.subtotal_paise,
        service_charge_paise=data.service_charge_paise,
        tax_paise=data.tax_paise,
        discount_paise=data.discount_paise,
        round_off_paise=data.round_off_paise,
        total_paise=data.total_paise,
        require_ride_details=True,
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
                return SessionResponse.model_validate(replay["response_body"])

        event_id_str = str(data.event_id) if data.event_id is not None else None
        await _validate_draft_event_link(
            conn,
            user_id=user_id,
            category=data.category,
            event_id_str=event_id_str,
        )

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
            event_id=event_id_str,
        )

        saved_ride: dict[str, Any] | None = None
        if ride_payload is not None:
            saved_ride = await sessions_repo.upsert_ride_details_with_stops(
                conn,
                str(session_row["id"]),
                ride_payload,
            )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_draft_created",
            resource_type="session",
            resource_id=str(session_row["id"]),
            after_state=_redact_audit_session(session_row),
        )

        response = _build_session_response(session_row, items, ride_details=saved_ride)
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
            ("draft", "active")
            if category
            in ("travel_transit", "travel_ride", "other_ticket", "other_purchase")
            else ("draft",)
        )
        if session_row["status"] not in allowed_statuses:
            raise ConflictError(
                f"Cannot edit session in '{session_row['status']}' state.",
            )

        _validate_item_kinds_for_category(category, data.items)
        ride_payload = _validate_travel_ride_payload(
            category=category,
            ride_details=data.ride_details,
            items=data.items,
            subtotal_paise=data.subtotal_paise,
            service_charge_paise=data.service_charge_paise,
            tax_paise=data.tax_paise,
            discount_paise=data.discount_paise,
            round_off_paise=data.round_off_paise,
            total_paise=data.total_paise,
            require_ride_details=True,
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

        saved_ride: dict[str, Any] | None = None
        if ride_payload is not None:
            saved_ride = await sessions_repo.upsert_ride_details_with_stops(
                conn,
                session_id,
                ride_payload,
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

        return _build_session_response(updated_row, items, ride_details=saved_ride)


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
            ("draft", "active")
            if category
            in ("travel_transit", "travel_ride", "other_ticket", "other_purchase")
            else ("draft",)
        )
        if session_row["status"] not in allowed_statuses:
            raise ConflictError(
                f"Cannot edit session in '{session_row['status']}' state.",
            )

        _enforce_ride_patch_guard(category, changed_fields, data.ride_details)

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
        ride_payload = _validate_travel_ride_payload(
            category=category,
            ride_details=data.ride_details,
            items=data.items,
            subtotal_paise=subtotal,
            service_charge_paise=service_charge,
            tax_paise=tax,
            discount_paise=discount,
            round_off_paise=round_off,
            total_paise=total,
            require_ride_details=False,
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

        if category == "travel_transit" and data.items is not None:
            await sync_shared_fee_claims(conn, session_id)

        saved_ride: dict[str, Any] | None = None
        if ride_payload is not None:
            saved_ride = await sessions_repo.upsert_ride_details_with_stops(
                conn,
                session_id,
                ride_payload,
            )
        else:
            saved_ride = await _load_ride_details_if_needed(conn, updated_row)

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

        return _build_session_response(updated_row, items, ride_details=saved_ride)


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
        ride_details = await _load_ride_details_if_needed(conn, session_row)
        return _build_session_response(session_row, items, ride_details=ride_details)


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
            conn,
            session_id,
            "active",
        )

        # C4: Seed default Full Ride 'self' claims for authenticated riders added in draft.
        if str(updated_session.get("category") or "food") == "travel_ride":
            await _seed_default_ride_self_claims(conn, session_id, items)

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="session_activated",
            resource_type="session",
            resource_id=session_id,
            before_state=_redact_audit_session(session_row),
            after_state=_redact_audit_session(updated_session),
        )

        ride_details = await _load_ride_details_if_needed(conn, updated_session)
        return _build_session_response(
            updated_session,
            items,
            ride_details=ride_details,
        )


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
            conn,
            session_id,
            "reviewing",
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

        ride_details = await _load_ride_details_if_needed(conn, updated_session)
        return _build_session_response(
            updated_session,
            items,
            ride_details=ride_details,
        )


async def reopen_session(user_id: str, session_id: str) -> SessionResponse:
    """Host action to reopen the room before finalisation or when settlements have not started (STANDARDS.md Section 3.3)."""
    async with get_db_connection() as conn, conn.transaction():
        await _ensure_open_event_for_session_mutation(
            conn,
            session_id,
            error_message="Cannot reopen an expense while its event is settling or settled.",
        )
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
                conn,
                session_id,
                "active",
            )
        elif session_row["status"] == "finalized":
            # Section 3.3: only if no non-host payable settlement row has left 'unpaid'
            active_settlements_count = (
                await settlements_repo.count_non_host_active_settlements(
                    conn,
                    session_id,
                )
            )
            if active_settlements_count > 0:
                raise ConflictError(
                    "Cannot reopen session with settlements in progress.",
                )
            active_transfers_count = (
                await sessions_repo.count_non_unpaid_session_transfers(
                    conn,
                    session_id,
                )
            )
            if active_transfers_count > 0:
                raise ConflictError(
                    "Cannot reopen session with transfers in progress.",
                )
            await sessions_repo.delete_session_transfers(conn, session_id)
            await settlements_repo.delete_session_settlements(conn, session_id)
            await settlements_repo.delete_session_payout_method(conn, session_id)
            updated_session = await sessions_repo.update_session_status(
                conn,
                session_id,
                "reviewing",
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

        ride_details = await _load_ride_details_if_needed(conn, updated_session)
        return _build_session_response(
            updated_session,
            items,
            ride_details=ride_details,
        )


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


async def _seed_default_ride_self_claims(
    conn: Any,
    session_id: str,
    items: list[dict[str, Any]],
) -> None:
    """Attach default Full Ride 'self' claims for draft-added Spliqo riders upon activation."""
    leg_ids = [str(i["id"]) for i in items if str(i.get("item_kind")) == "leg"]
    if not leg_ids:
        return
    participants = await sessions_repo.list_participants(conn, session_id)
    claims_by_item = await claims_repo.get_claims_by_session(conn, session_id)
    claimed_pids = {pid for pids in claims_by_item.values() for pid in pids}
    claims_to_insert: list[tuple[str, str]] = []
    for p in participants:
        pid = str(p["id"])
        if (
            p.get("user_id") is None
            or p.get("selection_completed_at") is not None
            or pid in claimed_pids
        ):
            continue
        for leg_id in leg_ids:
            claims_to_insert.append((leg_id, pid))
    if claims_to_insert:
        await claims_repo.bulk_insert_claims(
            conn,
            session_id,
            claims_to_insert,
            source="self",
        )


async def sync_shared_fee_claims(
    conn: Any,
    session_id: str,
) -> None:
    """Recompute shared_fee claims across all current non-fee ticket holders."""
    items = await sessions_repo.get_session_items(conn, session_id)
    participants = await sessions_repo.list_participants(conn, session_id)
    await _sync_shared_fee_claims(conn, session_id, items, participants)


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
        valid_pids = {str(p["id"]) for p in participants}

        target_pid_str = (
            str(data.target_participant_id)
            if data.target_participant_id is not None
            else None
        )
        if data.action == "assign_to_participant" and (
            target_pid_str is None or target_pid_str not in valid_pids
        ):
            raise NotFoundError("Target participant not found in this session.")

        all_unclaimed = [str(i["id"]) for i in items if not claims.get(str(i["id"]))]
        requested_ids = (
            [str(i) for i in data.item_ids]
            if data.item_ids is not None
            else all_unclaimed
        )
        target_item_ids = [i for i in requested_ids if i in all_unclaimed]

        if not target_item_ids:
            return {"resolved_count": 0, "message": "No unclaimed items to resolve."}

        new_claims = _build_claims_for_action(
            action=data.action,
            target_item_ids=target_item_ids,
            participants=participants,
            target_participant_id=target_pid_str,
        )

        await claims_repo.bulk_insert_host_claims(conn, session_id, new_claims)

        if str(session_row.get("category") or "food") in (
            "travel_transit",
            "other_ticket",
        ):
            await _sync_shared_fee_claims(conn, session_id, items, participants)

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
    shared_fee_item_ids: set[str],
    valid_participant_ids: set[str],
) -> None:
    """Validate that every assigned item and participant belongs to the session."""
    for entry in data.assignments:
        item_id = str(entry.item_id)
        if item_id in shared_fee_item_ids:
            raise SpliqoBaseError(
                code="invalid_item_kind",
                message="Shared fee items are synced automatically and cannot be assigned manually.",
                status_code=422,
            )
        if item_id not in valid_item_ids:
            raise NotFoundError("One or more items do not belong to this session.")
        for pid in entry.participant_ids:
            if str(pid) not in valid_participant_ids:
                raise NotFoundError(
                    "One or more participants do not belong to this session.",
                )
    for pid in data.locked_participant_ids:
        if str(pid) not in valid_participant_ids:
            raise NotFoundError(
                "One or more participants do not belong to this session.",
            )


async def _sync_shared_fee_claims(
    conn: Any,
    session_id: str,
    items: list[dict[str, Any]],
    participants: list[dict[str, Any]],
) -> None:
    """Assign shared_fee items equally across ticket holders (never F&B addon-only guests)."""
    fee_item_ids = [
        str(i["id"]) for i in items if str(i.get("item_kind")) == "shared_fee"
    ]
    if not fee_item_ids:
        return
    claims = await claims_repo.get_claims_by_session(conn, session_id)
    has_event_tickets = any(str(i.get("item_kind")) == "event_ticket" for i in items)
    eligible_ids = (
        {str(i["id"]) for i in items if str(i.get("item_kind")) == "event_ticket"}
        if has_event_tickets
        else {str(i["id"]) for i in items if str(i.get("item_kind")) != "shared_fee"}
    )
    holders = sorted(
        {
            pid
            for item_id, pids in claims.items()
            if item_id in eligible_ids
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
        category = str(session_row.get("category") or "food")
        if category not in (
            "travel_transit",
            "travel_ride",
            "other_ticket",
            "other_purchase",
        ):
            raise SpliqoBaseError(
                code="invalid_category_operation",
                message="Direct host assignments are only available for travel and others sessions.",
                status_code=422,
            )
        if session_row["status"] not in ("draft", "active", "reviewing"):
            raise ConflictError(
                f"Cannot update assignments in '{session_row['status']}' state.",
            )

        items = await sessions_repo.get_session_items(conn, session_id)
        participants = await sessions_repo.list_participants(conn, session_id)
        shared_fee_ids = {
            str(i["id"]) for i in items if str(i.get("item_kind")) == "shared_fee"
        }
        _validate_assignment_targets(
            data,
            valid_item_ids={str(i["id"]) for i in items},
            shared_fee_item_ids=shared_fee_ids,
            valid_participant_ids={str(p["id"]) for p in participants},
        )

        for entry in data.assignments:
            await claims_repo.replace_item_claims_host(
                conn,
                session_id,
                str(entry.item_id),
                [str(pid) for pid in entry.participant_ids],
            )

        if data.locked_participant_ids:
            await claims_repo.promote_participant_claims_to_host(
                conn,
                session_id,
                [str(pid) for pid in data.locked_participant_ids],
            )

        if data.sync_shared_fees and category in ("travel_transit", "other_ticket"):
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
    if data.payout_method_type is None or data.payout_method_value is None:
        raise SpliqoBaseError(
            code="payout_method_required",
            message="Please select a payout UPI method before finalizing.",
            status_code=422,
        )
    encryptor = get_envelope_encryptor()
    value = data.payout_method_value
    method_type = data.payout_method_type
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
        method_type=method_type,
        value_encrypted=session_encrypted,
        value_bidx=value_bidx,
    )

    profile_aad = user_id.encode("utf-8")
    if method_type == "upi_phone":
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


async def _compute_and_store_final_settlements(
    conn: Any,
    session_id: str,
    session_row: dict[str, Any],
) -> dict[str, int]:
    """Validate completion/claims, resync transit shared fees, and persist settlements."""
    participants = await sessions_repo.list_participants(conn, session_id)
    incomplete = [p for p in participants if p["selection_completed_at"] is None]
    if incomplete:
        raise ConflictError(
            f"{len(incomplete)} participant(s) have not completed selection.",
        )

    session_items = await sessions_repo.get_session_items(conn, session_id)
    if str(session_row.get("category") or "food") in (
        "travel_transit",
        "other_ticket",
    ):
        await _sync_shared_fee_claims(conn, session_id, session_items, participants)

    items_dict = {str(item["id"]): int(item["price_paise"]) for item in session_items}
    claims_dict = await claims_repo.get_claims_by_session(conn, session_id)
    unclaimed = [i for i in items_dict if not claims_dict.get(i)]
    if unclaimed:
        raise UnresolvedItemsError(unclaimed)

    try:
        final_amounts = calculate_split(
            items=items_dict,
            claims=claims_dict,
            participants=[str(p["id"]) for p in participants],
            subtotal_paise=int(session_row["subtotal_paise"]),
            total_paise=int(session_row["total_paise"]),
        )
    except (AssertionError, RuntimeError) as exc:
        capture_invariant_violation(
            "finalize_session",
            session_id=session_id,
            details={
                "error": str(exc),
                "subtotal_paise": int(session_row["subtotal_paise"]),
                "total_paise": int(session_row["total_paise"]),
                "participant_count": len(participants),
                "item_count": len(items_dict),
            },
        )
        raise SpliqoBaseError(
            message="Request could not be processed.",
            code="internal_error",
            status_code=500,
        ) from exc
    host_p = next(p for p in participants if p["role"] == "host")
    auto_paid_ids = {
        str(host_p["id"]),
        *(pid for pid, amt in final_amounts.items() if amt == 0),
    }
    await settlements_repo.bulk_create_settlements(
        conn,
        session_id,
        final_amounts,
        auto_paid_participant_ids=auto_paid_ids,
    )
    return final_amounts


async def _maybe_create_multi_payer_transfers(
    conn: Any,
    *,
    session_id: str,
    session_row: dict[str, Any],
    final_amounts: dict[str, int],
) -> None:
    """Validate optional session_payers and emit simplified transfers for standalone sessions."""
    payers = await sessions_repo.list_session_payers(conn, session_id)
    positive_payers = [p for p in payers if int(p["paid_paise"]) > 0]
    if not positive_payers:
        return
    paid_sum = sum(int(p["paid_paise"]) for p in positive_payers)
    if paid_sum != int(session_row["total_paise"]):
        raise ReconciliationError(
            "Checkout payer amounts must equal the session total before finalizing.",
        )
    if session_row.get("event_id") is not None:
        return
    participants = await sessions_repo.list_participants(conn, session_id)
    host_p = next(p for p in participants if p["role"] == "host")
    if len(positive_payers) == 1 and str(positive_payers[0]["participant_id"]) == str(
        host_p["id"],
    ):
        return
    by_pid = {str(p["id"]): p for p in participants}
    paid_map = {str(p["id"]): 0 for p in participants}
    for pr in positive_payers:
        pid = str(pr["participant_id"])
        paid_map[pid] = paid_map.get(pid, 0) + int(pr["paid_paise"])
    net_map = {pid: paid_map[pid] - int(final_amounts.get(pid, 0)) for pid in by_pid}
    transfers = simplify_debts(net_map)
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
    await sessions_repo.replace_session_transfers(conn, session_id, rows)


async def _finalize_session_tx(
    conn: Any,
    user_id: str,
    session_id: str,
    data: FinalizeSessionRequest,
) -> FinalizeSessionResponse:
    # Global lock order: events -> sessions (STANDARDS.md §8.7)
    peek_event_id = await _ensure_open_event_for_session_mutation(
        conn,
        session_id,
        error_message="Cannot finalize an expense while its event is no longer open.",
    )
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

    is_event_linked = session_row.get("event_id") is not None
    if not is_event_linked and (
        data.payout_method_type is None or data.payout_method_value is None
    ):
        raise SpliqoBaseError(
            code="payout_method_required",
            message="Please select a payout UPI method before finalizing.",
            status_code=422,
        )

    final_amounts = await _compute_and_store_final_settlements(
        conn,
        session_id,
        session_row,
    )
    if is_event_linked and peek_event_id is not None:
        from app.services.events_service import ensure_session_participants_in_event

        event_parts = await sessions_repo.list_participants(conn, session_id)
        await ensure_session_participants_in_event(conn, peek_event_id, event_parts)
    await _maybe_create_multi_payer_transfers(
        conn,
        session_id=session_id,
        session_row=session_row,
        final_amounts=final_amounts,
    )
    masked_payout = (
        None
        if is_event_linked
        else await _persist_session_payout_method(
            conn=conn,
            session_id=session_id,
            user_id=user_id,
            data=data,
        )
    )
    await sessions_repo.update_session_status(conn, session_id, "finalized")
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
            "event_id": peek_event_id,
        },
    )
    return FinalizeSessionResponse(
        session_id=session_id,
        status="finalized",
        final_amounts=final_amounts,
    )


async def finalize_session(
    user_id: str,
    session_id: str,
    data: FinalizeSessionRequest,
    *,
    idempotency_key: str | None = None,
) -> FinalizeSessionResponse:
    """Authoritative server finalization transaction (Sections 3.1, 8.7 & 11.2)."""
    key = idempotency_repo.validate_idempotency_key(idempotency_key)
    endpoint = f"POST:/v1/sessions/{session_id}/finalize"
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
                return FinalizeSessionResponse.model_validate(replay["response_body"])

        response = await _finalize_session_tx(conn, user_id, session_id, data)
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
            conn,
            session_id,
            "cancelled",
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

        ride_details = await _load_ride_details_if_needed(conn, updated_session)
        return _build_session_response(
            updated_session,
            items,
            ride_details=ride_details,
        )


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
