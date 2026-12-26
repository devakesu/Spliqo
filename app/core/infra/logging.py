"""Centralized privacy-safe structured logging and Sentry integration for Spliqo.

Adheres to STANDARDS.md §12, §13.5, §14, §18, and §19:
- Single structured JSON log pipeline with request_id, trace_id, and actor_id.
- Strict PII/secret scrubbing before emission to stdout or Sentry.
- Never logs tokens, UPI IDs, phone numbers, emails, receipt images/text, or raw bodies.
- Provides capture_invariant_violation() for page-worthy money invariant failures (§18.4).
"""

from __future__ import annotations

import json
import logging
import re
import sys
import time
from collections.abc import Callable
from datetime import UTC, datetime
from typing import Any, Final, cast

import sentry_sdk
from fastapi import Request, Response
from sentry_sdk.integrations.logging import LoggingIntegration
from starlette.middleware.base import BaseHTTPMiddleware

from app.core.config import settings
from app.core.infra.correlation import (
    CorrelationIdFilter,
    get_actor_id,
    get_request_id,
    get_trace_id,
)

REDACTED: Final[str] = "[REDACTED]"
_MAX_SCRUB_DEPTH: Final[int] = 6
_MAX_STRING_LEN: Final[int] = 1024

_JWT_RE = re.compile(
    r"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b",
)
_BEARER_RE = re.compile(r"(?i)\bBearer\s+[A-Za-z0-9._~+/=-]{8,}")
_URI_CREDS_RE = re.compile(
    r"\b(postgres(?:ql)?|rediss?|https?)://[^/\s:@]+:[^/\s@]+@",
    re.IGNORECASE,
)
_UPI_OR_EMAIL_RE = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\b")
_INDIAN_PHONE_RE = re.compile(r"(?<!\d)(?:\+91[\s-]?)?[6-9]\d{9}(?!\d)")
_UPI_URI_RE = re.compile(r"(?i)\bupi://[^\s\"']+")
_QUERY_SECRET_RE = re.compile(
    r"(?i)([?&](?:token|access_token|refresh_token|apikey|api_key|sig|signature|key|dsn)=)[^&\s\"']+",
)

_SENSITIVE_KEY_TOKENS: Final[tuple[str, ...]] = (
    "authorization",
    "cookie",
    "token",
    "secret",
    "password",
    "passwd",
    "api_key",
    "apikey",
    "upi",
    "vpa",
    "phone",
    "mobile",
    "email",
    "receipt",
    "image",
    "body",
    "payload",
    "dsn",
    "credential",
    "private_key",
    "blind_index",
    "bidx",
    "x-api-key",
)

_STANDARD_RECORD_ATTRS: Final[frozenset[str]] = frozenset(
    {
        "args",
        "asctime",
        "created",
        "exc_info",
        "exc_text",
        "filename",
        "funcName",
        "levelname",
        "levelno",
        "lineno",
        "module",
        "msecs",
        "message",
        "msg",
        "name",
        "pathname",
        "process",
        "processName",
        "relativeCreated",
        "request_id",
        "actor_id",
        "trace_id",
        "stack_info",
        "thread",
        "threadName",
        "taskName",
    },
)

_IGNORED_BREADCRUMB_PATHS: Final[frozenset[str]] = frozenset({"/healthz", "/readyz"})
_sentry_state: dict[str, bool] = {"initialized": False}


def _is_sensitive_key(key: str) -> bool:
    lowered = key.lower()
    return any(tok in lowered for tok in _SENSITIVE_KEY_TOKENS)


def scrub_text(value: str) -> str:
    """Redact secrets, tokens, UPI handles, emails, phone numbers, and URI creds."""
    if not value:
        return value
    text = value[:_MAX_STRING_LEN]
    text = _URI_CREDS_RE.sub(r"\1://[REDACTED]@", text)
    text = _JWT_RE.sub(REDACTED, text)
    text = _BEARER_RE.sub(f"Bearer {REDACTED}", text)
    text = _UPI_URI_RE.sub("upi://[REDACTED]", text)
    text = _QUERY_SECRET_RE.sub(r"\1[REDACTED]", text)
    text = _UPI_OR_EMAIL_RE.sub(REDACTED, text)
    return _INDIAN_PHONE_RE.sub(REDACTED, text)


