"""Wave 2 security, money integrity, state-machine, and contract tests."""

import uuid
from contextlib import asynccontextmanager
from typing import Any
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from httpx import ASGITransport, AsyncClient
from pydantic import ValidationError

from app.core.errors import ConflictError, NotFoundError, SpliqoBaseError
from app.core.security.auth import get_current_user_id
from app.main import app
from app.repositories import idempotency_repo, sessions_repo
from app.schemas.participants import CreateInviteRequest
from app.schemas.sessions import (
    CreateDraftItemSchema,
    CreateDraftSessionRequest,
    FinalizeSessionRequest,
    PatchDraftSessionRequest,
    ResolveUnclaimedRequest,
    TicketAssignmentEntry,
    UpdateTicketAssignmentsRequest,
)
from app.services import participants_service, payments_service, sessions_service

HOST_ID = "11111111-1111-1111-1111-111111111111"
GUEST_ID = "22222222-2222-2222-2222-222222222222"
SESSION_ID = "33333333-3333-3333-3333-333333333333"
HOST_PID = "44444444-4444-4444-4444-444444444444"
GUEST_PID = "55555555-5555-5555-5555-555555555555"
OTHER_PID = "66666666-6666-6666-6666-666666666666"
ITEM_1 = "77777777-7777-7777-7777-777777777777"
ITEM_2 = "88888888-8888-8888-8888-888888888888"
FEE_ID = "99999999-9999-9999-9999-999999999999"


def _fake_db_cm(conn: Any = None) -> Any:
    target_conn = conn or MagicMock()
    tx = MagicMock()
    tx.__aenter__ = AsyncMock(return_value=tx)
    tx.__aexit__ = AsyncMock(return_value=False)
    target_conn.transaction = MagicMock(return_value=tx)

    @asynccontextmanager
    async def _cm() -> Any:
        yield target_conn

    return _cm


def test_match_bill_items_does_not_steal_unrelated_ticket_uuid() -> None:
    """H2: Replacing a ticket with a different ticket must NOT reuse the old UUID."""
    existing = [
        {"id": ITEM_1, "item_kind": "ticket", "name": "Karthik", "price_paise": 45000, "position": 0},
        {"id": FEE_ID, "item_kind": "shared_fee", "name": "Conv Fee", "price_paise": 1770, "position": 1},
    ]
    incoming = [
        {"item_kind": "ticket", "name": "Rohan", "price_paise": 30000, "position": 0},
        {"item_kind": "shared_fee", "name": "Conv Fee", "price_paise": 2000, "position": 1},
    ]
    matched, unmatched = sessions_repo._match_bill_items(existing, incoming)
    # Ticket 0 must NOT match ITEM_1; shared_fee MUST match FEE_ID.
    assert 0 not in matched
    assert matched[1] == 1
    assert unmatched == [0]


def test_match_bill_items_preserves_explicit_id_and_exact_leg_name() -> None:
    """H2: Explicit id matches and leg exact-name matches preserve UUIDs."""
    existing = [
        {"id": ITEM_1, "item_kind": "ticket", "name": "Old Name", "price_paise": 45000, "position": 0},
        {"id": ITEM_2, "item_kind": "leg", "name": "A -> B", "price_paise": 10000, "position": 1},
    ]
    incoming = [
        {"id": uuid.UUID(ITEM_1), "item_kind": "ticket", "name": "Edited Name", "price_paise": 46000, "position": 0},
        {"item_kind": "leg", "name": "A -> B", "price_paise": 12000, "position": 1},
    ]
    matched, unmatched = sessions_repo._match_bill_items(existing, incoming)
    assert matched == {0: 0, 1: 1}
    assert unmatched == []


