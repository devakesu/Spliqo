"""Unit tests for partial PATCH draft updates and optimistic concurrency."""

from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from typing import Any
from unittest.mock import AsyncMock

import pytest

from app.core.errors import (
    ConflictError,
    ForbiddenError,
    NotFoundError,
    ReconciliationError,
    SpliqoBaseError,
)
from app.schemas.sessions import CreateDraftItemSchema, PatchDraftSessionRequest
from app.services import sessions_service


class _FakeTransaction:
    async def __aenter__(self) -> None:
        return None

    async def __aexit__(self, *_args: object) -> None:
        return None


class _FakeConnection:
    def transaction(self) -> _FakeTransaction:
        return _FakeTransaction()


def _base_session_row(**overrides: Any) -> dict[str, Any]:
    row: dict[str, Any] = {
        "id": "00000000-0000-0000-0000-000000000010",
        "host_id": "00000000-0000-0000-0000-000000000001",
        "title": "Paragon",
        "currency": "INR",
        "subtotal_paise": 10000,
        "tax_paise": 500,
        "service_charge_paise": 200,
        "discount_paise": 100,
        "round_off_paise": 0,
        "total_paise": 10600,
        "status": "draft",
        "revision": 2,
        "bill_metadata": {"GSTIN": "32AABCP1234A1Z5"},
    }
    row.update(overrides)
    return row


def _base_items() -> list[dict[str, Any]]:
    return [
        {
            "id": "00000000-0000-0000-0000-000000000101",
            "session_id": "00000000-0000-0000-0000-000000000010",
            "position": 0,
            "name": "Biryani",
            "price_paise": 10000,
        },
    ]


def _install_fake_db(
    monkeypatch: pytest.MonkeyPatch,
    session_row: dict[str, Any] | None,
) -> tuple[AsyncMock, AsyncMock]:
    @asynccontextmanager
    async def fake_get_db_connection() -> AsyncGenerator[_FakeConnection]:
        yield _FakeConnection()

    async def fake_lock(_conn: Any, _session_id: str) -> dict[str, Any] | None:
        return session_row

    async def fake_patch(**kwargs: Any) -> tuple[dict[str, Any], list[dict[str, Any]]]:
        return (
            {
                **(session_row or {}),
                "title": kwargs["title"] or (session_row or {})["title"],
                "subtotal_paise": kwargs["subtotal_paise"],
                "tax_paise": kwargs["tax_paise"],
                "service_charge_paise": kwargs["service_charge_paise"],
                "discount_paise": kwargs["discount_paise"],
                "round_off_paise": kwargs["round_off_paise"],
                "total_paise": kwargs["total_paise"],
                "bill_metadata": (
                    kwargs["bill_metadata"]
                    if kwargs["bill_metadata"] is not None
                    else (session_row or {}).get("bill_metadata", {})
                ),
                "revision": int((session_row or {}).get("revision", 0)) + 1,
            },
            _base_items(),
        )

    patch_mock = AsyncMock(side_effect=fake_patch)
    audit_mock = AsyncMock()

    monkeypatch.setattr(sessions_service, "get_db_connection", fake_get_db_connection)
    monkeypatch.setattr(sessions_service.sessions_repo, "lock_session_for_update", fake_lock)
    monkeypatch.setattr(sessions_service.sessions_repo, "patch_draft_session", patch_mock)
    monkeypatch.setattr(sessions_service.audit_repo, "record_audit_event", audit_mock)
    return patch_mock, audit_mock


