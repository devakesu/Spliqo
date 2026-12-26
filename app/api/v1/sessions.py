"""FastAPI router for session management and lifecycle."""

import json
import uuid
from typing import Annotated, Any

from fastapi import APIRouter, Depends, File, Form, Header, Request, UploadFile, status
from pydantic import ValidationError

from app.core.config import settings
from app.core.errors import SpliqoBaseError
from app.core.infra.limiter import limiter
from app.core.security.auth import get_current_user_id
from app.integrations.gemini import (
    MAX_RECEIPT_BYTES,
    MAX_RECEIPT_PAGES,
    MAX_TOTAL_UPLOAD_BYTES,
    ReceiptUploadPart,
)
from app.schemas.sessions import (
    CreateDraftSessionRequest,
    CreateQuickSplitRequest,
    CreateQuickSplitResponse,
    ExistingTicketFingerprint,
    FinalizeSessionRequest,
    FinalizeSessionResponse,
    ParseEventTicketResponse,
    ParseReceiptResponse,
    ParseTravelTicketsResponse,
    PatchDraftSessionRequest,
    ResolveUnclaimedRequest,
    SessionPayerResponse,
    SessionResponse,
    SessionTransferConfirmRequest,
    SessionTransferPaymentIntentResponse,
    SessionTransferResponse,
    UpdateDraftSessionRequest,
    UpdateSessionPayersRequest,
    UpdateTicketAssignmentsRequest,
    UpdateTicketAssignmentsResponse,
)
from app.services import sessions_others_service, sessions_service

router = APIRouter(prefix="/sessions", tags=["Sessions"])


async def _read_bounded_uploads(
    file: UploadFile | None,
    files: list[UploadFile] | None,
    *,
    missing_message: str,
) -> list[ReceiptUploadPart]:
    """Read multipart uploads with strict page-count and byte-size caps before parsing."""
    uploads: list[UploadFile] = []
    if files:
        uploads.extend(files)
    elif file is not None:
        uploads.append(file)
    if not uploads:
        raise SpliqoBaseError(
            code="missing_file",
            message=missing_message,
            status_code=400,
        )
    if len(uploads) > MAX_RECEIPT_PAGES:
        raise SpliqoBaseError(
            code="invalid_page_count",
            message=f"Upload between 1 and {MAX_RECEIPT_PAGES} receipt pages.",
            status_code=400,
        )

    documents: list[ReceiptUploadPart] = []
    total_read = 0
    for upload in uploads:
        data = await upload.read(MAX_RECEIPT_BYTES + 1)
        if len(data) > MAX_RECEIPT_BYTES:
            raise SpliqoBaseError(
                code="file_too_large",
                message="Receipt upload size exceeds limit.",
                status_code=400,
            )
        total_read += len(data)
        if total_read > MAX_TOTAL_UPLOAD_BYTES:
            raise SpliqoBaseError(
                code="file_too_large",
                message="Combined receipt upload size exceeds limit.",
                status_code=400,
            )
        content_type = (
            (upload.content_type or "image/jpeg").split(";")[0].strip().lower()
        )
        documents.append(ReceiptUploadPart(data=data, content_type=content_type))
    return documents


@router.post(
    "/parse",
    response_model=ParseReceiptResponse,
    status_code=status.HTTP_201_CREATED,
)
@limiter.limit(settings.rate_limit_parse)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def parse_receipt_session(
    request: Request,
    user_id: Annotated[str, Depends(get_current_user_id)],
    file: Annotated[UploadFile | None, File()] = None,
    files: Annotated[list[UploadFile] | None, File()] = None,
    host_display_name: Annotated[str, Form()] = "Host",
    category: Annotated[str, Form()] = "food",
    event_id: Annotated[str | None, Form()] = None,
) -> ParseReceiptResponse:
    """Upload and parse receipt image(s) or PDF using Gemini Vision and save a draft."""
    _ = request
    documents = await _read_bounded_uploads(
        file,
        files,
        missing_message="At least one receipt image or PDF is required.",
    )
    return await sessions_service.parse_and_create_draft(
        user_id=user_id,
        documents=documents,
        host_display_name=host_display_name,
        category=category,
        event_id=event_id,
    )