def scrub_value(value: Any, *, depth: int = 0) -> Any:
    """Recursively scrub mappings, sequences, and strings up to a bounded depth."""
    if depth >= _MAX_SCRUB_DEPTH:
        return REDACTED
    if isinstance(value, str):
        return scrub_text(value)
    if isinstance(value, dict):
        return scrub_mapping(cast(dict[Any, Any], value), depth=depth + 1)
    if isinstance(value, (list, tuple, set)):
        seq = cast(list[Any] | tuple[Any, ...] | set[Any], value)
        return [scrub_value(item, depth=depth + 1) for item in seq]
    if isinstance(value, (int, float, bool)) or value is None:
        return value
    return scrub_text(str(value))


def scrub_mapping(mapping: dict[Any, Any], *, depth: int = 0) -> dict[str, Any]:
    """Return a copy of mapping with sensitive keys and PII text redacted."""
    if depth >= _MAX_SCRUB_DEPTH:
        return {"_truncated": REDACTED}
    cleaned: dict[str, Any] = {}
    for raw_key, raw_val in mapping.items():
        key = str(raw_key)
        if _is_sensitive_key(key):
            cleaned[key] = REDACTED
        else:
            cleaned[key] = scrub_value(raw_val, depth=depth)
    return cleaned


class JsonLogFormatter(logging.Formatter):
    """Structured single-line JSON formatter with automatic PII scrubbing."""

    def __init__(self, *, service: str = "spliqo-backend") -> None:
        super().__init__()
        self._service = service

    def format(self, record: logging.LogRecord) -> str:
        raw_message = record.getMessage()
        entry: dict[str, Any] = {
            "timestamp": datetime.fromtimestamp(record.created, tz=UTC).isoformat(),
            "level": record.levelname,
            "logger": record.name,
            "service": self._service,
            "environment": settings.environment,
            "message": scrub_text(raw_message),
            "request_id": getattr(record, "request_id", "") or get_request_id(),
            "trace_id": getattr(record, "trace_id", "") or get_trace_id(),
        }
        actor_id = getattr(record, "actor_id", "") or get_actor_id()
        if actor_id:
            entry["actor_id"] = actor_id

        extras = {
            k: v
            for k, v in record.__dict__.items()
            if k not in _STANDARD_RECORD_ATTRS and not k.startswith("_")
        }
        if extras:
            entry["attributes"] = scrub_mapping(extras)

        if record.exc_info and record.exc_info[0] is not None:
            entry["exc_type"] = record.exc_info[0].__name__
            if settings.debug:
                entry["traceback"] = scrub_text(self.formatException(record.exc_info))

        return json.dumps(entry, ensure_ascii=True, separators=(",", ":"))


class _TextLogFormatter(logging.Formatter):
    """Scrubbed human-readable formatter for local non-JSON mode."""

    def format(self, record: logging.LogRecord) -> str:
        rid = getattr(record, "request_id", "") or get_request_id() or "-"
        msg = scrub_text(record.getMessage())
        ts = datetime.fromtimestamp(record.created, tz=UTC).isoformat()
        line = f"{ts} {record.levelname:<8} [{rid}] {record.name}: {msg}"
        if record.exc_info and record.exc_info[0] is not None:
            line = f"{line} (exc={record.exc_info[0].__name__})"
        return line


def get_logger(name: str) -> logging.Logger:
    """Return a logger instance routed through the centralized Spliqo pipeline."""
    return logging.getLogger(name)


def configure_logging() -> None:
    """Configure root logging once with correlation filtering and PII scrubbing."""
    root = logging.getLogger()
    level_name = settings.log_level.upper().strip()
    level = getattr(logging, level_name, logging.INFO)
    root.setLevel(level)

    corr_filter = CorrelationIdFilter()
    formatter: logging.Formatter = (
        JsonLogFormatter() if settings.log_json else _TextLogFormatter()
    )

    existing = next(
        (h for h in root.handlers if getattr(h, "_spliqo_managed", False)),
        None,
    )
    if existing is None:
        handler = logging.StreamHandler(sys.stdout)
        handler.setFormatter(formatter)
        handler.addFilter(corr_filter)
        handler._spliqo_managed = True  # type: ignore[attr-defined]
        root.handlers = [handler]
    else:
        existing.setFormatter(formatter)

    if not any(isinstance(f, CorrelationIdFilter) for f in root.filters):
        root.addFilter(corr_filter)

    # Suppress redundant low-level transport noise and duplicate access logs.
    logging.getLogger("httpx").setLevel(logging.WARNING)
    logging.getLogger("httpcore").setLevel(logging.WARNING)
    logging.getLogger("uvicorn.access").setLevel(logging.WARNING)


