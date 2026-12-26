"""FastAPI router for the unified Activity tab overview and history ledger."""

from typing import Annotated

from fastapi import APIRouter, Depends, Query, Request, status

from app.core.config import settings
from app.core.infra.limiter import limiter
from app.core.security.auth import get_current_user_id
from app.schemas.activity import (
    ActivityFilterCategory,
    ActivityFilterStatus,
    ActivityHistoryResponse,
    ActivityOverviewResponse,
)
from app.services import activity_service

router = APIRouter(prefix="/activity", tags=["Activity"])


@router.get(
    "/overview",
    response_model=ActivityOverviewResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_activity)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def get_activity_overview(
    request: Request,
    user_id: Annotated[str, Depends(get_current_user_id)],
) -> ActivityOverviewResponse:
    """Return finalized balances, actionable queues, reminders, and live splits."""
    _ = request
    return await activity_service.get_activity_overview(user_id=user_id)


@router.get(
    "/history",
    response_model=ActivityHistoryResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_activity)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def get_activity_history(
    request: Request,
    user_id: Annotated[str, Depends(get_current_user_id)],
    status_filter: Annotated[
        ActivityFilterStatus,
        Query(alias="status"),
    ] = "all",
    category_filter: Annotated[
        ActivityFilterCategory,
        Query(alias="category"),
    ] = "all",
    cursor: Annotated[str | None, Query(max_length=256)] = None,
    limit: Annotated[int, Query(ge=1, le=50)] = 25,
) -> ActivityHistoryResponse:
    """Return a keyset-paginated chronological ledger of all visible user sessions."""
    _ = request
    return await activity_service.list_activity_history(
        user_id=user_id,
        status_filter=status_filter,
        category_filter=category_filter,
        cursor=cursor,
        limit=limit,
    )
