"""Health check endpoints for Spliqo backend services."""

from datetime import UTC, datetime
from typing import Literal

from fastapi import APIRouter, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

from app.core.config import settings
from app.core.database import check_db_readiness
from app.core.infra.limiter import limiter

router = APIRouter()
probe_router = APIRouter(tags=["probes"])


class HealthResponse(BaseModel):
    """Health check payload representation."""

    status: Literal["ok", "degraded", "down"] = Field(
        default="ok",
        description="Current health status of the service",
    )
    app: str = Field(description="Application name")
    version: str = Field(description="Application version")
    commit_sha: str = Field(description="Commit SHA identifier")
    environment: str = Field(description="Deployment environment")
    timestamp: str = Field(description="ISO 8601 UTC timestamp")


class LivenessResponse(BaseModel):
    """Lightweight process liveness probe payload."""

    status: Literal["ok"] = "ok"
    app: str = Field(description="Application name")
    version: str = Field(description="Application version")
    timestamp: str = Field(description="ISO 8601 UTC timestamp")


class ReadinessResponse(BaseModel):
    """Readiness probe payload reflecting database reachability."""

    status: Literal["ready", "not_ready"]
    database: Literal["ok", "unavailable"]
    app: str = Field(description="Application name")
    version: str = Field(description="Application version")
    timestamp: str = Field(description="ISO 8601 UTC timestamp")


@probe_router.get(
    "/healthz",
    response_model=LivenessResponse,
    summary="Liveness Probe",
    description="Returns 200 when the API process is alive (no database call).",
)
async def liveness_probe() -> LivenessResponse:
    """Process-level liveness endpoint (STANDARDS.md §17.3)."""
    return LivenessResponse(
        status="ok",
        app=settings.app_name,
        version=settings.app_version,
        timestamp=datetime.now(UTC).isoformat(),
    )


@probe_router.get(
    "/readyz",
    response_model=ReadinessResponse,
    responses={503: {"model": ReadinessResponse}},
    summary="Readiness Probe",
    description="Returns 200 when the database is reachable, else 503.",
)
async def readiness_probe() -> JSONResponse:
    """Dependency readiness endpoint (STANDARDS.md §17.3)."""
    db_ok = await check_db_readiness()
    payload = ReadinessResponse(
        status="ready" if db_ok else "not_ready",
        database="ok" if db_ok else "unavailable",
        app=settings.app_name,
        version=settings.app_version,
        timestamp=datetime.now(UTC).isoformat(),
    )
    return JSONResponse(
        status_code=200 if db_ok else 503,
        content=payload.model_dump(),
    )


@router.get(
    "/health",
    response_model=HealthResponse,
    summary="Service Health Check",
    description="Returns operational status, version, and runtime environment metadata.",
)
@limiter.limit(settings.rate_limit_health)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def health_check(request: Request) -> HealthResponse:
    """Evaluates and returns API service health status.

    Args:
        request: Incoming FastAPI HTTP request.

    Returns:
        HealthResponse: Health status and metadata payload.
    """
    _ = request
    return HealthResponse(
        status="ok",
        app=settings.app_name,
        version=settings.app_version,
        commit_sha=settings.app_commit_sha,
        environment=settings.environment,
        timestamp=datetime.now(UTC).isoformat(),
    )