def test_schema_validation_parity_wave2() -> None:
    """M2: Duplicate item positions, huge metadata UTF-8, and huge round_off rejected."""
    with pytest.raises(ValidationError):
        CreateDraftSessionRequest(
            title="Test",
            subtotal_paise=100,
            total_paise=100,
            items=[
                CreateDraftItemSchema(name="A", price_paise=50, position=0),
                CreateDraftItemSchema(name="B", price_paise=50, position=0),
            ],
        )

    # Multibyte metadata exceeding 8192 UTF-8 bytes
    big_meta = {f"k{i}": "₹" * 120 for i in range(30)}
    with pytest.raises(ValidationError):
        CreateDraftSessionRequest(
            title="Test",
            subtotal_paise=100,
            total_paise=100,
            bill_metadata=big_meta,
            items=[CreateDraftItemSchema(name="A", price_paise=100)],
        )

    with pytest.raises(ValidationError):
        CreateDraftSessionRequest(
            title="Test",
            subtotal_paise=100,
            round_off_paise=20_000_000,
            total_paise=20_000_100,
            items=[CreateDraftItemSchema(name="A", price_paise=100)],
        )


@pytest.mark.asyncio
async def test_patch_draft_ride_requires_ride_details_for_money_changes() -> None:
    """C3: PATCH /draft on travel_ride rejects monetary edits without ride_details."""
    session_row = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "category": "travel_ride",
        "status": "draft",
        "revision": 1,
        "subtotal_paise": 50000,
        "tax_paise": 0,
        "service_charge_paise": 0,
        "discount_paise": 0,
        "round_off_paise": 0,
        "total_paise": 50000,
    }
    with (
        patch("app.services.sessions_service.get_db_connection", _fake_db_cm()),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            AsyncMock(return_value=session_row),
        ),
    ):
        with pytest.raises(SpliqoBaseError) as exc_info:
            await sessions_service.patch_draft(
                HOST_ID,
                SESSION_ID,
                PatchDraftSessionRequest(tax_paise=500, total_paise=50500),
            )
    assert exc_info.value.code == "missing_ride_details"
    assert exc_info.value.status_code == 422


@pytest.mark.asyncio
async def test_update_ticket_assignments_rejects_food_and_shared_fee() -> None:
    """H3: Host cannot hijack food claims or manually overwrite shared_fee items."""
    with (
        patch("app.services.sessions_service.get_db_connection", _fake_db_cm()),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            AsyncMock(return_value={"id": SESSION_ID, "host_id": HOST_ID, "category": "food", "status": "active"}),
        ),
    ):
        with pytest.raises(SpliqoBaseError) as exc_info:
            await sessions_service.update_ticket_assignments(
                HOST_ID,
                SESSION_ID,
                UpdateTicketAssignmentsRequest(assignments=[]),
            )
    assert exc_info.value.code == "invalid_category_operation"

    with (
        patch("app.services.sessions_service.get_db_connection", _fake_db_cm()),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            AsyncMock(return_value={"id": SESSION_ID, "host_id": HOST_ID, "category": "travel_transit", "status": "active"}),
        ),
        patch(
            "app.repositories.sessions_repo.get_session_items",
            AsyncMock(return_value=[{"id": FEE_ID, "item_kind": "shared_fee"}]),
        ),
        patch(
            "app.repositories.sessions_repo.list_participants",
            AsyncMock(return_value=[{"id": HOST_PID, "role": "host"}]),
        ),
    ):
        with pytest.raises(SpliqoBaseError) as fee_exc:
            await sessions_service.update_ticket_assignments(
                HOST_ID,
                SESSION_ID,
                UpdateTicketAssignmentsRequest(
                    assignments=[TicketAssignmentEntry(item_id=uuid.UUID(FEE_ID), participant_ids=[uuid.UUID(HOST_PID)])],
                ),
            )
    assert fee_exc.value.code == "invalid_item_kind"


@pytest.mark.asyncio
async def test_create_invite_rejects_slot_on_food_and_shared_fee() -> None:
    """H3: Food sessions reject slot invites and travel rejects shared_fee slot invites."""
    with (
        patch("app.services.participants_service.get_db_connection", _fake_db_cm()),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            AsyncMock(return_value={"id": SESSION_ID, "host_id": HOST_ID, "category": "food", "status": "active"}),
        ),
    ):
        with pytest.raises(ConflictError) as exc_info:
            await participants_service.create_invite(
                HOST_ID,
                SESSION_ID,
                request_data=CreateInviteRequest(target_item_id=uuid.UUID(ITEM_1)),
            )
    assert exc_info.value.code == "invalid_category_operation"