def _scrub_sentry_user(user: Any) -> dict[str, str] | None:
    if not isinstance(user, dict):
        return None
    user_dict = cast(dict[str, Any], user)
    uid = user_dict.get("id")
    if isinstance(uid, str) and uid:
        return {"id": uid}
    return None


def _scrub_sentry_request(req: Any) -> dict[str, Any] | None:
    if not isinstance(req, dict):
        return None
    req_dict = cast(dict[str, Any], req)
    cleaned: dict[str, Any] = {}
    for key in ("method", "url"):
        val = req_dict.get(key)
        if isinstance(val, str):
            cleaned[key] = scrub_text(val.split("?", 1)[0])
    # SECURITY: Never ship headers, cookies, query strings, or request bodies to Sentry.
    return cleaned


def _scrub_sentry_exceptions(event: dict[str, Any]) -> None:
    exc = event.get("exception")
    if not isinstance(exc, dict):
        return
    exc_dict = cast(dict[str, Any], exc)
    raw_values = exc_dict.get("values")
    if not isinstance(raw_values, list):
        return
    for raw_item in cast(list[Any], raw_values):
        if isinstance(raw_item, dict):
            item = cast(dict[str, Any], raw_item)
            val = item.get("value")
            if isinstance(val, str):
                item["value"] = scrub_text(val)


def _scrub_sentry_breadcrumbs(event: dict[str, Any]) -> None:
    bc = event.get("breadcrumbs")
    if not isinstance(bc, dict):
        return
    bc_dict = cast(dict[str, Any], bc)
    raw_values = bc_dict.get("values")
    if not isinstance(raw_values, list):
        return
    for raw_item in cast(list[Any], raw_values):
        if not isinstance(raw_item, dict):
            continue
        item = cast(dict[str, Any], raw_item)
        msg = item.get("message")
        if isinstance(msg, str):
            item["message"] = scrub_text(msg)
        data = item.get("data")
        if isinstance(data, dict):
            item["data"] = scrub_mapping(cast(dict[Any, Any], data))


def _apply_optional_scrubber(
    event: dict[str, Any],
    key: str,
    scrubber: Callable[[Any], dict[str, Any] | dict[str, str] | None],
) -> None:
    if key not in event:
        return
    cleaned = scrubber(event.get(key))
    if cleaned is None:
        event.pop(key, None)
    else:
        event[key] = cleaned


def _sentry_before_send(event: Any, _hint: Any) -> Any:
    """Scrub all PII, secrets, request bodies, and headers before leaving the host."""
    if not isinstance(event, dict):
        return event
    ev = cast(dict[str, Any], event)
    msg = ev.get("message")
    if isinstance(msg, str):
        ev["message"] = scrub_text(msg)
    _apply_optional_scrubber(ev, "user", _scrub_sentry_user)
    _apply_optional_scrubber(ev, "request", _scrub_sentry_request)
    for mapping_key in ("extra", "contexts"):
        raw = ev.get(mapping_key)
        if isinstance(raw, dict):
            ev[mapping_key] = scrub_mapping(cast(dict[Any, Any], raw))
    _scrub_sentry_exceptions(ev)
    _scrub_sentry_breadcrumbs(ev)
    return ev


def _sentry_before_breadcrumb(crumb: Any, _hint: Any) -> Any:
    """Drop healthcheck noise and scrub PII from Sentry breadcrumbs."""
    if not isinstance(crumb, dict):
        return crumb
    cr = cast(dict[str, Any], crumb)
    data = cr.get("data")
    if isinstance(data, dict):
        data_dict = cast(dict[Any, Any], data)
        url = str(data_dict.get("url") or "")
        if any(url.endswith(p) for p in _IGNORED_BREADCRUMB_PATHS):
            return None
        cr["data"] = scrub_mapping(data_dict)
    msg = cr.get("message")
    if isinstance(msg, str):
        cr["message"] = scrub_text(msg)
    return cr


def _sentry_before_send_log(log_record: Any, _hint: Any) -> Any:
    """Scrub structured log entries before sending to Sentry Logs."""
    if not isinstance(log_record, dict):
        return log_record
    lr = cast(dict[str, Any], log_record)
    body = lr.get("body")
    if isinstance(body, str):
        lr["body"] = scrub_text(body)
    attrs = lr.get("attributes")
    if isinstance(attrs, dict):
        lr["attributes"] = scrub_mapping(cast(dict[Any, Any], attrs))
    return lr


