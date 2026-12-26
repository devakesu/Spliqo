"""Unit tests for Phase 2 settlement preferences, payout hand-off details, and authorization."""

from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from typing import Any
from unittest.mock import AsyncMock, MagicMock, patch

import pytest

from app.core.errors import ConflictError, ForbiddenError, NotFoundError
from app.core.security.fle import get_envelope_encryptor
from app.schemas.sessions import FinalizeSessionRequest
from app.services import payments_service, sessions_service

_SESSION_ID = "12345678-1111-2222-3333-444455556666"
_OTHER_SESSION_ID = "99999999-1111-2222-3333-444455556666"
_HOST_USER_ID = "00000000-0000-0000-0000-000000000001"
_GUEST_USER_ID = "00000000-0000-0000-0000-000000000002"
_HOST_PID = "aaaaaaaa-0000-0000-0000-000000000001"
_GUEST_PID = "bbbbbbbb-0000-0000-0000-000000000002"


def _fake_db_cm() -> Any:
    mock_conn = MagicMock()

    @asynccontextmanager
    async def fake_tx() -> AsyncGenerator[None]:
        yield

    mock_conn.transaction = fake_tx

    @asynccontextmanager
    async def fake_get_db() -> AsyncGenerator[MagicMock]:
        yield mock_conn

    return fake_get_db


def _session_row(status: str = "finalized") -> dict[str, Any]:
    return {
        "id": _SESSION_ID,
        "host_id": _HOST_USER_ID,
        "title": "Dinner at Paragon",
        "status": status,
    }


@pytest.mark.asyncio
async def test_get_payment_intent_decrypts_single_upi_id() -> None:
    """Eligible pay_to_host participant receives ONLY the single session UPI ID and ref code."""
    encryptor = get_envelope_encryptor()
    session_aad = f"{_SESSION_ID}:{_HOST_USER_ID}".encode()
    upi_enc = await encryptor.encrypt("host1@okaxis", associated_data=session_aad)

    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.get_session_by_id", AsyncMock(return_value=_session_row())),
        patch(
            "app.repositories.sessions_repo.get_participant",
            AsyncMock(return_value={"id": _GUEST_PID, "role": "participant", "display_name": "Bob"}),
        ),
        patch(
            "app.repositories.settlements_repo.get_settlement",
            AsyncMock(
                return_value={
                    "participant_id": _GUEST_PID,
                    "session_id": _SESSION_ID,
                    "final_amount_paise": 42650,
                    "pay_preference": "pay_to_host",
                    "pay_status": "unpaid",
                },
            ),
        ),
        patch(
            "app.repositories.settlements_repo.get_session_payout_method",
            AsyncMock(return_value={"method_type": "upi_id", "value_encrypted": upi_enc}),
        ),
        patch(
            "app.repositories.sessions_repo.list_participants",
            AsyncMock(return_value=[{"id": _HOST_PID, "role": "host", "display_name": "Alice Host"}]),
        ),
    ):
        res = await payments_service.get_payment_intent(_GUEST_USER_ID, _SESSION_ID)

    assert res.payout_method_type == "upi_id"
    assert res.payout_method_value == "host1@okaxis"
    assert res.amount_paise == 42650
    assert res.formatted_amount == "426.50"
    assert res.payee_name == "Alice Host"
    assert res.reference_code == "SPL-123456"


@pytest.mark.asyncio
async def test_get_payment_intent_decrypts_single_upi_phone() -> None:
    """When session chose upi_phone, returns 10-digit Indian mobile without +91."""
    encryptor = get_envelope_encryptor()
    session_aad = f"{_SESSION_ID}:{_HOST_USER_ID}".encode()
    phone_enc = await encryptor.encrypt("+919876543210", associated_data=session_aad)

    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.get_session_by_id", AsyncMock(return_value=_session_row())),
        patch(
            "app.repositories.sessions_repo.get_participant",
            AsyncMock(return_value={"id": _GUEST_PID, "role": "participant"}),
        ),
        patch(
            "app.repositories.settlements_repo.get_settlement",
            AsyncMock(
                return_value={
                    "participant_id": _GUEST_PID,
                    "session_id": _SESSION_ID,
                    "final_amount_paise": 15000,
                    "pay_preference": "pay_to_host",
                    "pay_status": "unpaid",
                },
            ),
        ),
        patch(
            "app.repositories.settlements_repo.get_session_payout_method",
            AsyncMock(return_value={"method_type": "upi_phone", "value_encrypted": phone_enc}),
        ),
        patch(
            "app.repositories.sessions_repo.list_participants",
            AsyncMock(return_value=[{"id": _HOST_PID, "role": "host", "display_name": "Alice"}]),
        ),
    ):
        res = await payments_service.get_payment_intent(_GUEST_USER_ID, _SESSION_ID)

    assert res.payout_method_type == "upi_phone"
    assert res.payout_method_value == "9876543210"
    assert res.formatted_amount == "150.00"


