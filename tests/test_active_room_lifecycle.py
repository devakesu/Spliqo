"""Unit tests for invites, joining/resuming, leave, remove participant, and cancel."""

import hashlib
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from datetime import UTC, datetime, timedelta
from typing import Any
from unittest.mock import AsyncMock

import pytest

from app.core.errors import ConflictError, ForbiddenError, NotFoundError
from app.services import participants_service, sessions_service


class _FakeTransaction:
    async def __aenter__(self) -> None:
        return None

    async def __aexit__(self, *_args: object) -> None:
        return None


class _FakeConnection:
    def transaction(self) -> _FakeTransaction:
        return _FakeTransaction()


_HOST_ID = "00000000-0000-0000-0000-000000000001"
_GUEST_ID = "00000000-0000-0000-0000-000000000002"
_SESSION_ID = "00000000-0000-0000-0000-000000000010"
_HOST_PART_ID = "00000000-0000-0000-0000-000000000101"
_GUEST_PART_ID = "00000000-0000-0000-0000-000000000102"


def _session_row(**overrides: Any) -> dict[str, Any]:
    row: dict[str, Any] = {
        "id": _SESSION_ID,
        "host_id": _HOST_ID,
        "title": "Paragon Split",
        "currency": "INR",
        "subtotal_paise": 10000,
        "tax_paise": 500,
        "service_charge_paise": 0,
        "discount_paise": 0,
        "round_off_paise": 0,
        "total_paise": 10500,
        "status": "active",
        "revision": 1,
        "bill_metadata": {"GSTIN": "32AABCP1234A1Z5"},
        "expires_at": datetime.now(UTC) + timedelta(days=30),
    }
    row.update(overrides)
    return row


def _participant_row(
    *,
    participant_id: str,
    user_id: str,
    role: str = "participant",
    display_name: str = "Guest",
    completed: bool = False,
) -> dict[str, Any]:
    return {
        "id": participant_id,
        "session_id": _SESSION_ID,
        "user_id": user_id,
        "role": role,
        "display_name": display_name,
        "selection_completed_at": datetime.now(UTC) if completed else None,
    }


def _patch_fake_conn(monkeypatch: pytest.MonkeyPatch, module: Any) -> None:
    @asynccontextmanager
    async def fake_conn() -> AsyncGenerator[_FakeConnection]:
        yield _FakeConnection()

    monkeypatch.setattr(module, "get_db_connection", fake_conn)


# ---------------------------------------------------------------------------
# create_invite & revoke_invites
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_create_invite_mints_256_bit_hashed_token_and_rotates(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    row = _session_row(expires_at=datetime.now(UTC) + timedelta(days=2))
    revoke_mock = AsyncMock(return_value=1)
    create_mock = AsyncMock(return_value={"id": "inv-1"})
    audit_mock = AsyncMock()

    monkeypatch.setattr(
        participants_service.sessions_repo, "lock_session_for_update", AsyncMock(return_value=row),
    )
    monkeypatch.setattr(participants_service.invites_repo, "revoke_active_invites", revoke_mock)
    monkeypatch.setattr(participants_service.invites_repo, "create_invite", create_mock)
    monkeypatch.setattr(participants_service.audit_repo, "record_audit_event", audit_mock)

    resp = await participants_service.create_invite(
        user_id=_HOST_ID,
        session_id=_SESSION_ID,
        revoke_previous=True,
    )

    # 32 random bytes base64url-encoded without padding => 43 chars
    assert len(resp.invite_token) >= 40
    assert resp.session_id == _SESSION_ID
    revoke_mock.assert_awaited_once()
    assert create_mock.await_args is not None
    call_kwargs = create_mock.await_args.kwargs
    expected_hash = hashlib.sha256(resp.invite_token.encode("utf-8")).hexdigest()
    assert call_kwargs["token_hash"] == expected_hash
    # Invite expiry capped by parent session expires_at (2 days < 7 days)
    assert call_kwargs["expires_at"] <= row["expires_at"]
    # Raw token is never recorded in audit_log
    for audit_call in audit_mock.await_args_list:
        assert resp.invite_token not in str(audit_call.kwargs.get("after_state", {}))


@pytest.mark.asyncio
async def test_create_invite_rejects_non_host_and_reviewing(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row()),
    )
    with pytest.raises(ForbiddenError):
        await participants_service.create_invite(user_id=_GUEST_ID, session_id=_SESSION_ID)

    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="reviewing")),
    )
    with pytest.raises(ConflictError):
        await participants_service.create_invite(user_id=_HOST_ID, session_id=_SESSION_ID)


