"""Unit, privacy, balance-invariant, and API tests for the Activity tab endpoints."""

from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from datetime import UTC, date, datetime, timedelta
from typing import Any
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from httpx import ASGITransport, AsyncClient

from app.core.config import settings
from app.core.security.auth import get_current_user_id
from app.main import app
from app.services import activity_service

USER_A = "00000000-0000-0000-0000-000000000201"
USER_B = "00000000-0000-0000-0000-000000000202"
USER_C = "00000000-0000-0000-0000-000000000203"

S_UNPAID_FOOD = "10000000-0000-0000-0000-000000000001"
S_PAY_LATER = "10000000-0000-0000-0000-000000000002"
S_PENDING_OUT = "10000000-0000-0000-0000-000000000003"
S_HOST_CONFIRM = "10000000-0000-0000-0000-000000000004"
S_SUB_OVERDUE = "10000000-0000-0000-0000-000000000005"
S_SUB_VAR_DRAFT = "10000000-0000-0000-0000-000000000006"
S_ACTIVE_EST = "10000000-0000-0000-0000-000000000007"
S_MULTI_PAYER = "10000000-0000-0000-0000-000000000008"
S_TRAVEL_INVITE = "10000000-0000-0000-0000-000000000009"
S_HOST_REVIEW = "10000000-0000-0000-0000-000000000010"
S_HOST_DRAFT = "10000000-0000-0000-0000-000000000011"
TPL_1 = "20000000-0000-0000-0000-000000000001"
TR_OUT_UNPAID = "30000000-0000-0000-0000-000000000001"
TR_IN_PENDING = "30000000-0000-0000-0000-000000000002"

NOW = datetime(2026, 12, 26, 12, 0, 0, tzinfo=UTC)


def _mock_db_cm() -> Any:
    conn = MagicMock()

    @asynccontextmanager
    async def _cm() -> AsyncGenerator[MagicMock]:
        yield conn

    return _cm


def _session_row(
    session_id: str,
    title: str,
    *,
    host_id: str = USER_B,
    category: str = "food",
    status: str = "finalized",
    total_paise: int = 100000,
    template_id: str | None = None,
    cycle_key: str | None = None,
    updated_at: datetime = NOW,
) -> dict[str, Any]:
    return {
        "id": session_id,
        "host_id": host_id,
        "title": title,
        "category": category,
        "template_id": template_id,
        "cycle_key": cycle_key,
        "event_id": None,
        "total_paise": total_paise,
        "bill_metadata": {},
        "status": status,
        "finalized_at": updated_at if status == "finalized" else None,
        "created_at": updated_at - timedelta(hours=2),
        "updated_at": updated_at,
    }


def _participant(
    pid: str,
    sid: str,
    uid: str,
    role: str,
    name: str,
    *,
    done: bool = True,
    accepted: bool = True,
) -> dict[str, Any]:
    return {
        "id": pid,
        "session_id": sid,
        "user_id": uid,
        "role": role,
        "display_name": name,
        "selection_completed_at": NOW if done else None,
        "accepted_at": NOW if accepted else None,
    }


def test_cursor_roundtrip_and_validation() -> None:
    encoded = activity_service._encode_cursor(NOW, S_UNPAID_FOOD)
    ts, sid = activity_service._decode_cursor(encoded)
    assert ts == NOW
    assert sid == S_UNPAID_FOOD

    assert activity_service._decode_cursor(None) == (None, None)
    assert activity_service._decode_cursor("   ") == (None, None)

    with pytest.raises(Exception, match="Invalid pagination cursor"):
        activity_service._decode_cursor("not-a-valid-cursor!!!")


@pytest.mark.asyncio
async def test_activity_overview_requires_auth() -> None:
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r1 = await client.get("/v1/activity/overview")
        r2 = await client.get("/v1/activity/history")
    assert r1.status_code == 401
    assert r2.status_code == 401


