"""Request correlation and tracing infrastructure for Spliqo FastAPI backend."""

import contextvars
import logging
import re
import uuid
from typing import Any

import sentry_sdk
from fastapi import Request, Response
from starlette.middleware.base import BaseHTTPMiddleware

_REQUEST_ID_CTX: contextvars.ContextVar[str] = contextvars.ContextVar(
    "request_id",
    default="",
)
_ACTOR_ID_CTX: contextvars.ContextVar[str] = contextvars.ContextVar(
    "actor_id",
    default="",
)
_SAFE_REQUEST_ID_REGEX = re.compile(r"^[a-zA-Z0-9\-_]{1,64}$")


def get_request_id() -> str:
    """Returns the current request correlation ID from contextvars."""
    return _REQUEST_ID_CTX.get()


def get_actor_id() -> str:
    """Returns the current opaque authenticated actor UUID from contextvars."""
    return _ACTOR_ID_CTX.get()


def set_actor_id(actor_id: str) -> contextvars.Token[str]:
    """Set the current request's opaque actor UUID in contextvars."""
    return _ACTOR_ID_CTX.set(actor_id)


def reset_actor_id(token: contextvars.Token[str]) -> None:
    """Reset the actor UUID contextvar to its previous token state."""
    _ACTOR_ID_CTX.reset(token)


def bind_actor_id(actor_id: str) -> None:
    """Bind opaque user UUID to logs and Sentry scope (never PII)."""
    _ACTOR_ID_CTX.set(actor_id)
    sentry_sdk.set_user({"id": actor_id})
    sentry_sdk.set_tag("actor_id", actor_id)


def get_trace_id() -> str:
    """Return active Sentry trace ID if present, else fall back to request_id."""
    span = sentry_sdk.get_current_span()
    if span is not None and span.trace_id:
        return str(span.trace_id)
    return get_request_id()


class CorrelationIdFilter(logging.Filter):
    """Logging filter that attaches request_id, trace_id, and actor_id to records."""

    def filter(self, record: logging.LogRecord) -> bool:
        record.request_id = get_request_id()
        record.trace_id = get_trace_id()
        record.actor_id = get_actor_id()
        return True


class CorrelationIdMiddleware(BaseHTTPMiddleware):
    """Middleware that reads or generates X-Request-ID and binds it to contextvars."""

    async def dispatch(self, request: Request, call_next: Any) -> Response:
        incoming_id = request.headers.get("X-Request-ID") or request.headers.get(
            "X-Correlation-ID",
        )
        if incoming_id and _SAFE_REQUEST_ID_REGEX.match(incoming_id.strip()):
            request_id = incoming_id.strip()
        else:
            request_id = str(uuid.uuid4())

        req_token = _REQUEST_ID_CTX.set(request_id)
        actor_token = _ACTOR_ID_CTX.set("")
        request.state.request_id = request_id
        sentry_sdk.set_tag("request_id", request_id)

        try:
            response = await call_next(request)
            response.headers["X-Request-ID"] = request_id
            return response
        finally:
            _ACTOR_ID_CTX.reset(actor_token)
            _REQUEST_ID_CTX.reset(req_token)