@pytest.mark.asyncio
async def test_revoke_invites_host_only(monkeypatch: pytest.MonkeyPatch) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row()),
    )
    revoke_mock = AsyncMock(return_value=2)
    monkeypatch.setattr(participants_service.invites_repo, "revoke_active_invites", revoke_mock)
    monkeypatch.setattr(participants_service.audit_repo, "record_audit_event", AsyncMock())

    with pytest.raises(ForbiddenError):
        await participants_service.revoke_invites(user_id=_GUEST_ID, session_id=_SESSION_ID)

    resp = await participants_service.revoke_invites(user_id=_HOST_ID, session_id=_SESSION_ID)
    assert resp.revoked_count == 2


# ---------------------------------------------------------------------------
# join_session
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_join_session_invalid_or_revoked_token_returns_uniform_404(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    monkeypatch.setattr(
        participants_service.invites_repo, "get_active_invite", AsyncMock(return_value=None),
    )

    with pytest.raises(NotFoundError, match="invalid, expired, or revoked"):
        await participants_service.join_session(
            user_id=_GUEST_ID,
            invite_token="x" * 43,
            display_name="Guest",
        )


@pytest.mark.asyncio
@pytest.mark.parametrize("status", ["active", "reviewing", "finalized"])
async def test_join_session_existing_member_resumes_idempotently(
    monkeypatch: pytest.MonkeyPatch,
    status: str,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    existing = _participant_row(participant_id=_GUEST_PART_ID, user_id=_GUEST_ID, display_name="Bob")
    monkeypatch.setattr(
        participants_service.invites_repo,
        "get_active_invite",
        AsyncMock(return_value={"id": "inv-1", "session_id": _SESSION_ID}),
    )
    monkeypatch.setattr(
        participants_service.invites_repo,
        "lock_active_invite",
        AsyncMock(return_value={"id": "inv-1", "session_id": _SESSION_ID}),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status=status)),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(return_value=existing),
    )
    add_mock = AsyncMock()
    monkeypatch.setattr(participants_service.invites_repo, "add_participant", add_mock)

    resp = await participants_service.join_session(
        user_id=_GUEST_ID,
        invite_token="x" * 43,
        display_name="Bob",
    )
    assert resp.id == _GUEST_PART_ID
    add_mock.assert_not_awaited()


@pytest.mark.asyncio
async def test_join_session_rejects_cancelled_for_existing_and_reviewing_for_new_and_cap_30(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    monkeypatch.setattr(
        participants_service.invites_repo,
        "get_active_invite",
        AsyncMock(return_value={"id": "inv-1", "session_id": _SESSION_ID}),
    )
    monkeypatch.setattr(
        participants_service.invites_repo,
        "lock_active_invite",
        AsyncMock(return_value={"id": "inv-1", "session_id": _SESSION_ID}),
    )

    # Cancelled rejects even existing member
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="cancelled")),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(return_value=_participant_row(participant_id=_GUEST_PART_ID, user_id=_GUEST_ID)),
    )
    with pytest.raises(ConflictError) as exc_cancelled:
        await participants_service.join_session(
            user_id=_GUEST_ID, invite_token="x" * 43, display_name="Bob",
        )
    assert exc_cancelled.value.code == "session_cancelled"

    # New joiner rejected when reviewing
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="reviewing")),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo, "get_participant", AsyncMock(return_value=None),
    )
    with pytest.raises(ConflictError) as exc_review:
        await participants_service.join_session(
            user_id=_GUEST_ID, invite_token="x" * 43, display_name="New",
        )
    assert exc_review.value.code == "session_not_active"

    # Cap 30 enforced when active
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="active")),
    )
    monkeypatch.setattr(
        participants_service.invites_repo, "count_participants", AsyncMock(return_value=30),
    )
    with pytest.raises(ConflictError) as exc_cap:
        await participants_service.join_session(
            user_id=_GUEST_ID, invite_token="x" * 43, display_name="New",
        )
    assert exc_cap.value.code == "participant_cap_reached"


