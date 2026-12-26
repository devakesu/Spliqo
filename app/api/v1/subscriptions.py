"""FastAPI router for Phase 3 Subscriptions (Fixed & Variable Recurring)."""

import uuid
from typing import Annotated, Any

from fastapi import APIRouter, Depends, File, Header, Request, UploadFile, status

from app.core.config import settings
from app.core.infra.limiter import limiter
from app.core.security.auth import get_current_user_id, verify_cron_secret
from app.integrations.gemini import (
    MAX_RECEIPT_BYTES,
    MAX_RECEIPT_PAGES,
    ReceiptUploadPart,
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
    CronProcessSubscriptionsRequest,
    CronProcessSubscriptionsResponse,
    EndTemplateResponse,
    FinalizeVariableCycleRequest,
    JoinTemplateRequest,
    JoinTemplateResponse,
    OverdueSummaryResponse,
    OverrideCyclePayerRequest,
    OverrideCyclePayerResponse,
    ParseUtilityBillResponse,
    PreviewTemplateInviteRequest,
    PreviewTemplateInviteResponse,
    RevokeTemplateInvitesResponse,
    SubscriptionsHubResponse,
    TemplateDetailResponse,
    UpdateTemplateRequest,
)
from app.services import subscriptions_service

router = APIRouter(prefix="/subscriptions", tags=["Subscriptions"])
internal_cron_router = APIRouter(prefix="/internal/cron", tags=["Internal Cron"])