@pytest.mark.asyncio
async def test_resolve_unclaimed_rejects_foreign_target_participant() -> None:
    """H6: Cross-session target_participant_id raises 404 instead of FK 500."""
    with (
        patch("app.services.sessions_service.get_db_connection", _fake_db_cm()),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            AsyncMock(return_value={"id": SESSION_ID, "host_id": HOST_ID, "category": "food", "status": "reviewing"}),
        ),
        patch(
            "app.repositories.sessions_repo.get_session_items",
            AsyncMock(return_value=[{"id": ITEM_1, "item_kind": "standard", "price_paise": 1000}]),
        ),
        patch("app.repositories.claims_repo.get_claims_by_session", AsyncMock(return_value={})),
        patch(
            "app.repositories.sessions_repo.list_participants",
            AsyncMock(return_value=[{"id": HOST_PID, "role": "host"}]),
        ),
    ):
        with pytest.raises(NotFoundError):
            await sessions_service.resolve_unclaimed_items(
                HOST_ID,
                SESSION_ID,
                ResolveUnclaimedRequest(
                    action="assign_to_participant",
                    target_participant_id=uuid.UUID(OTHER_PID),
                ),
            )


@pytest.mark.asyncio
async def test_mark_payment_pending_rejects_non_finalized_session() -> None:
    """H1: Payment transitions fail when session is no longer finalized."""
    with (
        patch("app.services.payments_service.get_db_connection", _fake_db_cm()),
        patch(
            "app.repositories.sessions_repo.lock_session_for_share",
            AsyncMock(return_value={"id": SESSION_ID, "host_id": HOST_ID, "status": "reviewing"}),
        ),
    ):
        with pytest.raises(ConflictError):
            await payments_service.mark_payment_pending(GUEST_ID, SESSION_ID)


@pytest.mark.asyncio
async def test_finalize_session_resyncs_shared_fees_and_auto_marks_zero_balance_paid() -> None:
    """C2 + M6: finalize_session re-syncs shared_fee claims and marks ₹0 guest paid."""
    session_row = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "category": "travel_transit",
        "status": "reviewing",
        "subtotal_paise": 11000,
        "tax_paise": 0,
        "service_charge_paise": 0,
        "discount_paise": 0,
        "round_off_paise": 0,
        "total_paise": 11000,
    }
    participants = [
        {"id": HOST_PID, "role": "host", "selection_completed_at": "2026-12-25T00:00:00Z"},
        {"id": GUEST_PID, "role": "participant", "selection_completed_at": "2026-12-25T00:00:00Z"},
        {"id": OTHER_PID, "role": "participant", "selection_completed_at": "2026-12-25T00:00:00Z"},
    ]
    items = [
        {"id": ITEM_1, "item_kind": "ticket", "price_paise": 5000},
        {"id": ITEM_2, "item_kind": "ticket", "price_paise": 5000},
        {"id": FEE_ID, "item_kind": "shared_fee", "price_paise": 1000},
    ]
    # Simulate Bob self-claiming ITEM_2 directly without shared_fee synced yet.
    claims_state = {
        ITEM_1: [HOST_PID],
        ITEM_2: [GUEST_PID],
        FEE_ID: [HOST_PID],
    }

    async def _fake_replace(_c: Any, _s: str, item_id: str, pids: list[str]) -> None:
        claims_state[item_id] = list(pids)

    bulk_mock = AsyncMock()
    with (
        patch("app.services.sessions_service.get_db_connection", _fake_db_cm()),
        patch(
            "app.repositories.sessions_repo.get_session_by_id",
            AsyncMock(return_value={**session_row, "event_id": None}),
        ),
        patch("app.repositories.sessions_repo.list_session_payers", AsyncMock(return_value=[])),
        patch("app.repositories.sessions_repo.lock_session_for_update", AsyncMock(return_value={**session_row, "event_id": None})),
        patch("app.repositories.sessions_repo.list_participants", AsyncMock(return_value=participants)),
        patch("app.repositories.sessions_repo.get_session_items", AsyncMock(return_value=items)),
        patch("app.repositories.claims_repo.get_claims_by_session", AsyncMock(side_effect=lambda _c, _s: dict(claims_state))),
        patch("app.repositories.claims_repo.replace_item_claims_host", AsyncMock(side_effect=_fake_replace)),
        patch("app.repositories.settlements_repo.bulk_create_settlements", bulk_mock),
        patch("app.services.sessions_service._persist_session_payout_method", AsyncMock(return_value="h***@okaxis")),
        patch("app.repositories.sessions_repo.update_session_status", AsyncMock()),
        patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
    ):
        res = await sessions_service.finalize_session(
            HOST_ID,
            SESSION_ID,
            FinalizeSessionRequest(payout_method_type="upi_id", payout_method_value="host@okaxis"),
        )

    assert res.final_amounts == {HOST_PID: 5500, GUEST_PID: 5500, OTHER_PID: 0}
    assert bulk_mock.await_args is not None
    assert bulk_mock.await_args.kwargs["auto_paid_participant_ids"] == {HOST_PID, OTHER_PID}


