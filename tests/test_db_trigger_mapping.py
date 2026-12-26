"""Unit tests for DB trigger SQLSTATE mappings and static migration lint."""

import json
import sys
from pathlib import Path

import pytest
from starlette.requests import Request

from app.main import _DB_TRIGGER_STATUS, postgres_exception_handler

_SCRIPTS_DIR = Path(__file__).resolve().parent.parent / "scripts"
if str(_SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(_SCRIPTS_DIR))

from lint_migrations import lint_migrations  # type: ignore[import-not-found]


class _FakePostgresError(Exception):
    def __init__(self, sqlstate: str, message: str = "internal sql detail") -> None:
        super().__init__(message)
        self.sqlstate = sqlstate


def _make_request() -> Request:
    scope = {
        "type": "http",
        "method": "POST",
        "path": "/v1/sessions/test",
        "headers": [],
    }
    return Request(scope)


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("sqlstate", "expected_status", "expected_code"),
    [
        ("P0015", 409, "cannot_reopen_event_not_open"),
        ("P0016", 409, "invalid_event_settlement_state"),
        ("P0017", 409, "illegal_event_status_transition"),
        ("P0018", 409, "event_not_open"),
        ("P0019", 409, "immutable_record"),
    ],
)
async def test_phase2_trigger_codes_map_safely(
    sqlstate: str,
    expected_status: int,
    expected_code: str,
) -> None:
    assert sqlstate in _DB_TRIGGER_STATUS
    exc = _FakePostgresError(sqlstate, "SELECT secret FROM internal_table")
    resp = await postgres_exception_handler(_make_request(), exc)  # type: ignore[arg-type]
    assert resp.status_code == expected_status
    payload = json.loads(bytes(resp.body).decode("utf-8"))
    assert payload["error"]["code"] == expected_code
    assert "internal_table" not in payload["error"]["message"]
    assert "secret" not in payload["error"]["message"]


def test_static_migration_catalog_lint_passes() -> None:
    errors = lint_migrations()
    assert errors == [], f"Migration lint errors: {errors}"