@pytest.mark.asyncio
async def test_get_payment_intent_empty_payout_profile_returns_gracefully() -> None:
    """Missing session payout method returns None fields instead of 409."""
    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.get_session_by_id", AsyncMock(return_value=_session_row())),
        patch(
            "app.repositories.sessions_repo.get_participant",
            AsyncMock(return_value={"id": _GUEST_PID, "role": "participant"}),
        ),
        patch(
            "app.repositories.settlements_repo.get_settlement",
            AsyncMock(
                return_value={
                    "participant_id": _GUEST_PID,
                    "session_id": _SESSION_ID,
                    "final_amount_paise": 10000,
                    "pay_preference": "pay_to_host",
                    "pay_status": "unpaid",
                },
            ),
        ),
        patch("app.repositories.settlements_repo.get_session_payout_method", AsyncMock(return_value=None)),
        patch(
            "app.repositories.sessions_repo.list_participants",
            AsyncMock(return_value=[{"id": _HOST_PID, "role": "host", "display_name": "Alice"}]),
        ),
    ):
        res = await payments_service.get_payment_intent(_GUEST_USER_ID, _SESSION_ID)

    assert res.payout_method_type is None
    assert res.payout_method_value is None
    assert res.formatted_amount == "100.00"


def test_finalize_session_request_validation() -> None:
    """Validates single payout method type/value and rejects invalid or extra fields."""
    upi_req = FinalizeSessionRequest(payout_method_type="upi_id", payout_method_value="  Alice@OkAxis ")
    assert upi_req.payout_method_value == "alice@okaxis"

    phone_req = FinalizeSessionRequest(payout_method_type="upi_phone", payout_method_value="9876543210")
    assert phone_req.payout_method_value == "+919876543210"

    with pytest.raises(ValueError, match="valid UPI ID"):
        FinalizeSessionRequest(payout_method_type="upi_id", payout_method_value="bad-vpa")

    with pytest.raises(ValueError, match="Indian mobile"):
        FinalizeSessionRequest(payout_method_type="upi_phone", payout_method_value="12345")

    with pytest.raises(ValueError):
        FinalizeSessionRequest.model_validate(
            {"payout_method_type": "upi_id", "payout_method_value": "a@okaxis", "extra": 1},
        )


@pytest.mark.asyncio
async def test_finalize_session_encrypts_payout_method_and_saves_to_profile() -> None:
    """Finalization encrypts the chosen method for the session and auto-saves new VPAs to profile."""
    upsert_session_mock = AsyncMock()
    append_upi_mock = AsyncMock(return_value=True)
    audit_mock = AsyncMock()

    with (
        patch("app.services.sessions_service.get_db_connection", _fake_db_cm()),
        patch(
            "app.repositories.sessions_repo.get_session_by_id",
            AsyncMock(
                return_value={
                    "id": _SESSION_ID,
                    "host_id": _HOST_USER_ID,
                    "event_id": None,
                    "status": "reviewing",
                },
            ),
        ),
        patch(
            "app.repositories.sessions_repo.list_session_payers",
            AsyncMock(return_value=[]),
        ),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            AsyncMock(
                return_value={
                    "id": _SESSION_ID,
                    "host_id": _HOST_USER_ID,
                    "event_id": None,
                    "title": "Dinner",
                    "subtotal_paise": 10000,
                    "total_paise": 10000,
                    "status": "reviewing",
                },
            ),
        ),
        patch(
            "app.repositories.sessions_repo.list_participants",
            AsyncMock(
                return_value=[
                    {"id": _HOST_PID, "role": "host", "selection_completed_at": "2026-12-21T00:00:00Z"},
                    {"id": _GUEST_PID, "role": "participant", "selection_completed_at": "2026-12-21T00:00:00Z"},
                ],
            ),
        ),
        patch(
            "app.repositories.sessions_repo.get_session_items",
            AsyncMock(return_value=[{"id": "item-1", "price_paise": 10000}]),
        ),
        patch(
            "app.repositories.claims_repo.get_claims_by_session",
            AsyncMock(return_value={"item-1": [_GUEST_PID]}),
        ),
        patch("app.repositories.settlements_repo.bulk_create_settlements", AsyncMock()),
        patch("app.repositories.settlements_repo.update_pay_status", AsyncMock()),
        patch("app.repositories.settlements_repo.upsert_session_payout_method", upsert_session_mock),
        patch("app.repositories.settlements_repo.append_payout_upi_if_new", append_upi_mock),
        patch("app.repositories.sessions_repo.update_session_status", AsyncMock()),
        patch("app.repositories.audit_repo.record_audit_event", audit_mock),
    ):
        res = await sessions_service.finalize_session(
            user_id=_HOST_USER_ID,
            session_id=_SESSION_ID,
            data=FinalizeSessionRequest(payout_method_type="upi_id", payout_method_value="new@okaxis"),
        )

    assert res.status == "finalized"
    upsert_session_mock.assert_awaited_once()
    append_upi_mock.assert_awaited_once()
    # SECURITY: audit log records masked VPA only, never plaintext.
    audit_kwargs = audit_mock.await_args.kwargs
    assert "new@okaxis" not in str(audit_kwargs)
    assert audit_kwargs["after_state"]["payout_method_type"] == "upi_id"


