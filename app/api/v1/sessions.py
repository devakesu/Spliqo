"""FastAPI router for session management and lifecycle."""

from typing import Annotated, Any

from fastapi import APIRouter, Depends, File, Form, Request, UploadFile, status

from app.core.config import settings
from app.core.errors import SpliqoBaseError
from app.core.infra.limiter import limiter
from app.core.security.auth import get_current_user_id
from app.integrations.gemini import ReceiptUploadPart
from app.schemas.sessions import (
    CreateDraftSessionRequest,
    FinalizeSessionRequest,
    FinalizeSessionResponse,
    ParseReceiptResponse,
    PatchDraftSessionRequest,
    ResolveUnclaimedRequest,
    SessionResponse,
    UpdateDraftSessionRequest,
)
from app.services import sessions_service

router = APIRouter(prefix="/sessions", tags=["Sessions"])


@router.post(
    "/parse", response_model=ParseReceiptResponse, status_code=status.HTTP_201_CREATED,
)
@limiter.limit(settings.rate_limit_parse)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def parse_receipt_session(
    request: Request,
    user_id: Annotated[str, Depends(get_current_user_id)],
    file: Annotated[UploadFile | None, File()] = None,
    files: Annotated[list[UploadFile] | None, File()] = None,
    host_display_name: Annotated[str, Form()] = "Host",
) -> ParseReceiptResponse:
    """Upload and parse receipt image(s) or PDF using Gemini Vision and save a draft."""
    _ = request
    uploads: list[UploadFile] = []
    if files:
        uploads.extend(files)
    elif file is not None:
        uploads.append(file)
    if not uploads:
        raise SpliqoBaseError(
            code="missing_file",
            message="At least one receipt image or PDF is required.",
            status_code=400,
        )

    documents: list[ReceiptUploadPart] = []
    for upload in uploads:
        data = await upload.read()
        content_type = (
            (upload.content_type or "image/jpeg").split(";")[0].strip().lower()
        )
        documents.append(ReceiptUploadPart(data=data, content_type=content_type))

    return await sessions_service.parse_and_create_draft(
        user_id=user_id,
        documents=documents,
        host_display_name=host_display_name,
    )


@router.post(
    "/draft", response_model=SessionResponse, status_code=status.HTTP_201_CREATED,
)
async def create_draft_session(
    data: CreateDraftSessionRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Create a new draft session and items."""
    return await sessions_service.create_draft(user_id=user_id, data=data)


@router.put("/{session_id}/draft", response_model=SessionResponse)
async def update_draft_session(
    session_id: str,
    data: UpdateDraftSessionRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Update line items and adjustments in an existing draft session before activation."""
    return await sessions_service.update_draft(
        user_id=user_id, session_id=session_id, data=data,
    )


@router.patch("/{session_id}/draft", response_model=SessionResponse)
async def patch_draft_session(
    session_id: str,
    data: PatchDraftSessionRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Partially update changed fields of a draft session with optimistic concurrency."""
    return await sessions_service.patch_draft(
        user_id=user_id, session_id=session_id, data=data,
    )


@router.get("/{session_id}", response_model=SessionResponse)
async def get_session(
    session_id: str,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Fetch session details for authorized members."""
    return await sessions_service.get_session(user_id=user_id, session_id=session_id)


@router.post("/{session_id}/activate", response_model=SessionResponse)
async def activate_session(
    session_id: str,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Host action to activate a draft session."""
    return await sessions_service.activate_session(
        user_id=user_id, session_id=session_id,
    )


@router.post("/{session_id}/lock", response_model=SessionResponse)
async def lock_session(
    session_id: str,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Host action to force lock the room and transition to reviewing phase."""
    return await sessions_service.lock_session(user_id=user_id, session_id=session_id)


@router.post("/{session_id}/reopen", response_model=SessionResponse)
async def reopen_session(
    session_id: str,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Host action to reopen the room before finalisation or when settlements have not started."""
    return await sessions_service.reopen_session(user_id=user_id, session_id=session_id)


@router.post("/{session_id}/resolve-unclaimed")
async def resolve_unclaimed(
    session_id: str,
    data: ResolveUnclaimedRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> dict[str, Any]:
    """Host action to bulk resolve unclaimed items during reviewing."""
    return await sessions_service.resolve_unclaimed_items(
        user_id=user_id,
        session_id=session_id,
        data=data,
    )


@router.post("/{session_id}/finalize", response_model=FinalizeSessionResponse)
async def finalize_session(
    session_id: str,
    data: FinalizeSessionRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> FinalizeSessionResponse:
    """Host action to authoritatively finalize a session with one payout method."""
    return await sessions_service.finalize_session(
        user_id=user_id, session_id=session_id, data=data,
    )


@router.post("/{session_id}/cancel", response_model=SessionResponse)
async def cancel_session(
    session_id: str,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SessionResponse:
    """Host action to cancel a draft, active, or reviewing session."""
    return await sessions_service.cancel_session(
        user_id=user_id, session_id=session_id,
    )


@router.delete("/{session_id}")
async def delete_session(
    session_id: str,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> dict[str, str]:
    """Host action to permanently delete a draft or active session."""
    return await sessions_service.delete_session(
        user_id=user_id, session_id=session_id,
    )