# ---------------------------------------------------------------------------
# leave_session
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_leave_session_auto_advances_when_remaining_completed_and_gt_1(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="active")),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(return_value=_participant_row(participant_id=_GUEST_PART_ID, user_id=_GUEST_ID)),
    )
    monkeypatch.setattr(
        participants_service.invites_repo, "count_participant_claims", AsyncMock(return_value=2),
    )
    monkeypatch.setattr(
        participants_service.invites_repo, "delete_participant", AsyncMock(return_value=True),
    )
    monkeypatch.setattr(
        participants_service.invites_repo,
        "count_participants_progress",
        AsyncMock(return_value=(2, 0)),
    )
    status_mock = AsyncMock(return_value=_session_row(status="reviewing"))
    audit_mock = AsyncMock()
    monkeypatch.setattr(participants_service.sessions_repo, "update_session_status", status_mock)
    monkeypatch.setattr(participants_service.audit_repo, "record_audit_event", audit_mock)

    resp = await participants_service.leave_session(user_id=_GUEST_ID, session_id=_SESSION_ID)
    assert resp.session_status == "reviewing"
    assert resp.removed_claims_count == 2
    status_mock.assert_awaited_once()
    assert audit_mock.await_args is not None
    assert audit_mock.await_args.kwargs["action"] == "participant_left"


@pytest.mark.asyncio
async def test_leave_session_solo_host_remaining_stays_active_and_blocks_host_leave(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="active")),
    )
    # Solo host remaining -> stays active
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(return_value=_participant_row(participant_id=_GUEST_PART_ID, user_id=_GUEST_ID)),
    )
    monkeypatch.setattr(
        participants_service.invites_repo, "count_participant_claims", AsyncMock(return_value=0),
    )
    monkeypatch.setattr(
        participants_service.invites_repo, "delete_participant", AsyncMock(return_value=True),
    )
    monkeypatch.setattr(
        participants_service.invites_repo,
        "count_participants_progress",
        AsyncMock(return_value=(1, 0)),
    )
    status_mock = AsyncMock()
    monkeypatch.setattr(participants_service.sessions_repo, "update_session_status", status_mock)
    monkeypatch.setattr(participants_service.audit_repo, "record_audit_event", AsyncMock())

    resp = await participants_service.leave_session(user_id=_GUEST_ID, session_id=_SESSION_ID)
    assert resp.session_status == "active"
    status_mock.assert_not_awaited()

    # Host cannot leave
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(
            return_value=_participant_row(
                participant_id=_HOST_PART_ID, user_id=_HOST_ID, role="host",
            ),
        ),
    )
    with pytest.raises(ConflictError) as exc_host:
        await participants_service.leave_session(user_id=_HOST_ID, session_id=_SESSION_ID)
    assert exc_host.value.code == "host_cannot_leave"

    # Non-active status blocked
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="reviewing")),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(return_value=_participant_row(participant_id=_GUEST_PART_ID, user_id=_GUEST_ID)),
    )
    with pytest.raises(ConflictError) as exc_state:
        await participants_service.leave_session(user_id=_GUEST_ID, session_id=_SESSION_ID)
    assert exc_state.value.code == "session_not_active"