@pytest.mark.asyncio
async def test_activity_overview_balances_dedup_and_sections() -> None:
    """Verify exact Final paise balances, zero double-counting, nudges, and bucketing."""
    actionable_sessions = [
        _session_row(S_UNPAID_FOOD, "Paragon Dinner", host_id=USER_B),
        _session_row(S_PAY_LATER, "Cafe Lunch", host_id=USER_B),
        _session_row(
            S_PENDING_OUT, "Metro Pass", host_id=USER_B, category="travel_transit",
        ),
        _session_row(S_HOST_CONFIRM, "Pizza Night", host_id=USER_A),
        _session_row(
            S_SUB_OVERDUE,
            "Netflix 4K (2026-12)",
            host_id=USER_B,
            category="subscription",
            total_paise=64900,
            template_id=TPL_1,
            cycle_key="2026-12",
        ),
        _session_row(
            S_SUB_VAR_DRAFT,
            "Electricity (2026-12)",
            host_id=USER_A,
            category="subscription",
            status="draft",
            total_paise=0,
            template_id=TPL_1,
            cycle_key="2026-12",
        ),
        _session_row(
            S_ACTIVE_EST,
            "Live Sushi",
            host_id=USER_B,
            status="active",
            total_paise=500000,
        ),
        _session_row(
            S_MULTI_PAYER, "Blinkit Haul", host_id=USER_B, category="other_purchase",
        ),
        _session_row(
            S_TRAVEL_INVITE,
            "Goa Train",
            host_id=USER_B,
            category="travel_transit",
            status="active",
        ),
        _session_row(
            S_HOST_REVIEW, "Brunch Review", host_id=USER_A, status="reviewing",
        ),
        _session_row(
            S_HOST_DRAFT,
            "Draft Cafe",
            host_id=USER_A,
            status="draft",
            total_paise=12000,
        ),
    ]

    participants = [
        _participant("p1-h", S_UNPAID_FOOD, USER_B, "host", "Riya"),
        _participant("p1-a", S_UNPAID_FOOD, USER_A, "participant", "Arjun"),
        _participant("p2-h", S_PAY_LATER, USER_B, "host", "Riya"),
        _participant("p2-a", S_PAY_LATER, USER_A, "participant", "Arjun"),
        _participant("p3-h", S_PENDING_OUT, USER_B, "host", "Riya"),
        _participant("p3-a", S_PENDING_OUT, USER_A, "participant", "Arjun"),
        _participant("p4-h", S_HOST_CONFIRM, USER_A, "host", "Arjun"),
        _participant("p4-b", S_HOST_CONFIRM, USER_B, "participant", "Riya"),
        _participant("p5-h", S_SUB_OVERDUE, USER_B, "host", "Riya"),
        _participant("p5-a", S_SUB_OVERDUE, USER_A, "participant", "Arjun"),
        _participant("p6-h", S_SUB_VAR_DRAFT, USER_A, "host", "Arjun"),
        _participant("p7-h", S_ACTIVE_EST, USER_B, "host", "Riya"),
        _participant("p7-a", S_ACTIVE_EST, USER_A, "participant", "Arjun", done=False),
        _participant("p8-h", S_MULTI_PAYER, USER_B, "host", "Riya"),
        _participant("p8-a", S_MULTI_PAYER, USER_A, "participant", "Arjun"),
        _participant("p9-h", S_TRAVEL_INVITE, USER_B, "host", "Riya"),
        _participant(
            "p9-a", S_TRAVEL_INVITE, USER_A, "participant", "Arjun", accepted=False,
        ),
        _participant("p10-h", S_HOST_REVIEW, USER_A, "host", "Arjun"),
        _participant("p11-h", S_HOST_DRAFT, USER_A, "host", "Arjun"),
    ]

    settlements = [
        {
            "participant_id": "p1-a",
            "session_id": S_UNPAID_FOOD,
            "final_amount_paise": 40000,
            "pay_preference": "pay_to_host",
            "pay_status": "unpaid",
            "participant_role": "participant",
            "participant_user_id": USER_A,
        },
        {
            "participant_id": "p2-a",
            "session_id": S_PAY_LATER,
            "final_amount_paise": 25000,
            "pay_preference": "pay_later",
            "pay_status": "unpaid",
            "participant_role": "participant",
            "participant_user_id": USER_A,
        },
        {
            "participant_id": "p3-a",
            "session_id": S_PENDING_OUT,
            "final_amount_paise": 15000,
            "pay_preference": "pay_to_host",
            "pay_status": "pending",
            "participant_role": "participant",
            "participant_user_id": USER_A,
        },
        {
            "participant_id": "p4-b",
            "session_id": S_HOST_CONFIRM,
            "final_amount_paise": 30000,
            "pay_preference": "pay_to_host",
            "pay_status": "pending",
            "participant_role": "participant",
            "participant_user_id": USER_B,
        },
        {
            "participant_id": "p5-a",
            "session_id": S_SUB_OVERDUE,
            "final_amount_paise": 21633,
            "pay_preference": "undecided",
            "pay_status": "unpaid",
            "participant_role": "participant",
            "participant_user_id": USER_A,
        },
        # Multi-payer session settlement MUST be ignored in favor of session_transfers.
        {
            "participant_id": "p8-a",
            "session_id": S_MULTI_PAYER,
            "final_amount_paise": 99999,
            "pay_preference": "undecided",
            "pay_status": "unpaid",
            "participant_role": "participant",
            "participant_user_id": USER_A,
        },
    ]

    transfer_rows: list[dict[str, Any]] = [
        {
            "transfer_id": TR_OUT_UNPAID,
            "session_id": S_MULTI_PAYER,
            "session_title": "Blinkit Haul",
            "session_category": "other_purchase",
            "bill_metadata": {},
            "from_user_id": USER_A,
            "to_user_id": USER_C,
            "from_name": "Arjun",
            "to_name": "Kabir",
            "amount_paise": 12000,
            "pay_status": "unpaid",
            "marked_pending_at": None,
            "updated_at": NOW,
        },
        {
            "transfer_id": TR_IN_PENDING,
            "session_id": S_MULTI_PAYER,
            "session_title": "Blinkit Haul",
            "session_category": "other_purchase",
            "bill_metadata": {},
            "from_user_id": USER_B,
            "to_user_id": USER_A,
            "from_name": "Riya",
            "to_name": "Arjun",
            "amount_paise": 18000,
            "pay_status": "pending",
            "marked_pending_at": NOW,
            "updated_at": NOW,
        },
    ]

    overdue_rows = [
        {
            "session_id": S_SUB_OVERDUE,
            "template_id": TPL_1,
            "template_title": "Netflix 4K",
            "icon_key": "streaming",
            "cycle_key": "2026-12",
            "host_id": USER_B,
            "host_display_name": "Riya",
            "participant_id": "p5-a",
            "amount_paise": 21633,
            "pay_status": "unpaid",
            "created_at": NOW,
        },
    ]

    variable_drafts = [
        {
            "session_id": S_SUB_VAR_DRAFT,
            "template_id": TPL_1,
            "cycle_key": "2026-12",
            "title": "Electricity (2026-12)",
            "status": "draft",
            "total_paise": 0,
            "host_id": USER_A,
            "template_host_id": USER_A,
            "host_display_name": "Arjun",
            "participant_count": 3,
            "settled_count": 0,
            "my_amount_paise": None,
            "my_pay_status": None,
            "created_at": NOW,
        },
    ]

    upcoming_rows = [
        {
            "template_id": TPL_1,
            "host_id": USER_B,
            "title": "WiFi / Broadband",
            "icon_key": "wifi",
            "mode": "fixed",
            "cadence": "monthly",
            "default_amount_paise": 119900,
            "next_run_date": date(2026, 12, 30),
            "active_member_count": 3,
        },
    ]

    app.dependency_overrides[get_current_user_id] = lambda: USER_A
    try:
        with (
            patch("app.services.activity_service.get_db_connection", _mock_db_cm()),
            patch(
                "app.repositories.activity_repo.list_actionable_sessions_for_user",
                AsyncMock(return_value=actionable_sessions),
            ),
            patch(
                "app.repositories.activity_repo.count_user_sessions",
                AsyncMock(return_value=14),
            ),
            patch(
                "app.repositories.activity_repo.list_active_transfers_for_user",
                AsyncMock(return_value=transfer_rows),
            ),
            patch(
                "app.repositories.activity_repo.list_upcoming_templates_for_user",
                AsyncMock(return_value=upcoming_rows),
            ),
            patch(
                "app.repositories.activity_repo.list_participants_for_sessions",
                AsyncMock(return_value=participants),
            ),
            patch(
                "app.repositories.activity_repo.list_visible_settlements_for_sessions",
                AsyncMock(return_value=settlements),
            ),
            patch(
                "app.repositories.activity_repo.list_session_ids_with_transfers",
                AsyncMock(return_value={S_MULTI_PAYER}),
            ),
            patch(
                "app.repositories.activity_repo.list_transfers_for_sessions_visible",
                AsyncMock(return_value=transfer_rows),
            ),
            patch(
                "app.repositories.activity_repo.list_latest_nudges_for_sessions",
                AsyncMock(return_value={S_SUB_OVERDUE: ("day_3", NOW)}),
            ),
            patch(
                "app.repositories.activity_repo.list_assigned_travel_item_names",
                AsyncMock(return_value={S_TRAVEL_INVITE: ["Sleeper Seat 42"]}),
            ),
            patch(
                "app.repositories.subscriptions_repo.list_unpaid_cycles_for_user",
                AsyncMock(return_value=overdue_rows),
            ),
            patch(
                "app.repositories.subscriptions_repo.list_host_pending_subscription_cycles",
                AsyncMock(return_value=[]),
            ),
            patch(
                "app.repositories.subscriptions_repo.list_pending_variable_drafts_for_host",
                AsyncMock(return_value=variable_drafts),
            ),
        ):
            transport = ASGITransport(app=app)
            async with AsyncClient(
                transport=transport, base_url="http://test",
            ) as client:
                resp = await client.get("/v1/activity/overview")
    finally:
        app.dependency_overrides.clear()

    assert resp.status_code == 200
    body = resp.json()
    b = body["balances"]

    # You Owe = 40000 (food) + 25000 (pay_later) + 21633 (sub, counted ONCE) + 12000 (transfer)
    # Excludes: 15000 pending outgoing, 99999 settlement shadowed by transfer, 500000 active estimate
    assert b["you_owe_paise"] == 98633
    assert b["you_owe_count"] == 4
    assert b["pay_later_paise"] == 25000
    assert b["pay_later_count"] == 1
    assert b["awaiting_confirmation_outgoing_paise"] == 15000
    assert b["awaiting_confirmation_outgoing_count"] == 1

    # To Collect = 30000 (host confirm) + 18000 (incoming pending transfer)
    assert b["owed_to_you_paise"] == 48000
    assert b["owed_to_you_count"] == 2
    assert b["pending_confirmations_incoming_count"] == 2
    assert b["pending_confirmations_incoming_paise"] == 48000

    # Deduplicated sections
    assert [s["session_id"] for s in body["pending_confirmations_sessions"]] == [
        S_HOST_CONFIRM,
    ]
    assert [t["transfer_id"] for t in body["pending_confirmations_transfers"]] == [
        TR_IN_PENDING,
    ]
    assert [s["session_id"] for s in body["unaccepted_invites"]] == [S_TRAVEL_INVITE]
    assert body["unaccepted_invites"][0]["my_assigned_item_names"] == [
        "Sleeper Seat 42",
    ]
    assert [d["session_id"] for d in body["pending_variable_bills"]] == [
        S_SUB_VAR_DRAFT,
    ]
    assert [s["session_id"] for s in body["host_reviewing_sessions"]] == [S_HOST_REVIEW]
    assert len(body["overdue_subscriptions"]) == 1
    assert body["overdue_subscription_nudges"][S_SUB_OVERDUE] == "day_3"
    assert [s["session_id"] for s in body["pay_later_sessions"]] == [S_PAY_LATER]
    assert [s["session_id"] for s in body["unpaid_sessions"]] == [S_UNPAID_FOOD]
    assert [s["session_id"] for s in body["awaiting_confirmation_sessions"]] == [
        S_PENDING_OUT,
    ]
    assert [s["session_id"] for s in body["live_sessions"]] == [S_ACTIVE_EST]
    assert [s["session_id"] for s in body["draft_sessions"]] == [S_HOST_DRAFT]
    assert len(body["upcoming_subscriptions"]) == 1
    assert body["total_history_count"] == 14