@pytest.mark.asyncio
async def test_get_payment_intent_auth_and_eligibility_guards() -> None:
    """Host, non-member, and non-pay_to_host preferences are rejected."""
    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.get_session_by_id", AsyncMock(return_value=_session_row())),
        patch("app.repositories.sessions_repo.get_participant", AsyncMock(return_value=None)),
    ):
        with pytest.raises(NotFoundError):
            await payments_service.get_payment_intent(_GUEST_USER_ID, _SESSION_ID)

    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.get_session_by_id", AsyncMock(return_value=_session_row())),
        patch(
            "app.repositories.sessions_repo.get_participant",
            AsyncMock(return_value={"id": _HOST_PID, "role": "host"}),
        ),
    ):
        with pytest.raises(ConflictError):
            await payments_service.get_payment_intent(_HOST_USER_ID, _SESSION_ID)

    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.get_session_by_id", AsyncMock(return_value=_session_row())),
        patch(
            "app.repositories.sessions_repo.get_participant",
            AsyncMock(return_value={"id": _GUEST_PID, "role": "participant"}),
        ),
        patch(
            "app.repositories.settlements_repo.get_settlement",
            AsyncMock(
                return_value={
                    "participant_id": _GUEST_PID,
                    "session_id": _SESSION_ID,
                    "final_amount_paise": 10000,
                    "pay_preference": "pay_restaurant",
                    "pay_status": "unpaid",
                },
            ),
        ),
    ):
        with pytest.raises(ConflictError):
            await payments_service.get_payment_intent(_GUEST_USER_ID, _SESSION_ID)


@pytest.mark.asyncio
@pytest.mark.parametrize("pref", ["pay_to_host", "pay_restaurant", "pay_later"])
async def test_update_payment_preference_accepts_all_three(pref: str) -> None:
    """Participants can switch between pay_to_host, pay_restaurant, and pay_later while unpaid."""
    updated_row = {
        "participant_id": _GUEST_PID,
        "session_id": _SESSION_ID,
        "final_amount_paise": 25000,
        "pay_preference": pref,
        "pay_status": "unpaid",
    }
    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.lock_session_for_share", AsyncMock(return_value=_session_row())),
        patch(
            "app.repositories.sessions_repo.get_participant",
            AsyncMock(return_value={"id": _GUEST_PID, "role": "participant"}),
        ),
        patch(
            "app.repositories.settlements_repo.get_settlement_for_update",
            AsyncMock(
                return_value={
                    "participant_id": _GUEST_PID,
                    "session_id": _SESSION_ID,
                    "final_amount_paise": 25000,
                    "pay_preference": "undecided",
                    "pay_status": "unpaid",
                },
            ),
        ),
        patch("app.repositories.settlements_repo.update_pay_preference", AsyncMock(return_value=updated_row)),
        patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
    ):
        res = await payments_service.update_payment_preference(_GUEST_USER_ID, _SESSION_ID, pref)

    assert res.pay_preference == pref