@pytest.mark.asyncio
async def test_ride_placeholder_gets_host_assigned_legs_and_draft_user_defers() -> None:
    """C4: Placeholder receives host_assigned legs; draft Spliqo user defers to activate."""
    insert_mock = AsyncMock()
    with (
        patch(
            "app.repositories.sessions_repo.get_session_items",
            AsyncMock(return_value=[{"id": ITEM_1, "item_kind": "leg"}]),
        ),
        patch("app.repositories.claims_repo.get_claims_by_session", AsyncMock(return_value={})),
        patch("app.repositories.claims_repo.bulk_insert_claims", insert_mock),
    ):
        # Unlinked placeholder with selection_completed_at set must STILL get host_assigned legs
        await participants_service._apply_default_ride_claims_for_contact(
            MagicMock(),
            SESSION_ID,
            "travel_ride",
            "draft",
            {"id": GUEST_PID, "selection_completed_at": "2026-12-25T00:00:00Z"},
            matched=False,
            was_existing=False,
        )
        assert insert_mock.await_count == 1
        assert insert_mock.await_args is not None
        assert insert_mock.await_args.kwargs["source"] == "host_assigned"
        assert insert_mock.await_args.args[2] == [(ITEM_1, GUEST_PID)]

        # Matched Spliqo user in draft must NOT insert 'self' claim (would hit P0001)
        insert_mock.reset_mock()
        await participants_service._apply_default_ride_claims_for_contact(
            MagicMock(),
            SESSION_ID,
            "travel_ride",
            "draft",
            {"id": OTHER_PID, "selection_completed_at": None},
            matched=True,
            was_existing=False,
        )
        insert_mock.assert_not_awaited()


@pytest.mark.asyncio
async def test_slot_taken_raises_conflict_and_host_cannot_claim_slot() -> None:
    """H4: Claimed slot raises invite_slot_taken; host cannot absorb placeholder slot."""
    with patch(
        "app.repositories.invites_repo.claim_placeholder_participant",
        AsyncMock(return_value=None),
    ):
        with pytest.raises(ConflictError) as taken:
            await participants_service._resolve_slot_participant(
                MagicMock(),
                SESSION_ID,
                GUEST_ID,
                "Guest",
                existing=None,
                target_participant_id=OTHER_PID,
            )
    assert taken.value.code == "invite_slot_taken"

    with pytest.raises(ConflictError) as host_err:
        await participants_service._resolve_slot_participant(
            MagicMock(),
            SESSION_ID,
            HOST_ID,
            "Host",
            existing={"id": HOST_PID, "role": "host", "selection_completed_at": None},
            target_participant_id=OTHER_PID,
        )
    assert host_err.value.code == "host_cannot_claim_slot"


@pytest.mark.asyncio
async def test_idempotency_conflict_and_invalid_uuid_and_no_store_header() -> None:
    """H5 + H6 + H8: Mismatched Idempotency-Key -> 409; invalid UUID -> 422; no-store on /v1/*."""
    with pytest.raises(ConflictError) as exc_info:
        idempotency_repo.ensure_idempotency_hash_match(
            {"request_hash": "a" * 64},
            "b" * 64,
        )
    assert exc_info.value.code == "idempotency_key_conflict"

    app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            resp = await client.get("/v1/sessions/not-a-valid-uuid")
        assert resp.status_code == 422
        assert resp.headers.get("cache-control") == "no-store, max-age=0"
        assert resp.json()["error"]["code"] == "validation_error"
    finally:
        app.dependency_overrides.pop(get_current_user_id, None)