@pytest.mark.asyncio
async def test_activity_history_pagination_and_invalid_cursor() -> None:
    page_rows = [
        _session_row(S_UNPAID_FOOD, "Dinner 1", updated_at=NOW),
        _session_row(S_PAY_LATER, "Lunch 2", updated_at=NOW - timedelta(hours=1)),
        _session_row(S_PENDING_OUT, "Trip 3", updated_at=NOW - timedelta(hours=2)),
    ]
    app.dependency_overrides[get_current_user_id] = lambda: USER_A
    try:
        with (
            patch("app.services.activity_service.get_db_connection", _mock_db_cm()),
            patch(
                "app.repositories.activity_repo.list_user_sessions_history",
                AsyncMock(return_value=page_rows),
            ) as mock_hist,
            patch(
                "app.repositories.activity_repo.list_participants_for_sessions",
                AsyncMock(return_value=[]),
            ),
            patch(
                "app.repositories.activity_repo.list_visible_settlements_for_sessions",
                AsyncMock(return_value=[]),
            ),
            patch(
                "app.repositories.activity_repo.list_session_ids_with_transfers",
                AsyncMock(return_value=set()),
            ),
            patch(
                "app.repositories.activity_repo.list_latest_nudges_for_sessions",
                AsyncMock(return_value={}),
            ),
            patch(
                "app.repositories.activity_repo.list_assigned_travel_item_names",
                AsyncMock(return_value={}),
            ),
        ):
            transport = ASGITransport(app=app)
            async with AsyncClient(
                transport=transport, base_url="http://test",
            ) as client:
                resp = await client.get(
                    "/v1/activity/history",
                    params={"status": "unpaid", "category": "food", "limit": 2},
                )
                bad = await client.get(
                    "/v1/activity/history",
                    params={"cursor": "bad!!!cursor"},
                )
    finally:
        app.dependency_overrides.clear()

    assert resp.status_code == 200
    data = resp.json()
    assert data["has_more"] is True
    assert len(data["items"]) == 2
    assert data["next_cursor"] is not None
    assert (
        mock_hist.call_args.kwargs["include_events"] == settings.enable_events_feature
    )
    assert mock_hist.call_args.kwargs["status_filter"] == "unpaid"
    assert mock_hist.call_args.kwargs["category_filter"] == "food"
    assert bad.status_code == 422