def _parse_existing_fingerprints_form(
    raw: str | None,
) -> list[ExistingTicketFingerprint]:
    if not raw or not raw.strip():
        return []
    try:
        decoded: Any = json.loads(raw)
        if not isinstance(decoded, list) or len(decoded) > 50:  # pyright: ignore[reportUnknownArgumentType]
            raise ValueError(
                "existing_fingerprints must be a list of at most 50 items.",
            )
        return [ExistingTicketFingerprint.model_validate(item) for item in decoded]  # pyright: ignore[reportUnknownVariableType]
    except (json.JSONDecodeError, ValidationError, ValueError) as exc:
        raise SpliqoBaseError(
            code="invalid_fingerprints",
            message="Invalid existing_fingerprints payload.",
            status_code=400,
        ) from exc


@router.post(
    "/parse-travel",
    response_model=ParseTravelTicketsResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_parse)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def parse_travel_tickets(
    request: Request,
    user_id: Annotated[str, Depends(get_current_user_id)],
    file: Annotated[UploadFile | None, File()] = None,
    files: Annotated[list[UploadFile] | None, File()] = None,
    existing_fingerprints: Annotated[str | None, Form()] = None,
) -> ParseTravelTicketsResponse:
    """Upload and parse Bus / Metro / Train ticket image(s) or PDF with duplicate checks."""
    _ = request
    documents = await _read_bounded_uploads(
        file,
        files,
        missing_message="At least one ticket image or PDF is required.",
    )
    parsed_fps = _parse_existing_fingerprints_form(existing_fingerprints)
    return await sessions_service.parse_travel_tickets(
        user_id=user_id,
        documents=documents,
        existing_fingerprints=parsed_fps,
    )