# ---------------------------------------------------------------------------
# remove_participant
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_remove_participant_checks_host_idor_and_auto_advances(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="active")),
    )

    with pytest.raises(ForbiddenError):
        await participants_service.remove_participant(
            user_id=_GUEST_ID, session_id=_SESSION_ID, target_participant_id=_GUEST_PART_ID,
        )

    # Cross-session IDOR returns 404
    monkeypatch.setattr(
        participants_service.sessions_repo, "get_participant_by_id", AsyncMock(return_value=None),
    )
    with pytest.raises(NotFoundError):
        await participants_service.remove_participant(
            user_id=_HOST_ID, session_id=_SESSION_ID, target_participant_id="other-session-part",
        )

    # Host target blocked
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant_by_id",
        AsyncMock(
            return_value=_participant_row(
                participant_id=_HOST_PART_ID, user_id=_HOST_ID, role="host",
            ),
        ),
    )
    with pytest.raises(ConflictError) as exc_host:
        await participants_service.remove_participant(
            user_id=_HOST_ID, session_id=_SESSION_ID, target_participant_id=_HOST_PART_ID,
        )
    assert exc_host.value.code == "cannot_remove_host"

    # Valid removal auto-advances when remaining >= 2 and all completed
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant_by_id",
        AsyncMock(return_value=_participant_row(participant_id=_GUEST_PART_ID, user_id=_GUEST_ID)),
    )
    monkeypatch.setattr(
        participants_service.invites_repo, "count_participant_claims", AsyncMock(return_value=1),
    )
    monkeypatch.setattr(
        participants_service.invites_repo, "delete_participant", AsyncMock(return_value=True),
    )
    monkeypatch.setattr(
        participants_service.invites_repo,
        "count_participants_progress",
        AsyncMock(return_value=(2, 0)),
    )
    status_mock = AsyncMock(return_value=_session_row(status="reviewing"))
    monkeypatch.setattr(participants_service.sessions_repo, "update_session_status", status_mock)
    monkeypatch.setattr(participants_service.audit_repo, "record_audit_event", AsyncMock())

    resp = await participants_service.remove_participant(
        user_id=_HOST_ID, session_id=_SESSION_ID, target_participant_id=_GUEST_PART_ID,
    )
    assert resp.removed_participant_id == _GUEST_PART_ID
    assert resp.removed_claims_count == 1
    assert resp.session_status == "reviewing"
    status_mock.assert_awaited_once()


# ---------------------------------------------------------------------------
# cancel_session
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
@pytest.mark.parametrize("status", ["draft", "active", "reviewing"])
async def test_cancel_session_revokes_invites_and_redacts_audit(
    monkeypatch: pytest.MonkeyPatch,
    status: str,
) -> None:
    _patch_fake_conn(monkeypatch, sessions_service)
    row = _session_row(status=status)
    monkeypatch.setattr(
        sessions_service.sessions_repo, "lock_session_for_update", AsyncMock(return_value=row),
    )
    revoke_mock = AsyncMock(return_value=2)
    status_mock = AsyncMock(return_value={**row, "status": "cancelled", "revision": 2})
    audit_mock = AsyncMock()
    monkeypatch.setattr(sessions_service.invites_repo, "revoke_active_invites", revoke_mock)
    monkeypatch.setattr(sessions_service.sessions_repo, "update_session_status", status_mock)
    monkeypatch.setattr(sessions_service.sessions_repo, "get_session_items", AsyncMock(return_value=[]))
    monkeypatch.setattr(sessions_service.audit_repo, "record_audit_event", audit_mock)

    resp = await sessions_service.cancel_session(user_id=_HOST_ID, session_id=_SESSION_ID)
    assert resp.status == "cancelled"
    revoke_mock.assert_awaited_once()
    assert audit_mock.await_args is not None
    audit_after = audit_mock.await_args.kwargs["after_state"]
    assert audit_after["revoked_invites_count"] == 2
    assert "bill_metadata" not in audit_after


