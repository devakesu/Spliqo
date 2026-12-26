"""Tests for centralized privacy-safe logging, PII scrubbing, and Sentry hooks."""

import json
import logging
from typing import Any
from unittest.mock import MagicMock, patch

from app.core.infra.correlation import (
    get_actor_id,
    get_request_id,
    reset_actor_id,
    set_actor_id,
)
from app.core.infra.logging import (
    REDACTED,
    JsonLogFormatter,
    _sentry_before_breadcrumb,
    _sentry_before_send,
    _sentry_before_send_log,
    capture_invariant_violation,
    scrub_mapping,
    scrub_text,
)


def test_scrub_text_redacts_secrets_and_pii() -> None:
    jwt_token = "eyJhbGciOiJFUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3OCJ9.signaturepart1234"
    raw = (
        f"Bearer {jwt_token} "
        "postgres://spliqo:supersecret@db.host:5432/postgres "
        "upi://pay?pa=alice@okaxis&am=100.00 "
        "vpa=bob@ybl email=carol@example.com "
        "phone=+919876543210 alt=9123456789 "
        "https://storage.local/file?token=secretTok&sig=abc"
    )
    scrubbed = scrub_text(raw)

    assert jwt_token not in scrubbed
    assert "supersecret" not in scrubbed
    assert "alice@okaxis" not in scrubbed
    assert "bob@ybl" not in scrubbed
    assert "carol@example.com" not in scrubbed
    assert "9876543210" not in scrubbed
    assert "9123456789" not in scrubbed
    assert "secretTok" not in scrubbed
    assert "sig=abc" not in scrubbed
    assert REDACTED in scrubbed


def test_scrub_mapping_redacts_sensitive_keys_and_nested_values() -> None:
    payload = {
        "session_id": "11111111-1111-1111-1111-111111111111",
        "authorization": "Bearer abcdef123456",
        "upi_id": "host@okicici",
        "phone_number": "9876543210",
        "receipt_text": "butter chicken 450",
        "nested": {
            "user_email": "user@example.com",
            "note": "call 9876543210",
            "count": 3,
        },
    }
    scrubbed = scrub_mapping(payload)

    assert scrubbed["session_id"] == "11111111-1111-1111-1111-111111111111"
    assert scrubbed["authorization"] == REDACTED
    assert scrubbed["upi_id"] == REDACTED
    assert scrubbed["phone_number"] == REDACTED
    assert scrubbed["receipt_text"] == REDACTED
    assert scrubbed["nested"]["user_email"] == REDACTED
    assert "9876543210" not in scrubbed["nested"]["note"]
    assert scrubbed["nested"]["count"] == 3


def test_json_log_formatter_includes_correlation_and_scrubs() -> None:
    token = set_actor_id("user-uuid-123")
    try:
        formatter = JsonLogFormatter()
        record = logging.LogRecord(
            name="spliqo.test",
            level=logging.WARNING,
            pathname=__file__,
            lineno=1,
            msg="User alice@okaxis failed auth",
            args=(),
            exc_info=None,
        )
        record.request_id = "req-abc"
        record.trace_id = "trace-xyz"
        record.upi_id = "secret@ybl"
        rendered = json.loads(formatter.format(record))

        assert rendered["service"] == "spliqo-backend"
        assert rendered["level"] == "WARNING"
        assert rendered["request_id"] == "req-abc"
        assert rendered["trace_id"] == "trace-xyz"
        assert rendered["actor_id"] == "user-uuid-123"
        assert "alice@okaxis" not in rendered["message"]
        assert rendered["attributes"]["upi_id"] == REDACTED
    finally:
        reset_actor_id(token)
        assert get_actor_id() == ""


def test_sentry_before_send_strips_pii_headers_and_body() -> None:
    event: dict[str, Any] = {
        "message": "Error for bob@okaxis phone 9876543210",
        "user": {
            "id": "opaque-uuid",
            "email": "bob@example.com",
            "ip_address": "1.2.3.4",
            "username": "bob",
        },
        "request": {
            "method": "POST",
            "url": "https://api.spliqo.app/v1/sessions?token=secret123",
            "headers": {"Authorization": "Bearer secret"},
            "data": {"upi_id": "bob@okaxis"},
        },
        "extra": {"receipt_image": "base64data", "ok": True},
        "exception": {"values": [{"type": "ValueError", "value": "bad bob@okaxis"}]},
        "breadcrumbs": {
            "values": [
                {
                    "message": "called alice@ybl",
                    "data": {"authorization": "Bearer xyz"},
                },
            ],
        },
    }
    cleaned = _sentry_before_send(event, {})

    assert cleaned["user"] == {"id": "opaque-uuid"}
    assert "headers" not in cleaned["request"]
    assert "data" not in cleaned["request"]
    assert "secret123" not in cleaned["request"]["url"]
    assert cleaned["extra"]["receipt_image"] == REDACTED
    assert cleaned["extra"]["ok"] is True
    assert "bob@okaxis" not in cleaned["message"]
    assert "bob@okaxis" not in cleaned["exception"]["values"][0]["value"]
    assert "alice@ybl" not in cleaned["breadcrumbs"]["values"][0]["message"]
    assert cleaned["breadcrumbs"]["values"][0]["data"]["authorization"] == REDACTED


def test_sentry_before_breadcrumb_drops_healthz_and_scrubs() -> None:
    assert _sentry_before_breadcrumb({"data": {"url": "/healthz"}}, {}) is None
    assert _sentry_before_breadcrumb({"data": {"url": "/readyz"}}, {}) is None
    crumb = _sentry_before_breadcrumb(
        {"message": "phone 9876543210", "data": {"upi": "a@okaxis"}},
        {},
    )
    assert crumb is not None
    assert "9876543210" not in crumb["message"]
    assert crumb["data"]["upi"] == REDACTED


def test_sentry_before_send_log_scrubs_body_and_attributes() -> None:
    log_entry = {
        "body": "Request from alice@okaxis",
        "attributes": {"phone_number": "9876543210", "route": "/v1/sessions"},
    }
    cleaned = _sentry_before_send_log(log_entry, {})
    assert "alice@okaxis" not in cleaned["body"]
    assert cleaned["attributes"]["phone_number"] == REDACTED
    assert cleaned["attributes"]["route"] == "/v1/sessions"


def test_capture_invariant_violation_emits_fatal_sentry_alert() -> None:
    mock_scope = MagicMock()
    mock_cm = MagicMock()
    mock_cm.__enter__.return_value = mock_scope
    mock_cm.__exit__.return_value = False

    with (
        patch("app.core.infra.logging.sentry_sdk.new_scope", return_value=mock_cm),
        patch("app.core.infra.logging.sentry_sdk.capture_message") as mock_capture,
    ):
        capture_invariant_violation(
            "finalize_session",
            session_id="sess-1",
            details={"total_paise": 1000, "upi_id": "host@okaxis"},
        )

    mock_scope.set_level.assert_called_once_with("fatal")
    mock_scope.set_tag.assert_any_call("alert", "money_invariant")
    mock_scope.set_tag.assert_any_call("operation", "finalize_session")
    mock_capture.assert_called_once()
    assert get_request_id() == ""
