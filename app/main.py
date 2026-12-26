"""FastAPI application factory, middleware configuration, and router initialization for Spliqo."""

import logging
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any

import asyncpg
from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from slowapi.errors import RateLimitExceeded
from slowapi.middleware import SlowAPIMiddleware
from starlette.responses import Response
from uvicorn.middleware.proxy_headers import ProxyHeadersMiddleware

from app.api.v1 import api_v1_router
from app.api.v1.health import probe_router
from app.api.v1.subscriptions import internal_cron_router
from app.core.config import settings
from app.core.database import close_db_pool, init_db_pool
from app.core.errors import (
    SpliqoBaseError,
    format_error_response,
    resolve_request_id,
    spliqo_exception_handler,
    validation_exception_handler,
)
from app.core.infra.correlation import CorrelationIdFilter, CorrelationIdMiddleware
from app.core.infra.limiter import limiter
from app.core.security.fle import FLEError
from app.core.security.security import (
    RequestSizeLimitMiddleware,
    SecurityHeadersMiddleware,
)

logger = logging.getLogger(__name__)

# Configure root logger with correlation ID filter
_root_logger = logging.getLogger()
_correlation_id_filter = CorrelationIdFilter()
_root_logger.addFilter(_correlation_id_filter)
for _handler in _root_logger.handlers:
    _handler.addFilter(_correlation_id_filter)


@asynccontextmanager
async def lifespan(_app: FastAPI) -> AsyncGenerator[None]:
    """Manage application startup and shutdown lifecycle events."""
    logger.info(
        "Spliqo application starting up (Environment: %s)", settings.environment,
    )
    try:
        await init_db_pool()
    except (OSError, RuntimeError) as e:
        logger.warning("Database pool initialization deferred or failed: %s", e)
    yield
    await close_db_pool()
    logger.info("Spliqo application shutting down gracefully")


app = FastAPI(
    title=settings.app_name,
    version=settings.app_version,
    docs_url="/api/v1/docs" if settings.debug else None,
    redoc_url=None,
    lifespan=lifespan,
)

origins = [o.strip() for o in settings.allowed_origins.split(",") if o.strip()]
allow_credentials = True
if "*" in origins:
    if settings.debug:
        allow_credentials = False
    else:
        raise RuntimeError(
            "CRITICAL: Wildcard origin '*' is not allowed when allow_credentials is True.",
        )

if settings.proxy_headers:
    app.add_middleware(
        ProxyHeadersMiddleware,
        trusted_hosts=settings.forwarded_allow_ips,
    )

app.add_middleware(CorrelationIdMiddleware)
app.add_middleware(SecurityHeadersMiddleware)
app.add_middleware(RequestSizeLimitMiddleware)
app.add_middleware(GZipMiddleware, minimum_size=1000)
app.add_middleware(
    CORSMiddleware,
    allow_origins=origins,
    allow_credentials=allow_credentials,
    allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=[
        "Authorization",
        "Content-Type",
        "Idempotency-Key",
        "X-Request-ID",
        "X-Correlation-ID",
    ],
    expose_headers=["X-Request-ID"],
)

app.state.limiter = limiter
app.add_middleware(SlowAPIMiddleware)


def custom_rate_limit_handler(request: Request, exc: Exception) -> Response:
    """Handle RateLimitExceeded exceptions with the standard error envelope."""
    detail_msg = "Rate limit exceeded. Please try again later."
    if isinstance(exc, RateLimitExceeded) and exc.detail:
        detail_msg = str(exc.detail)

    return JSONResponse(
        status_code=429,
        content=format_error_response(
            code="rate_limit_exceeded",
            message=detail_msg,
            request_id=resolve_request_id(request),
        ),
        headers={"Retry-After": "60"},
    )


_DB_TRIGGER_STATUS: dict[str, tuple[int, str, str]] = {
    "P0001": (409, "selection_locked", "Selection is locked or session is not active."),
    "P0002": (
        409,
        "cannot_reopen_settlement_in_progress",
        "Cannot reopen session with settlements in progress.",
    ),
    "P0003": (409, "illegal_status_transition", "Invalid session status transition."),
    "P0009": (403, "forbidden", "Shared fee items cannot be claimed directly."),
    "P0010": (409, "category_immutable", "Session category cannot be changed."),
    "P0011": (422, "invalid_item_kind", "Item kind is not allowed for this session."),
    "P0012": (422, "invalid_category_operation", "Ride details are only valid for ride sessions."),
    "P0013": (409, "invalid_settlement_state", "Settlement cannot be updated in the current session state."),
    "P0014": (422, "invalid_subscription_amount", "Subscription cycle amount must be entered before finalising."),
}