@pytest.mark.asyncio
async def test_patch_title_only_preserves_totals_and_skips_items(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    row = _base_session_row()
    patch_mock, audit_mock = _install_fake_db(monkeypatch, row)

    resp = await sessions_service.patch_draft(
        user_id=row["host_id"],
        session_id=row["id"],
        data=PatchDraftSessionRequest(title="Paragon Calicut", expected_revision=2),
    )

    assert resp.title == "Paragon Calicut"
    assert resp.revision == 3
    assert resp.total_paise == 10600
    assert patch_mock.await_args is not None
    patch_kwargs = patch_mock.await_args.kwargs
    assert patch_kwargs["items"] is None
    assert patch_kwargs["bill_metadata"] is None
    assert patch_kwargs["subtotal_paise"] == 10000
    assert audit_mock.await_args is not None
    audit_after = audit_mock.await_args.kwargs["after_state"]
    assert audit_after["changed_fields"] == ["title"]
    assert "bill_metadata" not in audit_after


@pytest.mark.asyncio
async def test_patch_tax_only_recomputes_total_without_touching_items(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    row = _base_session_row()
    patch_mock, audit_mock = _install_fake_db(monkeypatch, row)

    resp = await sessions_service.patch_draft(
        user_id=row["host_id"],
        session_id=row["id"],
        data=PatchDraftSessionRequest(tax_paise=1200, expected_revision=2),
    )

    assert resp.tax_paise == 1200
    assert resp.total_paise == 11300
    assert patch_mock.await_args is not None
    assert audit_mock.await_args is not None
    assert patch_mock.await_args.kwargs["items"] is None
    assert audit_mock.await_args.kwargs["after_state"]["changed_fields"] == ["tax_paise"]


@pytest.mark.asyncio
async def test_patch_items_updates_subtotal_and_total(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    row = _base_session_row()
    patch_mock, _ = _install_fake_db(monkeypatch, row)

    resp = await sessions_service.patch_draft(
        user_id=row["host_id"],
        session_id=row["id"],
        data=PatchDraftSessionRequest(
            expected_revision=2,
            subtotal_paise=15000,
            items=[
                CreateDraftItemSchema(name="Biryani", price_paise=9000, position=0),
                CreateDraftItemSchema(name="Lime Soda", price_paise=6000, position=1),
            ],
        ),
    )

    assert resp.subtotal_paise == 15000
    assert resp.total_paise == 15600
    assert patch_mock.await_args is not None
    assert len(patch_mock.await_args.kwargs["items"]) == 2


@pytest.mark.asyncio
async def test_patch_subtotal_without_items_raises_reconciliation_error(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    row = _base_session_row()
    _install_fake_db(monkeypatch, row)

    with pytest.raises(ReconciliationError):
        await sessions_service.patch_draft(
            user_id=row["host_id"],
            session_id=row["id"],
            data=PatchDraftSessionRequest(subtotal_paise=12000),
        )


@pytest.mark.asyncio
async def test_patch_revision_mismatch_raises_conflict(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    row = _base_session_row(revision=5)
    _install_fake_db(monkeypatch, row)

    with pytest.raises(ConflictError) as exc_info:
        await sessions_service.patch_draft(
            user_id=row["host_id"],
            session_id=row["id"],
            data=PatchDraftSessionRequest(title="Stale Write", expected_revision=4),
        )

    assert exc_info.value.code == "revision_conflict"


@pytest.mark.asyncio
async def test_patch_empty_payload_raises_empty_patch(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    row = _base_session_row()
    _install_fake_db(monkeypatch, row)

    with pytest.raises(SpliqoBaseError) as exc_info:
        await sessions_service.patch_draft(
            user_id=row["host_id"],
            session_id=row["id"],
            data=PatchDraftSessionRequest(expected_revision=2),
        )

    assert exc_info.value.code == "empty_patch"


@pytest.mark.asyncio
async def test_patch_explicit_null_field_raises_invalid_patch(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    row = _base_session_row()
    _install_fake_db(monkeypatch, row)

    with pytest.raises(SpliqoBaseError) as exc_info:
        await sessions_service.patch_draft(
            user_id=row["host_id"],
            session_id=row["id"],
            data=PatchDraftSessionRequest.model_validate({"title": None}),
        )

    assert exc_info.value.code == "invalid_patch"


@pytest.mark.asyncio
async def test_patch_non_host_forbidden_and_non_draft_conflict(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    row = _base_session_row()
    _install_fake_db(monkeypatch, row)

    with pytest.raises(ForbiddenError):
        await sessions_service.patch_draft(
            user_id="00000000-0000-0000-0000-000000000099",
            session_id=row["id"],
            data=PatchDraftSessionRequest(title="Hijack"),
        )

    active_row = _base_session_row(status="active")
    _install_fake_db(monkeypatch, active_row)

    with pytest.raises(ConflictError):
        await sessions_service.patch_draft(
            user_id=active_row["host_id"],
            session_id=active_row["id"],
            data=PatchDraftSessionRequest(title="Too Late"),
        )


@pytest.mark.asyncio
async def test_patch_bill_metadata_redacted_from_audit_log(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    row = _base_session_row()
    _, audit_mock = _install_fake_db(monkeypatch, row)

    await sessions_service.patch_draft(
        user_id=row["host_id"],
        session_id=row["id"],
        data=PatchDraftSessionRequest(
            bill_metadata={"Invoice No": "INV-99", "Phone": "9999999999"},
            expected_revision=2,
        ),
    )

    assert audit_mock.await_args is not None
    audit_after = audit_mock.await_args.kwargs["after_state"]
    assert audit_after["changed_fields"] == ["bill_metadata"]
    assert "bill_metadata" not in audit_after
    assert "9999999999" not in str(audit_after)


@pytest.mark.asyncio
@pytest.mark.parametrize("status", ["draft", "active"])
async def test_delete_session_allows_draft_and_active_and_redacts_audit(
    monkeypatch: pytest.MonkeyPatch,
    status: str,
) -> None:
    row = _base_session_row(status=status)
    _, audit_mock = _install_fake_db(monkeypatch, row)
    delete_mock = AsyncMock(return_value=True)
    monkeypatch.setattr(sessions_service.sessions_repo, "delete_session", delete_mock)

    resp = await sessions_service.delete_session(
        user_id=row["host_id"],
        session_id=row["id"],
    )

    assert resp == {"status": "deleted", "session_id": row["id"]}
    delete_mock.assert_awaited_once()
    assert audit_mock.await_args is not None
    audit_kwargs = audit_mock.await_args.kwargs
    assert audit_kwargs["action"] == "session_deleted"
    assert "bill_metadata" not in audit_kwargs["before_state"]


@pytest.mark.asyncio
@pytest.mark.parametrize("status", ["reviewing", "finalized", "cancelled"])
async def test_delete_session_rejects_non_deletable_statuses(
    monkeypatch: pytest.MonkeyPatch,
    status: str,
) -> None:
    row = _base_session_row(status=status)
    _install_fake_db(monkeypatch, row)
    delete_mock = AsyncMock(return_value=True)
    monkeypatch.setattr(sessions_service.sessions_repo, "delete_session", delete_mock)

    with pytest.raises(ConflictError):
        await sessions_service.delete_session(
            user_id=row["host_id"],
            session_id=row["id"],
        )

    delete_mock.assert_not_awaited()


@pytest.mark.asyncio
async def test_delete_session_non_host_forbidden_and_missing_not_found(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    row = _base_session_row(status="draft")
    _install_fake_db(monkeypatch, row)

    with pytest.raises(ForbiddenError):
        await sessions_service.delete_session(
            user_id="00000000-0000-0000-0000-000000000099",
            session_id=row["id"],
        )

    _install_fake_db(monkeypatch, None)
    with pytest.raises(NotFoundError):
        await sessions_service.delete_session(
            user_id=row["host_id"],
            session_id="00000000-0000-0000-0000-000000000077",
        )