def _resolve_traces_sample_rate() -> float:
    if settings.sentry_traces_sample_rate is not None:
        return settings.sentry_traces_sample_rate
    if settings.environment.lower() in ("prod", "production"):
        return 0.1
    return 1.0


def init_sentry() -> bool:
    """Initialize Sentry SDK with strict zero-PII defaults (STANDARDS.md §18)."""
    if _sentry_state["initialized"]:
        return True
    if settings.environment.lower() == "test" or not settings.sentry_dsn:
        return False

    sentry_sdk.init(
        dsn=settings.sentry_dsn,
        environment=settings.environment,
        release=f"spliqo-backend@{settings.app_version}+{settings.app_commit_sha}",
        # SECURITY: Never collect default PII, cookies, IPs, or request bodies (§18.5).
        data_collection={},
        max_request_body_size="never",
        traces_sample_rate=_resolve_traces_sample_rate(),
        profile_session_sample_rate=settings.sentry_profile_session_sample_rate or 0.0,
        integrations=[
            LoggingIntegration(
                level=logging.INFO,
                event_level=logging.ERROR,
                breadcrumb_level=logging.INFO,
            ),
        ],
        before_send=_sentry_before_send,
        before_breadcrumb=_sentry_before_breadcrumb,
        before_send_log=_sentry_before_send_log,
    )
    _sentry_state["initialized"] = True
    return True


def capture_exception_safe(
    exc: BaseException,
    *,
    tags: dict[str, str] | None = None,
    extras: dict[str, Any] | None = None,
) -> None:
    """Report an exception to Sentry with request context and scrubbed metadata."""
    with sentry_sdk.new_scope() as scope:
        req_id = get_request_id()
        if req_id:
            scope.set_tag("request_id", req_id)
        actor_id = get_actor_id()
        if actor_id:
            scope.set_user({"id": actor_id})
        if tags:
            for key, value in tags.items():
                scope.set_tag(key, scrub_text(value))
        if extras:
            for key, value in scrub_mapping(extras).items():
                scope.set_extra(key, value)
        sentry_sdk.capture_exception(exc)


def capture_invariant_violation(
    operation: str,
    *,
    session_id: str,
    details: dict[str, Any],
) -> None:
    """Emit page-worthy alert for money invariant failures (STANDARDS.md §18.4)."""
    scrubbed = scrub_mapping(details)
    log = get_logger("spliqo.invariants")
    log.critical(
        "MONEY_INVARIANT_VIOLATION operation=%s session_id=%s",
        operation,
        session_id,
        extra={"operation": operation, "session_id": session_id, "details": scrubbed},
    )
    with sentry_sdk.new_scope() as scope:
        scope.set_level("fatal")
        scope.set_tag("alert", "money_invariant")
        scope.set_tag("operation", operation)
        scope.set_tag("request_id", get_request_id() or "unknown")
        scope.set_extra("session_id", session_id)
        scope.set_extra("details", scrubbed)
        sentry_sdk.capture_message(
            f"Money invariant violation during {operation}",
            level="fatal",
        )


def _resolve_route_label(request: Request) -> str:
    route = request.scope.get("route")
    path = getattr(route, "path", None)
    if isinstance(path, str) and path:
        return path
    return request.url.path


class RequestLoggingMiddleware(BaseHTTPMiddleware):
    """Emit one structured JSON access log per request (no query strings or bodies)."""

    async def dispatch(self, request: Request, call_next: Any) -> Response:
        start = time.perf_counter()
        log = get_logger("spliqo.http")
        status_code = 500
        try:
            response = await call_next(request)
            status_code = response.status_code
            return response
        finally:
            latency_ms = round((time.perf_counter() - start) * 1000.0, 2)
            route = _resolve_route_label(request)
            attrs: dict[str, Any] = {
                "method": request.method,
                "route": route,
                "status_code": status_code,
                "latency_ms": latency_ms,
            }
            if route in _IGNORED_BREADCRUMB_PATHS and status_code < 400:
                log.debug("http_request", extra=attrs)
            elif status_code >= 500:
                log.error("http_request", extra=attrs)
            elif status_code in (401, 403, 409, 429):
                log.warning("http_request", extra=attrs)
            else:
                log.info("http_request", extra=attrs)
