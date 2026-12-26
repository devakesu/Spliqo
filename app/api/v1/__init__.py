"""Spliqo API v1 Package."""

from fastapi import APIRouter

from app.api.v1.activity import router as activity_router
from app.api.v1.events import router as events_router
from app.api.v1.health import router as health_router
from app.api.v1.participants import router as participants_router
from app.api.v1.payments import router as payments_router
from app.api.v1.routing import router as routing_router
from app.api.v1.sessions import router as sessions_router
from app.api.v1.subscriptions import router as subscriptions_router
from app.api.v1.users import router as users_router

api_v1_router = APIRouter()
api_v1_router.include_router(health_router, tags=["Health"])
api_v1_router.include_router(activity_router)
api_v1_router.include_router(sessions_router)
api_v1_router.include_router(participants_router)
api_v1_router.include_router(payments_router)
api_v1_router.include_router(routing_router)
api_v1_router.include_router(subscriptions_router)
api_v1_router.include_router(events_router)
api_v1_router.include_router(users_router)

__all__ = ["api_v1_router"]
