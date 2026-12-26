"""FastAPI router for session invites, joining, leaving, and participant removal."""

import uuid
from typing import Annotated

from fastapi import APIRouter, Depends, Request, status

from app.core.config import settings
from app.core.infra.limiter import limiter
from app.core.security.auth import get_current_user_id
from app.schemas.participants import (
    CreateInviteRequest,
    CreateInviteResponse,
    CreatePlaceholdersRequest,
    CreatePlaceholdersResponse,
    InvitePreviewRequest,
    InvitePreviewResponse,
    JoinSessionRequest,
    LeaveSessionResponse,
    ParticipantResponse,
    RemoveParticipantResponse,
    RevokeInvitesResponse,
)
from app.services import participants_service

router = APIRouter(prefix="/sessions", tags=["Participants"])


@router.post(
    "/{session_id}/invites",
    response_model=CreateInviteResponse,
    status_code=status.HTTP_201_CREATED,
)
@limiter.limit(settings.rate_limit_invites)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def create_invite(
    request: Request,
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
    data: CreateInviteRequest | None = None,
) -> CreateInviteResponse:
    """Host action to generate a 256-bit invite token (optionally revoking previous)."""
    _ = request
    revoke_previous = data.revoke_previous if data is not None else False
    return await participants_service.create_invite(
        user_id=user_id,
        session_id=str(session_id),
        revoke_previous=revoke_previous,
        request_data=data,
    )


@router.post(
    "/{session_id}/participants/placeholders",
    response_model=CreatePlaceholdersResponse,
    status_code=status.HTTP_201_CREATED,
)
@limiter.limit(settings.rate_limit_mutations)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def create_placeholder_participants(
    request: Request,
    session_id: uuid.UUID,
    data: CreatePlaceholdersRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> CreatePlaceholdersResponse:
    """Host action to add named placeholder participants (display name only)."""
    _ = request
    return await participants_service.create_placeholders(
        user_id=user_id,
        session_id=str(session_id),
        items=data.participants,
    )


@router.post(
    "/{session_id}/invites/revoke",
    response_model=RevokeInvitesResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_invites)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def revoke_invites(
    request: Request,
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> RevokeInvitesResponse:
    """Host action to revoke all active invite tokens for a session."""
    _ = request
    return await participants_service.revoke_invites(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.post(
    "/invites/preview",
    response_model=InvitePreviewResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_join)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def preview_invite(
    request: Request,
    data: InvitePreviewRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> InvitePreviewResponse:
    """Validate an invite token and return the session name without joining."""
    _ = request
    # SECURITY: POST body keeps the invite token out of URLs and access logs.
    return await participants_service.preview_invite(
        user_id=user_id,
        invite_token=data.invite_token,
    )


@router.post(
    "/join", response_model=ParticipantResponse, status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_join)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def join_session(
    request: Request,
    data: JoinSessionRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> ParticipantResponse:
    """Participant action to join an active session using a 256-bit invite token."""
    _ = request
    return await participants_service.join_session(
        user_id=user_id,
        invite_token=data.invite_token,
        display_name=data.display_name,
    )


@router.post(
    "/{session_id}/accept",
    response_model=ParticipantResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_mutations)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def accept_invitation(
    request: Request,
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> ParticipantResponse:
    """Participant action to accept a host-added split invitation."""
    _ = request
    return await participants_service.accept_invitation(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.post(
    "/{session_id}/leave",
    response_model=LeaveSessionResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_mutations)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def leave_session(
    request: Request,
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> LeaveSessionResponse:
    """Non-host participant action to leave an active session."""
    _ = request
    return await participants_service.leave_session(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.delete(
    "/{session_id}/participants/{participant_id}",
    response_model=RemoveParticipantResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_mutations)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def remove_participant(
    request: Request,
    session_id: uuid.UUID,
    participant_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> RemoveParticipantResponse:
    """Host action to remove a non-host participant from an active session."""
    _ = request
    return await participants_service.remove_participant(
        user_id=user_id,
        session_id=str(session_id),
        target_participant_id=str(participant_id),
    )