@router.get(
    "/hub",
    response_model=SubscriptionsHubResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def get_subscriptions_hub(
    request: Request,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> SubscriptionsHubResponse:
    """List templates, overdue bundles, host pending confirmations, and draft bills."""
    _ = request
    return await subscriptions_service.list_subscriptions_hub(user_id=user_id)


@router.post(
    "/templates",
    response_model=TemplateDetailResponse,
    status_code=status.HTTP_201_CREATED,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def create_subscription_template(
    request: Request,
    data: CreateTemplateRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> TemplateDetailResponse:
    """Create a Fixed or Variable recurring subscription template."""
    _ = request
    return await subscriptions_service.create_template(
        user_id=user_id,
        data=data,
        idempotency_key=idempotency_key,
    )


@router.get(
    "/templates/{template_id}",
    response_model=TemplateDetailResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def get_subscription_template(
    request: Request,
    template_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> TemplateDetailResponse:
    """Fetch one recurring template, its members, and spawned cycle ledger."""
    _ = request
    return await subscriptions_service.get_template_detail(
        user_id=user_id,
        template_id=str(template_id),
    )


@router.patch(
    "/templates/{template_id}",
    response_model=TemplateDetailResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def update_subscription_template(
    request: Request,
    template_id: uuid.UUID,
    data: UpdateTemplateRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> TemplateDetailResponse:
    """Update template settings or members (soft-deactivating removed members)."""
    _ = request
    return await subscriptions_service.update_template(
        user_id=user_id,
        template_id=str(template_id),
        data=data,
    )


@router.post(
    "/templates/{template_id}/run-now",
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def run_subscription_cycle_now(
    request: Request,
    template_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> dict[str, Any]:
    """Host manually triggers the template's next scheduled cycle."""
    _ = request
    return await subscriptions_service.run_cycle_now(
        user_id=user_id,
        template_id=str(template_id),
        idempotency_key=idempotency_key,
    )


@router.delete(
    "/templates/{template_id}",
    status_code=status.HTTP_204_NO_CONTENT,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def delete_subscription_draft(
    request: Request,
    template_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> None:
    """Host deletes an unpublished subscription draft."""
    _ = request
    await subscriptions_service.delete_draft_template(
        user_id=user_id,
        template_id=str(template_id),
    )


@router.post(
    "/templates/{template_id}/end",
    response_model=EndTemplateResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def end_subscription_template(
    request: Request,
    template_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> EndTemplateResponse:
    """Host permanently ends a subscription while keeping past cycles and unpaid balances."""
    _ = request
    return await subscriptions_service.end_template(
        user_id=user_id,
        template_id=str(template_id),
    )


@router.post(
    "/templates/{template_id}/invites",
    response_model=CreateTemplateInviteResponse,
    status_code=status.HTTP_201_CREATED,
)
@limiter.limit(settings.rate_limit_invites)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def create_subscription_invite(
    request: Request,
    template_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
    data: CreateTemplateInviteRequest | None = None,
) -> CreateTemplateInviteResponse:
    """Host generates a 256-bit invite token for QR / link joining."""
    _ = request
    return await subscriptions_service.create_template_invite(
        user_id=user_id,
        template_id=str(template_id),
        data=data,
    )


@router.post(
    "/templates/{template_id}/invites/revoke",
    response_model=RevokeTemplateInvitesResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_invites)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def revoke_subscription_invites(
    request: Request,
    template_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> RevokeTemplateInvitesResponse:
    """Host revokes all active invite tokens for a subscription template."""
    _ = request
    return await subscriptions_service.revoke_template_invites(
        user_id=user_id,
        template_id=str(template_id),
    )


@router.post(
    "/invites/preview",
    response_model=PreviewTemplateInviteResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_join)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def preview_subscription_invite(
    request: Request,
    data: PreviewTemplateInviteRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> PreviewTemplateInviteResponse:
    """Validate a subscription invite token and return plan summary without joining."""
    _ = request
    # SECURITY: POST body keeps the invite token out of URLs and access logs.
    return await subscriptions_service.preview_template_invite(
        user_id=user_id,
        invite_token=data.invite_token,
    )


@router.post(
    "/join",
    response_model=JoinTemplateResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_join)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def join_subscription(
    request: Request,
    data: JoinTemplateRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> JoinTemplateResponse:
    """Authenticated user joins a recurring subscription template via invite token."""
    _ = request
    return await subscriptions_service.join_template_via_invite(
        user_id=user_id,
        data=data,
    )


@router.post(
    "/cycles/{session_id}/parse-bill",
    response_model=ParseUtilityBillResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_parse)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def parse_utility_bill(
    request: Request,
    session_id: uuid.UUID,
    user_id: Annotated[str, Depends(get_current_user_id)],
    files: Annotated[list[UploadFile], File(...)],
) -> ParseUtilityBillResponse:
    """Upload utility bill photo(s)/PDF for Gemini extraction on a variable draft cycle."""
    _ = request
    docs: list[ReceiptUploadPart] = []
    for upload in files[:MAX_RECEIPT_PAGES]:
        content = await upload.read(MAX_RECEIPT_BYTES + 1)
        docs.append(
            ReceiptUploadPart(
                data=content,
                content_type=upload.content_type or "application/octet-stream",
            ),
        )
    return await subscriptions_service.parse_utility_bill_for_cycle(
        user_id=user_id,
        session_id=str(session_id),
        documents=docs,
    )


@router.post(
    "/cycles/{session_id}/finalize-variable",
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def finalize_variable_cycle(
    request: Request,
    session_id: uuid.UUID,
    data: FinalizeVariableCycleRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> dict[str, Any]:
    """Host enters bill total + optional weight overrides and flips draft -> finalized."""
    _ = request
    return await subscriptions_service.finalize_variable_cycle(
        user_id=user_id,
        session_id=str(session_id),
        data=data,
        idempotency_key=idempotency_key,
    )


@router.post(
    "/cycles/{session_id}/override-payer",
    response_model=OverrideCyclePayerResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def override_cycle_payer(
    request: Request,
    session_id: uuid.UUID,
    data: OverrideCyclePayerRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> OverrideCyclePayerResponse:
    """Override the payer/host for one spawned cycle without altering the template."""
    _ = request
    return await subscriptions_service.override_cycle_payer(
        user_id=user_id,
        session_id=str(session_id),
        data=data,
    )


@router.get(
    "/overdue",
    response_model=OverdueSummaryResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def get_overdue_summary(
    request: Request,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> OverdueSummaryResponse:
    """Fetch combined overdue bundles owed by caller and pending host confirmations."""
    _ = request
    return await subscriptions_service.get_overdue_summary(user_id=user_id)


@router.post(
    "/overdue/payment-intent",
    response_model=CombinedPaymentIntentResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def get_combined_payment_intent(
    request: Request,
    data: CombinedPaymentIntentRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> CombinedPaymentIntentResponse:
    """Build combined host payout details for a multi-month overdue bundle."""
    _ = request
    return await subscriptions_service.get_combined_payment_intent(
        user_id=user_id,
        data=data,
    )


@router.post(
    "/overdue/mark-pending",
    response_model=CombinedPaymentActionResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def mark_combined_payments_pending(
    request: Request,
    data: CombinedMarkPendingRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> CombinedPaymentActionResponse:
    """Participant marks a batch of overdue cycles as paid (pending host confirmation)."""
    _ = request
    return await subscriptions_service.mark_combined_payments_pending(
        user_id=user_id,
        data=data,
        idempotency_key=idempotency_key,
    )


@router.post(
    "/overdue/confirm",
    response_model=CombinedPaymentActionResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_subscriptions)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def confirm_combined_payments(
    request: Request,
    data: CombinedConfirmPaymentRequest,
    user_id: Annotated[str, Depends(get_current_user_id)],
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key")] = None,
) -> CombinedPaymentActionResponse:
    """Host confirms or rejects a batch of pending subscription settlements."""
    _ = request
    return await subscriptions_service.confirm_combined_payments(
        user_id=user_id,
        data=data,
        idempotency_key=idempotency_key,
    )


@internal_cron_router.post(
    "/process-subscriptions",
    response_model=CronProcessSubscriptionsResponse,
    status_code=status.HTTP_200_OK,
    dependencies=[Depends(verify_cron_secret)],
)
async def process_subscriptions_cron(
    data: CronProcessSubscriptionsRequest | None = None,
) -> CronProcessSubscriptionsResponse:
    """Daily pg_cron entrypoint (03:30 UTC / 09:00 IST) to spawn due cycles & nudges."""
    return await subscriptions_service.process_subscriptions_cron(
        as_of_date=data.as_of_date if data else None,
    )