@pytest.mark.asyncio
async def test_cancel_session_rejects_non_host_and_finalized(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, sessions_service)
    monkeypatch.setattr(
        sessions_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="active")),
    )
    with pytest.raises(ForbiddenError):
        await sessions_service.cancel_session(user_id=_GUEST_ID, session_id=_SESSION_ID)

    monkeypatch.setattr(
        sessions_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="finalized")),
    )
    with pytest.raises(ConflictError):
        await sessions_service.cancel_session(user_id=_HOST_ID, session_id=_SESSION_ID)


# ---------------------------------------------------------------------------
# lock_session
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_lock_session_rejects_solo_host(monkeypatch: pytest.MonkeyPatch) -> None:
    _patch_fake_conn(monkeypatch, sessions_service)
    monkeypatch.setattr(
        sessions_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=_session_row(status="active")),
    )
    monkeypatch.setattr(
        sessions_service.sessions_repo,
        "list_participants",
        AsyncMock(
            return_value=[
                _participant_row(
                    participant_id=_HOST_PART_ID,
                    user_id=_HOST_ID,
                    role="host",
                ),
            ],
        ),
    )
    status_mock = AsyncMock()
    monkeypatch.setattr(sessions_service.sessions_repo, "update_session_status", status_mock)

    with pytest.raises(ConflictError, match="At least 2 participants"):
        await sessions_service.lock_session(user_id=_HOST_ID, session_id=_SESSION_ID)
    status_mock.assert_not_awaited()