async def postgres_exception_handler(
    request: Request,
    exc: asyncpg.PostgresError,
) -> JSONResponse:
    """Map database trigger codes safely and never leak SQL details (Section 14)."""
    sqlstate = str(getattr(exc, "sqlstate", "") or "")
    mapped = _DB_TRIGGER_STATUS.get(sqlstate)
    request_id = resolve_request_id(request)
    if mapped is not None:
        status_code, code, message = mapped
        return JSONResponse(
            status_code=status_code,
            content=format_error_response(
                code=code,
                message=message,
                request_id=request_id,
            ),
        )
    logger.error("Unhandled database error sqlstate=%s request_id=%s", sqlstate, request_id)
    return JSONResponse(
        status_code=500,
        content=format_error_response(
            code="internal_error",
            message="Request could not be processed.",
            request_id=request_id,
        ),
    )


async def fle_exception_handler(
    request: Request,
    exc: FLEError,
) -> JSONResponse:
    """Handle encryption/KMS errors with a generic envelope (no secret leakage)."""
    request_id = resolve_request_id(request)
    logger.error("Encryption service error type=%s request_id=%s", type(exc).__name__, request_id)
    return JSONResponse(
        status_code=503,
        content=format_error_response(
            code="service_unavailable",
            message="Secure storage service is temporarily unavailable.",
            request_id=request_id,
        ),
    )


async def unhandled_exception_handler(
    request: Request,
    exc: Exception,
) -> JSONResponse:
    """Catch-all safe error envelope (never leak tracebacks or internals)."""
    request_id = resolve_request_id(request)
    logger.exception("Unhandled error type=%s request_id=%s", type(exc).__name__, request_id)
    return JSONResponse(
        status_code=500,
        content=format_error_response(
            code="internal_error",
            message="Request could not be processed.",
            request_id=request_id,
        ),
    )


app.add_exception_handler(RateLimitExceeded, custom_rate_limit_handler)  # type: ignore[arg-type]
app.add_exception_handler(SpliqoBaseError, spliqo_exception_handler)  # type: ignore[arg-type]
app.add_exception_handler(RequestValidationError, validation_exception_handler)  # type: ignore[arg-type]
app.add_exception_handler(asyncpg.PostgresError, postgres_exception_handler)  # type: ignore[arg-type]
app.add_exception_handler(FLEError, fle_exception_handler)  # type: ignore[arg-type]
app.add_exception_handler(Exception, unhandled_exception_handler)

# Mount API Routers and root health probes (STANDARDS.md §17.3 & §20.3)
app.include_router(probe_router)
app.include_router(internal_cron_router)
app.include_router(api_v1_router, prefix="/v1")
app.include_router(api_v1_router, prefix="/api/v1")

_STATIC_DIR = Path(__file__).resolve().parent / "static"
if _STATIC_DIR.is_dir():
    app.mount("/static", StaticFiles(directory=str(_STATIC_DIR)), name="static")


def _static_file_response(filename: str, media_type: str) -> Response:
    """Return a static asset FileResponse if present, else 404 JSON."""
    file_path = _STATIC_DIR / filename
    if not file_path.is_file():
        return JSONResponse(status_code=404, content={"detail": "Not found"})
    return FileResponse(path=str(file_path), media_type=media_type)


@app.get("/favicon.ico", include_in_schema=False)
async def favicon() -> Response:
    """Serve the multi-resolution Spliqo favicon."""
    return _static_file_response("favicon.ico", "image/x-icon")


@app.get("/favicon-16x16.png", include_in_schema=False)
async def favicon_16() -> Response:
    """Serve the 16x16 PNG favicon."""
    return _static_file_response("favicon-16x16.png", "image/png")


@app.get("/favicon-32x32.png", include_in_schema=False)
async def favicon_32() -> Response:
    """Serve the 32x32 PNG favicon."""
    return _static_file_response("favicon-32x32.png", "image/png")


@app.get("/apple-touch-icon.png", include_in_schema=False)
async def apple_touch_icon() -> Response:
    """Serve the 180x180 Apple touch icon."""
    return _static_file_response("apple-touch-icon.png", "image/png")


@app.get("/site.webmanifest", include_in_schema=False)
async def webmanifest() -> Response:
    """Serve the web app manifest."""
    return _static_file_response("site.webmanifest", "application/manifest+json")


@app.get(
    "/",
    summary="Root Service Index",
    include_in_schema=False,
)
async def root_index() -> dict[str, Any]:
    """Returns application name and operational status."""
    return {
        "app": settings.app_name,
        "version": settings.app_version,
        "status": "operational",
    }