@pytest.mark.asyncio
@pytest.mark.parametrize("status", ["pending", "paid"])
async def test_update_payment_preference_blocked_once_pending_or_paid(status: str) -> None:
    """Preference cannot be changed once payment is pending or paid."""
    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.lock_session_for_share", AsyncMock(return_value=_session_row())),
        patch(
            "app.repositories.sessions_repo.get_participant",
            AsyncMock(return_value={"id": _GUEST_PID, "role": "participant"}),
        ),
        patch(
            "app.repositories.settlements_repo.get_settlement_for_update",
            AsyncMock(
                return_value={
                    "participant_id": _GUEST_PID,
                    "session_id": _SESSION_ID,
                    "final_amount_paise": 25000,
                    "pay_preference": "pay_to_host",
                    "pay_status": status,
                },
            ),
        ),
    ):
        with pytest.raises(ConflictError):
            await payments_service.update_payment_preference(_GUEST_USER_ID, _SESSION_ID, "pay_later")


@pytest.mark.asyncio
@pytest.mark.parametrize(("pref", "allowed"), [("pay_to_host", True), ("pay_restaurant", True), ("pay_later", False), ("undecided", False)])
async def test_mark_payment_pending_rules(pref: str, allowed: bool) -> None:
    """Only pay_to_host and pay_restaurant can mark payment pending."""
    updated_row = {
        "participant_id": _GUEST_PID,
        "session_id": _SESSION_ID,
        "final_amount_paise": 25000,
        "pay_preference": pref,
        "pay_status": "pending",
    }
    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.lock_session_for_share", AsyncMock(return_value=_session_row())),
        patch(
            "app.repositories.sessions_repo.get_participant",
            AsyncMock(return_value={"id": _GUEST_PID, "role": "participant"}),
        ),
        patch(
            "app.repositories.settlements_repo.get_settlement_for_update",
            AsyncMock(
                return_value={
                    "participant_id": _GUEST_PID,
                    "session_id": _SESSION_ID,
                    "final_amount_paise": 25000,
                    "pay_preference": pref,
                    "pay_status": "unpaid",
                },
            ),
        ),
        patch("app.repositories.settlements_repo.update_pay_status", AsyncMock(return_value=updated_row)),
        patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
    ):
        if allowed:
            res = await payments_service.mark_payment_pending(_GUEST_USER_ID, _SESSION_ID)
            assert res.pay_status == "pending"
        else:
            with pytest.raises(ConflictError):
                await payments_service.mark_payment_pending(_GUEST_USER_ID, _SESSION_ID)


@pytest.mark.asyncio
async def test_confirm_payment_idor_and_role_guards() -> None:
    """Non-hosts are forbidden and cross-session target_participant_id is rejected."""
    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.lock_session_for_share", AsyncMock(return_value=_session_row())),
    ):
        with pytest.raises(ForbiddenError):
            await payments_service.confirm_payment(_GUEST_USER_ID, _SESSION_ID, _GUEST_PID, "confirm_paid")

    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.lock_session_for_share", AsyncMock(return_value=_session_row())),
        patch(
            "app.repositories.settlements_repo.get_settlement_for_update",
            AsyncMock(
                return_value={
                    "participant_id": _GUEST_PID,
                    "session_id": _OTHER_SESSION_ID,
                    "final_amount_paise": 25000,
                    "pay_preference": "pay_to_host",
                    "pay_status": "pending",
                },
            ),
        ),
    ):
        with pytest.raises(NotFoundError):
            await payments_service.confirm_payment(_HOST_USER_ID, _SESSION_ID, _GUEST_PID, "confirm_paid")


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("action", "current", "expected"),
    [("confirm_paid", "pending", "paid"), ("confirm_paid", "unpaid", "paid"), ("reject_unpaid", "pending", "unpaid")],
)
async def test_confirm_payment_transitions(action: str, current: str, expected: str) -> None:
    """Host can confirm paid (from pending or unpaid) and reject pending back to unpaid."""
    updated_row = {
        "participant_id": _GUEST_PID,
        "session_id": _SESSION_ID,
        "final_amount_paise": 25000,
        "pay_preference": "pay_to_host",
        "pay_status": expected,
    }
    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch("app.repositories.sessions_repo.lock_session_for_share", AsyncMock(return_value=_session_row())),
        patch(
            "app.repositories.settlements_repo.get_settlement_for_update",
            AsyncMock(
                return_value={
                    "participant_id": _GUEST_PID,
                    "session_id": _SESSION_ID,
                    "final_amount_paise": 25000,
                    "pay_preference": "pay_to_host",
                    "pay_status": current,
                },
            ),
        ),
        patch("app.repositories.settlements_repo.update_pay_status", AsyncMock(return_value=updated_row)),
        patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
    ):
        res = await payments_service.confirm_payment(_HOST_USER_ID, _SESSION_ID, _GUEST_PID, action)

    assert res.pay_status == expected
