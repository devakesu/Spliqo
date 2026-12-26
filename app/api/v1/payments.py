"""FastAPI router for payments, settlement, and UPI intents."""

import uuid
from typing import Annotated

from fastapi import APIRouter, Depends, Header, Request, status

from app.core.config import settings
from app.core.infra.limiter import limiter
from app.core.security.auth import get_current_user_id
from app.schemas.payments import (
    ConfirmPaymentRequest,
    PaymentIntentResponse,
    PayoutProfileResponse,
    PayoutProfileUpsertRequest,
    SettlementResponse,
    UpdatePayPreferenceRequest,
)
from app.services import payments_service

router = APIRouter(tags=["Payments & Settlement"])


def _client_ip(request: Request) -> str | None:
    return request.client.host if request.client else None


def _trace_id(request: Request) -> str | None:
    req_id = getattr(request.state, "request_id", None)
    return str(req_id) if req_id else None


@router.get(
    "/payout-profile",
    response_model=PayoutProfileResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_profile)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def get_payout_profile(
    request: Request,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> PayoutProfileResponse:
    """Fetch the authenticated user's payout phone number and up to 5 UPI IDs."""
    _ = request
    return await payments_service.get_my_payout_profile(user_id=user_id)


@router.put(
    "/payout-profile",
    response_model=PayoutProfileResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_profile)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def upsert_payout_profile(
    request: Request,
    data: PayoutProfileUpsertRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> PayoutProfileResponse:
    """Save the authenticated user's FLE-encrypted UPI mobile number and 1..5 UPI IDs."""
    return await payments_service.save_payout_profile(
        user_id=user_id,
        data=data,
        ip_address=_client_ip(request),
        trace_id=_trace_id(request),
    )


@router.get(
    "/sessions/{session_id}/payment-intent", response_model=PaymentIntentResponse,
)
@limiter.limit(settings.rate_limit_payments)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def get_payment_intent(
    request: Request,
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> PaymentIntentResponse:
    """Fetch host's decrypted payout UPI IDs & mobile number for a finalized session."""
    _ = request
    return await payments_service.get_payment_intent(
        user_id=user_id,
        session_id=str(session_id),
    )


@router.patch(
    "/sessions/{session_id}/payment-preference", response_model=SettlementResponse,
)
@limiter.limit(settings.rate_limit_payments)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def update_payment_preference(
    request: Request,
    session_id: uuid.UUID,
    data: UpdatePayPreferenceRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SettlementResponse:
    """Participant sets their payment preference (pay_to_host, pay_restaurant, pay_later)."""
    _ = request
    return await payments_service.update_payment_preference(
        user_id=user_id,
        session_id=str(session_id),
        preference=data.preference,
    )


@router.post(
    "/sessions/{session_id}/payment-pending", response_model=SettlementResponse,
)
@limiter.limit(settings.rate_limit_payments)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def mark_payment_pending(
    request: Request,
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> SettlementResponse:
    """Participant marks 'I have paid' for host confirmation."""
    _ = request
    return await payments_service.mark_payment_pending(
        user_id=user_id,
        session_id=str(session_id),
        idempotency_key=idempotency_key,
    )


@router.post(
    "/sessions/{session_id}/payment-confirm", response_model=SettlementResponse,
)
@limiter.limit(settings.rate_limit_payments)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def confirm_payment(
    request: Request,
    session_id: uuid.UUID,
    data: ConfirmPaymentRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> SettlementResponse:
    """Host confirms or rejects participant payment."""
    _ = request
    return await payments_service.confirm_payment(
        user_id=user_id,
        session_id=str(session_id),
        target_participant_id=str(data.target_participant_id),
        action=data.action,
        idempotency_key=idempotency_key,
    )