@pytest.mark.asyncio
async def test_lock_session_allows_two_or_more_participants(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    class _FakeLockConnection(_FakeConnection):
        async def fetch(self, *_args: object, **_kwargs: object) -> list[dict[str, Any]]:
            return [{"id": _GUEST_PART_ID, "user_id": _GUEST_ID}]

    @asynccontextmanager
    async def _fake_get_conn() -> AsyncGenerator[_FakeLockConnection]:
        yield _FakeLockConnection()

    monkeypatch.setattr(sessions_service, "get_db_connection", _fake_get_conn)
    row = _session_row(status="active")
    monkeypatch.setattr(
        sessions_service.sessions_repo,
        "lock_session_for_update",
        AsyncMock(return_value=row),
    )
    monkeypatch.setattr(
        sessions_service.sessions_repo,
        "list_participants",
        AsyncMock(
            return_value=[
                _participant_row(
                    participant_id=_HOST_PART_ID,
                    user_id=_HOST_ID,
                    role="host",
                ),
                _participant_row(
                    participant_id=_GUEST_PART_ID,
                    user_id=_GUEST_ID,
                    role="participant",
                ),
            ],
        ),
    )
    status_mock = AsyncMock(return_value={**row, "status": "reviewing", "revision": 2})
    monkeypatch.setattr(sessions_service.sessions_repo, "update_session_status", status_mock)
    monkeypatch.setattr(
        sessions_service.sessions_repo, "get_session_items", AsyncMock(return_value=[]),
    )
    audit_mock = AsyncMock()
    monkeypatch.setattr(sessions_service.audit_repo, "record_audit_event", audit_mock)

    resp = await sessions_service.lock_session(user_id=_HOST_ID, session_id=_SESSION_ID)
    assert resp.status == "reviewing"
    status_mock.assert_awaited_once()
    assert audit_mock.await_args is not None
    audit_after = audit_mock.await_args.kwargs["after_state"]
    assert audit_after["forced"] is True
    assert audit_after["forced_participants"] == [_GUEST_PART_ID]


@pytest.mark.asyncio
async def test_preview_invite_returns_session_name_for_active_room(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    raw_token = "AbCdEfGhIjKlMnOpQrStUvWx123456_-"
    expected_hash = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()
    invite_mock = AsyncMock(return_value={"session_id": _SESSION_ID})
    monkeypatch.setattr(participants_service.invites_repo, "get_active_invite", invite_mock)
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_session_by_id",
        AsyncMock(return_value=_session_row(title="Friday Biryani", status="active")),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(return_value=None),
    )
    monkeypatch.setattr(
        participants_service.invites_repo,
        "count_participants",
        AsyncMock(return_value=3),
    )

    resp = await participants_service.preview_invite(
        user_id=_GUEST_ID,
        invite_token=raw_token,
    )
    assert resp.session_title == "Friday Biryani"
    assert resp.session_status == "active"
    assert resp.already_joined is False
    assert invite_mock.await_args is not None
    assert invite_mock.await_args.args[1] == expected_hash


@pytest.mark.asyncio
async def test_preview_invite_allows_existing_member_in_reviewing(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    monkeypatch.setattr(
        participants_service.invites_repo,
        "get_active_invite",
        AsyncMock(return_value={"session_id": _SESSION_ID}),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_session_by_id",
        AsyncMock(return_value=_session_row(title="Friday Biryani", status="reviewing")),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(return_value=_participant_row(participant_id=_GUEST_PART_ID, user_id=_GUEST_ID)),
    )

    resp = await participants_service.preview_invite(
        user_id=_GUEST_ID,
        invite_token="AbCdEfGhIjKlMnOpQrStUvWx123456_-",
    )
    assert resp.session_title == "Friday Biryani"
    assert resp.session_status == "reviewing"
    assert resp.already_joined is True


@pytest.mark.asyncio
async def test_preview_invite_rejects_invalid_or_inactive(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    monkeypatch.setattr(
        participants_service.invites_repo,
        "get_active_invite",
        AsyncMock(return_value=None),
    )
    with pytest.raises(NotFoundError):
        await participants_service.preview_invite(
            user_id=_GUEST_ID,
            invite_token="AbCdEfGhIjKlMnOpQrStUvWx123456_-",
        )

    monkeypatch.setattr(
        participants_service.invites_repo,
        "get_active_invite",
        AsyncMock(return_value={"session_id": _SESSION_ID}),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_session_by_id",
        AsyncMock(return_value=_session_row(status="reviewing")),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(return_value=None),
    )
    with pytest.raises(ConflictError) as exc_info:
        await participants_service.preview_invite(
            user_id=_GUEST_ID,
            invite_token="AbCdEfGhIjKlMnOpQrStUvWx123456_-",
        )
    assert exc_info.value.code == "session_not_active"


@pytest.mark.asyncio
async def test_preview_invite_rejects_full_or_cancelled_session(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _patch_fake_conn(monkeypatch, participants_service)
    monkeypatch.setattr(
        participants_service.invites_repo,
        "get_active_invite",
        AsyncMock(return_value={"session_id": _SESSION_ID}),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_session_by_id",
        AsyncMock(return_value=_session_row(status="active")),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(return_value=None),
    )
    monkeypatch.setattr(
        participants_service.invites_repo,
        "count_participants",
        AsyncMock(return_value=30),
    )
    with pytest.raises(ConflictError) as cap_exc:
        await participants_service.preview_invite(
            user_id=_GUEST_ID,
            invite_token="AbCdEfGhIjKlMnOpQrStUvWx123456_-",
        )
    assert cap_exc.value.code == "participant_cap_reached"

    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_session_by_id",
        AsyncMock(return_value=_session_row(status="cancelled")),
    )
    monkeypatch.setattr(
        participants_service.sessions_repo,
        "get_participant",
        AsyncMock(return_value=_participant_row(participant_id=_GUEST_PART_ID, user_id=_GUEST_ID)),
    )
    with pytest.raises(ConflictError) as cancel_exc:
        await participants_service.preview_invite(
            user_id=_GUEST_ID,
            invite_token="AbCdEfGhIjKlMnOpQrStUvWx123456_-",
        )
    assert cancel_exc.value.code == "session_cancelled"