@router.put(
    "/{session_id}/assignments",
    response_model=UpdateTicketAssignmentsResponse,
    status_code=status.HTTP_200_OK,
)
async def update_ticket_assignments(
    session_id: uuid.UUID,
    data: UpdateTicketAssignmentsRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> UpdateTicketAssignmentsResponse:
    """Host action to assign travel tickets and optionally sync shared fee claims."""
    return await sessions_service.update_ticket_assignments(
        user_id=user_id,
        session_id=str(session_id),
        data=data,
    )


@router.post(
    "/draft",
    response_model=SessionResponse,
    status_code=status.HTTP_201_CREATED,
)
@limiter.limit(settings.rate_limit_mutations)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def create_draft_session(
    request: Request,
    data: CreateDraftSessionRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> SessionResponse:
    """Create a new draft session and items."""
    _ = request
    return await sessions_service.create_draft(
        user_id=user_id,
        data=data,
        idempotency_key=idempotency_key,
    )


@router.put("/{session_id}/draft", response_model=SessionResponse)
async def update_draft_session(
    session_id: uuid.UUID,
    data: UpdateDraftSessionRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Update line items and adjustments in an existing draft session before activation."""
    return await sessions_service.update_draft(
        user_id=user_id,
        session_id=str(session_id),
        data=data,
    )


@router.patch("/{session_id}/draft", response_model=SessionResponse)
async def patch_draft_session(
    session_id: uuid.UUID,
    data: PatchDraftSessionRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Partially update changed fields of a draft session with optimistic concurrency."""
    return await sessions_service.patch_draft(
        user_id=user_id,
        session_id=str(session_id),
        data=data,
    )


@router.get("/{session_id}", response_model=SessionResponse)
async def get_session(
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Fetch session details for authorized members."""
    return await sessions_service.get_session(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.post("/{session_id}/activate", response_model=SessionResponse)
async def activate_session(
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Host action to activate a draft session."""
    return await sessions_service.activate_session(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.post("/{session_id}/lock", response_model=SessionResponse)
async def lock_session(
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Host action to force lock the room and transition to reviewing phase."""
    return await sessions_service.lock_session(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.post("/{session_id}/reopen", response_model=SessionResponse)
async def reopen_session(
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Host action to reopen the room before finalisation or when settlements have not started."""
    return await sessions_service.reopen_session(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.post("/{session_id}/resolve-unclaimed")
async def resolve_unclaimed(
    session_id: uuid.UUID,
    data: ResolveUnclaimedRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> dict[str, Any]:
    """Host action to bulk resolve unclaimed items during reviewing."""
    return await sessions_service.resolve_unclaimed_items(
        user_id=user_id,
        session_id=str(session_id),
        data=data,
    )


@router.post("/{session_id}/finalize", response_model=FinalizeSessionResponse)
@limiter.limit(settings.rate_limit_mutations)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def finalize_session(
    request: Request,
    session_id: uuid.UUID,
    data: FinalizeSessionRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> FinalizeSessionResponse:
    """Host action to authoritatively finalize a session with one payout method."""
    _ = request
    return await sessions_service.finalize_session(
        user_id=user_id,
        session_id=str(session_id),
        data=data,
        idempotency_key=idempotency_key,
    )


@router.post("/{session_id}/cancel", response_model=SessionResponse)
async def cancel_session(
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Host action to cancel a draft, active, or reviewing session."""
    return await sessions_service.cancel_session(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.delete("/{session_id}")
async def delete_session(
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> dict[str, str]:
    """Host action to permanently delete a draft or active session."""
    return await sessions_service.delete_session(
        user_id=user_id,
        session_id=str(session_id),
    )


# ---------------------------------------------------------------------------
# Phase 4: Casual Purchases (Quick Split), Event Tickets OCR & Split Payers
# ---------------------------------------------------------------------------


@router.post(
    "/parse-event-ticket",
    response_model=ParseEventTicketResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_parse)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def parse_event_ticket(
    request: Request,
    user_id: Annotated[str, Depends(get_current_user_id)],
    file: Annotated[UploadFile | None, File()] = None,
    files: Annotated[list[UploadFile] | None, File()] = None,
    existing_fingerprints: Annotated[str | None, Form()] = None,
) -> ParseEventTicketResponse:
    """Upload and parse movie, concert, sports, or fest booking receipts."""
    _ = request
    documents = await _read_bounded_uploads(
        file,
        files,
        missing_message="At least one booking image or PDF is required.",
    )
    parsed_fps = _parse_existing_fingerprints_form(existing_fingerprints)
    return await sessions_others_service.parse_event_tickets(
        user_id=user_id,
        documents=documents,
        existing_fingerprints=parsed_fps,
    )


@router.post(
    "/quick-split",
    response_model=CreateQuickSplitResponse,
    status_code=status.HTTP_201_CREATED,
)
@limiter.limit(settings.rate_limit_mutations)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def create_quick_split(
    request: Request,
    data: CreateQuickSplitRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> CreateQuickSplitResponse:
    """Atomically create and finalize a Casual Purchase Quick Split."""
    _ = request
    return await sessions_others_service.create_and_finalize_quick_split(
        user_id=user_id,
        data=data,
        idempotency_key=idempotency_key,
    )


@router.get("/{session_id}/payers", response_model=list[SessionPayerResponse])
async def list_session_payers(
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> list[SessionPayerResponse]:
    return await sessions_others_service.list_session_payers(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.put("/{session_id}/payers", response_model=list[SessionPayerResponse])
async def upsert_session_payers(
    session_id: uuid.UUID,
    data: UpdateSessionPayersRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> list[SessionPayerResponse]:
    return await sessions_others_service.upsert_session_payers(
        user_id=user_id,
        session_id=str(session_id),
        data=data,
    )


@router.get("/{session_id}/transfers", response_model=list[SessionTransferResponse])
async def list_session_transfers(
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> list[SessionTransferResponse]:
    return await sessions_others_service.list_session_transfers(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.get(
    "/{session_id}/transfers/{transfer_id}/payment-intent",
    response_model=SessionTransferPaymentIntentResponse,
)
@limiter.limit(settings.rate_limit_payments)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def get_session_transfer_payment_intent(
    request: Request,
    session_id: uuid.UUID,
    transfer_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionTransferPaymentIntentResponse:
    _ = request
    return await sessions_others_service.get_session_transfer_payment_intent(
        user_id=user_id,
        session_id=str(session_id),
        transfer_id=str(transfer_id),
    )


@router.post(
    "/{session_id}/transfers/{transfer_id}/mark-paid",
    response_model=SessionTransferResponse,
)
@limiter.limit(settings.rate_limit_payments)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def mark_session_transfer_paid(
    request: Request,
    session_id: uuid.UUID,
    transfer_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionTransferResponse:
    _ = request
    return await sessions_others_service.mark_session_transfer_paid(
        user_id=user_id,
        session_id=str(session_id),
        transfer_id=str(transfer_id),
    )


@router.post(
    "/{session_id}/transfers/{transfer_id}/confirm",
    response_model=SessionTransferResponse,
)
@limiter.limit(settings.rate_limit_payments)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def confirm_session_transfer(
    request: Request,
    session_id: uuid.UUID,
    transfer_id: uuid.UUID,
    data: SessionTransferConfirmRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionTransferResponse:
    _ = request
    return await sessions_others_service.confirm_session_transfer(
        user_id=user_id,
        session_id=str(session_id),
        transfer_id=str(transfer_id),
        action=data.action,
    )
