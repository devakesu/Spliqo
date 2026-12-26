"""FastAPI router for Phase 4 Multi-Expense Events & Debt Simplification.

DEFERRED: Events & Group Trips is marked Coming Soon and gated via
require_events_feature_enabled.
"""

import uuid
from typing import Annotated

from fastapi import APIRouter, Depends, Header, Query, status

from app.core.security.auth import get_current_user_id
from app.schemas.events import (
    AddEventMembersRequest,
    AttachSessionRequest,
    CreateEventRequest,
    EventDetailResponse,
    EventInvitePreviewResponse,
    EventInviteResponse,
    EventPaymentIntentResponse,
    EventSettlementConfirmRequest,
    EventSettlementResponse,
    EventsHubResponse,
    JoinEventRequest,
    JoinEventResponse,
    SettleEventResponse,
    UpdateEventRequest,
)
from app.services import events_service

router = APIRouter(
    prefix="/events",
    tags=["Events"],
    dependencies=[Depends(events_service.require_events_feature_enabled)],
)


@router.get("", response_model=EventsHubResponse)
async def get_events_hub(
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventsHubResponse:
    return await events_service.get_events_hub(user_id)


@router.post(
    "",
    response_model=EventDetailResponse,
    status_code=status.HTTP_201_CREATED,
)
async def create_event(
    data: CreateEventRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> EventDetailResponse:
    return await events_service.create_event(
        user_id=user_id,
        data=data,
        idempotency_key=idempotency_key,
    )


@router.get("/invites/preview", response_model=EventInvitePreviewResponse)
async def preview_event_invite(
    token: Annotated[str, Query(min_length=16, max_length=128)],
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventInvitePreviewResponse:
    return await events_service.preview_event_invite(user_id=user_id, token=token)


@router.post("/join", response_model=JoinEventResponse)
async def join_event(
    data: JoinEventRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> JoinEventResponse:
    return await events_service.join_event_via_invite(user_id=user_id, data=data)


@router.get("/{event_id}", response_model=EventDetailResponse)
async def get_event_detail(
    event_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventDetailResponse:
    return await events_service.get_event_detail(
        user_id=user_id,
        event_id=str(event_id),
    )


@router.patch("/{event_id}", response_model=EventDetailResponse)
async def update_event(
    event_id: uuid.UUID,
    data: UpdateEventRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventDetailResponse:
    return await events_service.update_event(
        user_id=user_id,
        event_id=str(event_id),
        data=data,
    )


@router.delete("/{event_id}")
async def cancel_event(
    event_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> dict[str, str]:
    return await events_service.cancel_event(user_id=user_id, event_id=str(event_id))


@router.post("/{event_id}/members", response_model=EventDetailResponse)
async def add_event_members(
    event_id: uuid.UUID,
    data: AddEventMembersRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventDetailResponse:
    return await events_service.add_event_members(
        user_id=user_id,
        event_id=str(event_id),
        data=data,
    )


@router.delete("/{event_id}/members/{member_id}", response_model=EventDetailResponse)
async def remove_event_member(
    event_id: uuid.UUID,
    member_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventDetailResponse:
    return await events_service.remove_event_member(
        user_id=user_id,
        event_id=str(event_id),
        member_id=str(member_id),
    )


@router.post("/{event_id}/invites", response_model=EventInviteResponse)
async def create_event_invite(
    event_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventInviteResponse:
    return await events_service.create_event_invite(
        user_id=user_id,
        event_id=str(event_id),
    )


@router.post("/{event_id}/sessions", response_model=EventDetailResponse)
async def attach_session(
    event_id: uuid.UUID,
    data: AttachSessionRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventDetailResponse:
    return await events_service.attach_session_to_event(
        user_id=user_id,
        event_id=str(event_id),
        data=data,
    )


@router.delete("/{event_id}/sessions/{session_id}", response_model=EventDetailResponse)
async def detach_session(
    event_id: uuid.UUID,
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventDetailResponse:
    return await events_service.detach_session_from_event(
        user_id=user_id,
        event_id=str(event_id),
        session_id=str(session_id),
    )


@router.post("/{event_id}/settle", response_model=SettleEventResponse)
async def settle_event(
    event_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> SettleEventResponse:
    return await events_service.settle_event(
        user_id=user_id,
        event_id=str(event_id),
        idempotency_key=idempotency_key,
    )


@router.post("/{event_id}/reopen", response_model=EventDetailResponse)
async def reopen_event(
    event_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventDetailResponse:
    return await events_service.reopen_event(user_id=user_id, event_id=str(event_id))


@router.get(
    "/{event_id}/settlements/{settlement_id}/payment-intent",
    response_model=EventPaymentIntentResponse,
)
async def get_event_settlement_payment_intent(
    event_id: uuid.UUID,
    settlement_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventPaymentIntentResponse:
    return await events_service.get_event_settlement_payment_intent(
        user_id=user_id,
        event_id=str(event_id),
        settlement_id=str(settlement_id),
    )


@router.post(
    "/{event_id}/settlements/{settlement_id}/mark-paid",
    response_model=EventSettlementResponse,
)
async def mark_event_settlement_paid(
    event_id: uuid.UUID,
    settlement_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventSettlementResponse:
    return await events_service.mark_event_settlement_paid(
        user_id=user_id,
        event_id=str(event_id),
        settlement_id=str(settlement_id),
    )


@router.post(
    "/{event_id}/settlements/{settlement_id}/confirm",
    response_model=EventSettlementResponse,
)
async def confirm_event_settlement(
    event_id: uuid.UUID,
    settlement_id: uuid.UUID,
    data: EventSettlementConfirmRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EventSettlementResponse:
    return await events_service.confirm_event_settlement(
        user_id=user_id,
        event_id=str(event_id),
        settlement_id=str(settlement_id),
        action=data.action,
    )
