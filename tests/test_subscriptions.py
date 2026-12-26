"""Unit, property, API/service, and static SQL migration tests for Phase 3 Subscriptions."""

import uuid
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from datetime import date
from pathlib import Path
from typing import Any
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from httpx import ASGITransport, AsyncClient

from app.core.config import settings
from app.core.security.auth import get_current_user_id
from app.domain.subscriptions import (
    calculate_subscription_split,
    compute_next_run_date,
    format_cycle_key,
)
from app.main import app
from app.schemas.subscriptions import (
    CreateTemplateRequest,
    RecurringMemberInput,
)

HOST_ID = "00000000-0000-0000-0000-000000000101"
MEMBER_ID = "00000000-0000-0000-0000-000000000102"
OUTSIDER_ID = "00000000-0000-0000-0000-000000000103"
TPL_ID = "11111111-1111-1111-1111-111111111101"
SESS_1 = "22222222-2222-2222-2222-222222222201"
SESS_2 = "22222222-2222-2222-2222-222222222202"
P_HOST = "33333333-3333-3333-3333-333333333301"
P_MEM = "33333333-3333-3333-3333-333333333302"
ITEM_1 = "44444444-4444-4444-4444-444444444401"


# ---------------------------------------------------------------------------
# 1. Pure Domain Engine Tests
# ---------------------------------------------------------------------------


def test_compute_next_run_date_prevents_month_end_drift() -> None:
    """A bill on the 31st clamps to Feb 28/29 and snaps back to Mar 31."""
    jan31 = date(2027, 1, 31)
    feb28 = compute_next_run_date(jan31, "monthly", 31)
    assert feb28 == date(2027, 2, 28)
    mar31 = compute_next_run_date(feb28, "monthly", 31)
    assert mar31 == date(2027, 3, 31)

    # Leap year 2028
    assert compute_next_run_date(date(2028, 1, 31), "monthly", 31) == date(2028, 2, 29)
    assert compute_next_run_date(date(2028, 2, 29), "monthly", 31) == date(2028, 3, 31)

    # Bimonthly, quarterly, yearly
    assert compute_next_run_date(date(2026, 12, 31), "bimonthly", 31) == date(2027, 2, 28)
    assert compute_next_run_date(date(2026, 11, 30), "quarterly", 30) == date(2027, 2, 28)
    assert compute_next_run_date(date(2028, 2, 29), "yearly", 29) == date(2029, 2, 28)


def test_compute_next_run_date_invalid_inputs() -> None:
    with pytest.raises(ValueError, match="invalid_cadence"):
        compute_next_run_date(date(2026, 1, 1), "weekly", 1)
    with pytest.raises(ValueError, match="invalid_billing_day"):
        compute_next_run_date(date(2026, 1, 1), "monthly", 32)


def test_format_cycle_key() -> None:
    assert format_cycle_key(date(2026, 12, 15), "monthly") == "2026-12"
    assert format_cycle_key(date(2027, 1, 5), "bimonthly") == "2027-01"
    assert format_cycle_key(date(2026, 10, 1), "quarterly") == "2026-Q4"
    assert format_cycle_key(date(2026, 2, 1), "quarterly") == "2026-Q1"
    assert format_cycle_key(date(2027, 6, 1), "yearly") == "2027"
    with pytest.raises(ValueError, match="invalid_cadence"):
        format_cycle_key(date(2026, 1, 1), "daily")


def test_calculate_subscription_split_modes() -> None:
    # Equal split with deterministic UUID tie-break (64900 / 3)
    eq = calculate_subscription_split(
        64900,
        "equal",
        [(P_HOST, "equal", 1), (P_MEM, "equal", 1), ("33333333-3333-3333-3333-333333333303", "equal", 1)],
    )
    assert sum(eq.values()) == 64900
    assert eq[P_HOST] == 21634
    assert eq[P_MEM] == 21633

    # Weighted split (room ratios 40/30/30 on ₹10,000)
    wt = calculate_subscription_split(
        1_000_000,
        "weight",
        [(P_HOST, "weight", 40), (P_MEM, "weight", 30), ("33333333-3333-3333-3333-333333333303", "weight", 30)],
    )
    assert wt[P_HOST] == 400_000
    assert wt[P_MEM] == 300_000
    assert sum(wt.values()) == 1_000_000

    # Pro-rata days stayed (0 weight receives 0)
    pr = calculate_subscription_split(
        90000,
        "weight",
        [(P_HOST, "weight", 30), (P_MEM, "weight", 15), ("33333333-3333-3333-3333-333333333303", "weight", 0)],
    )
    assert pr == {P_HOST: 60000, P_MEM: 30000, "33333333-3333-3333-3333-333333333303": 0}

    # Fixed paise exact match
    fx = calculate_subscription_split(
        50000,
        "fixed_paise",
        [(P_HOST, "fixed_paise", 30000), (P_MEM, "fixed_paise", 20000)],
    )
    assert fx == {P_HOST: 30000, P_MEM: 20000}

    with pytest.raises(ValueError, match="fixed_shares_do_not_match_total"):
        calculate_subscription_split(
            50000,
            "fixed_paise",
            [(P_HOST, "fixed_paise", 20000), (P_MEM, "fixed_paise", 20000)],
        )
    with pytest.raises(ValueError, match="invalid_weights"):
        calculate_subscription_split(
            10000,
            "weight",
            [(P_HOST, "weight", 0), (P_MEM, "weight", 0)],
        )
    with pytest.raises(ValueError, match="total_out_of_range"):
        calculate_subscription_split(0, "equal", [(P_HOST, "equal", 1)])


def test_calculate_subscription_split_deterministic_random_invariants() -> None:
    """Randomized invariant checks (sum exact, non-negative, zero-weight=0)."""
    import random

    rng = random.Random(20261226)
    for _ in range(120):
        count = rng.randint(1, 30)
        total = rng.randint(1, 10_000_000)
        pids = [str(uuid.UUID(int=rng.getrandbits(128))) for _ in range(count)]
        weights = [rng.randint(0, 100) for _ in range(count)]
        if sum(weights) == 0:
            weights[0] = 1
        result = calculate_subscription_split(
            total,
            "weight",
            [(p, "weight", w) for p, w in zip(pids, weights, strict=True)],
        )
        assert sum(result.values()) == total
        assert all(v >= 0 for v in result.values())
        for p, w in zip(pids, weights, strict=True):
            if w == 0:
                assert result[p] == 0


# ---------------------------------------------------------------------------
# 2. DTO Validation Parity Tests
# ---------------------------------------------------------------------------


def test_template_dto_validation_rules() -> None:
    with pytest.raises(ValueError, match="default_amount_paise"):
        CreateTemplateRequest(
            title="Netflix",
            mode="fixed",
            billing_day=5,
            members=[RecurringMemberInput(display_name="Host", is_host=True)],
        )
    with pytest.raises(ValueError, match="fixed_paise"):
        CreateTemplateRequest(
            title="KSEB",
            mode="variable",
            split_rule="fixed_paise",
            billing_day=5,
            members=[RecurringMemberInput(display_name="Host", is_host=True)],
        )
    with pytest.raises(ValueError, match="sum exactly"):
        CreateTemplateRequest(
            title="Rent",
            mode="fixed",
            split_rule="fixed_paise",
            default_amount_paise=100000,
            billing_day=1,
            members=[
                RecurringMemberInput(display_name="A", rule="fixed_paise", share_value=40000, is_host=True),
                RecurringMemberInput(display_name="B", rule="fixed_paise", share_value=50000),
            ],
        )
    # Non-draft requires payout_method
    with pytest.raises(ValueError, match="payout UPI method"):
        CreateTemplateRequest(
            title="Netflix",
            mode="fixed",
            default_amount_paise=64900,
            billing_day=5,
            members=[RecurringMemberInput(display_name="Host", is_host=True)],
        )
    # Draft allows missing amount and missing payout_method
    draft_req = CreateTemplateRequest(
        title="Netflix Draft",
        mode="fixed",
        billing_day=5,
        is_draft=True,
        members=[RecurringMemberInput(display_name="Host", is_host=True)],
    )
    assert draft_req.is_draft is True
    assert draft_req.default_amount_paise is None
    assert draft_req.payout_method is None
    # "maid" icon_key is removed and rejected
    with pytest.raises(ValueError, match="icon_key"):
        CreateTemplateRequest(
            title="Help",
            icon_key="maid",  # type: ignore[arg-type]
            mode="variable",
            billing_day=5,
            is_draft=True,
            members=[RecurringMemberInput(display_name="Host", is_host=True)],
        )


# ---------------------------------------------------------------------------
# 3. FastAPI HTTP & Service Layer Tests
# ---------------------------------------------------------------------------


def _fake_db_ctx() -> Any:
    conn = MagicMock()
    conn.execute = AsyncMock()
    conn.fetch = AsyncMock(return_value=[])
    conn.fetchrow = AsyncMock(return_value=None)
    conn.fetchval = AsyncMock(return_value=0)

    @asynccontextmanager
    async def _tx() -> AsyncGenerator[MagicMock]:
        yield conn

    conn.transaction = _tx

    @asynccontextmanager
    async def _get_conn() -> AsyncGenerator[MagicMock]:
        yield conn

    return conn, _get_conn


def _sample_template(
    *,
    mode: str = "fixed",
    split_rule: str = "equal",
    default_amount_paise: int | None = 64900,
    host_id: str = HOST_ID,
) -> dict[str, Any]:
    return {
        "id": TPL_ID,
        "host_id": host_id,
        "title": "Netflix 4K" if mode == "fixed" else "KSEB Electricity",
        "icon_key": "streaming" if mode == "fixed" else "electricity",
        "mode": mode,
        "split_rule": split_rule,
        "default_amount_paise": default_amount_paise,
        "cadence": "monthly",
        "billing_day": 31,
        "next_run_date": date(2026, 12, 31),
        "is_active": True,
        "is_draft": False,
        "created_at": None,
        "updated_at": None,
    }


def _sample_members() -> list[dict[str, Any]]:
    return [
        {
            "id": P_HOST,
            "template_id": TPL_ID,
            "user_id": HOST_ID,
            "role": "host",
            "display_name": "Alice",
            "phone_number_bidx": None,
            "rule": "equal",
            "share_value": 1,
            "is_active": True,
        },
        {
            "id": P_MEM,
            "template_id": TPL_ID,
            "user_id": MEMBER_ID,
            "role": "participant",
            "display_name": "Bob",
            "phone_number_bidx": None,
            "rule": "equal",
            "share_value": 1,
            "is_active": True,
        },
    ]


@pytest.mark.asyncio
async def test_cron_endpoint_auth_and_execution() -> None:
    app.dependency_overrides.clear()
    with patch.object(settings, "cron_shared_secret", "super-secret-cron-token"):
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            # Missing header -> 401
            r1 = await client.post("/internal/cron/process-subscriptions", json={})
            assert r1.status_code == 401

            # Wrong secret -> 401
            r2 = await client.post(
                "/internal/cron/process-subscriptions",
                headers={"Authorization": "Bearer wrong-token"},
                json={},
            )
            assert r2.status_code == 401

            # Valid secret -> 200
            _conn, get_conn = _fake_db_ctx()
            due_fixed = _sample_template(mode="fixed", default_amount_paise=64900)
            due_var = {**_sample_template(mode="variable", default_amount_paise=None), "id": "11111111-1111-1111-1111-111111111102"}
            with (
                patch("app.services.subscriptions_service.get_db_connection", get_conn),
                patch(
                    "app.repositories.subscriptions_repo.list_due_templates_for_cron",
                    AsyncMock(return_value=[due_fixed, due_var]),
                ),
                patch(
                    "app.services.subscriptions_service.spawn_cycle_for_template",
                    AsyncMock(side_effect=[("fixed", SESS_1), ("variable", SESS_2)]),
                ),
                patch(
                    "app.repositories.subscriptions_repo.list_overdue_unpaid_for_nudge",
                    AsyncMock(side_effect=[[(SESS_1, P_MEM)], []]),
                ),
                patch(
                    "app.repositories.subscriptions_repo.insert_nudges_idempotent",
                    AsyncMock(side_effect=[1, 0]),
                ),
            ):
                r3 = await client.post(
                    "/internal/cron/process-subscriptions",
                    headers={"Authorization": "Bearer super-secret-cron-token"},
                    json={"as_of_date": "2026-12-31"},
                )
            assert r3.status_code == 200
            data = r3.json()
            assert data["processed_templates"] == 2
            assert data["spawned_fixed"] == 1
            assert data["spawned_variable"] == 1
            assert data["nudges_day_3"] == 1


@pytest.mark.asyncio
async def test_create_get_update_template_and_authz() -> None:
    app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
    _conn, get_conn = _fake_db_ctx()
    tpl = _sample_template()
    members = _sample_members()
    try:
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.idempotency_repo.get_idempotency_record", AsyncMock(return_value=None)),
            patch("app.repositories.idempotency_repo.save_idempotency_record", AsyncMock()),
            patch("app.repositories.subscriptions_repo.count_host_templates", AsyncMock(return_value=0)),
            patch("app.repositories.subscriptions_repo.create_template", AsyncMock(return_value=tpl)),
            patch("app.repositories.subscriptions_repo.lookup_user_ids_by_phone_bidx", AsyncMock(return_value={})),
            patch("app.repositories.subscriptions_repo.bulk_insert_template_members", AsyncMock(return_value=members)),
            patch("app.services.subscriptions_service._encrypt_and_store_template_payout", AsyncMock(return_value="al***@okaxis")),
            patch("app.repositories.subscriptions_repo.list_cycles_for_template", AsyncMock(return_value=[])),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                # Missing payout_method on non-draft create -> 422
                r_no_payout = await client.post(
                    "/v1/subscriptions/templates",
                    headers={"Idempotency-Key": "create-key-no-payout"},
                    json={
                        "title": "Netflix 4K",
                        "icon_key": "streaming",
                        "mode": "fixed",
                        "split_rule": "equal",
                        "default_amount_paise": 64900,
                        "cadence": "monthly",
                        "billing_day": 31,
                        "members": [
                            {"display_name": "Alice", "is_host": True},
                            {"display_name": "Bob"},
                        ],
                    },
                )
                assert r_no_payout.status_code == 422

                resp = await client.post(
                    "/v1/subscriptions/templates",
                    headers={"Idempotency-Key": "create-key-1"},
                    json={
                        "title": "Netflix 4K",
                        "icon_key": "streaming",
                        "mode": "fixed",
                        "split_rule": "equal",
                        "default_amount_paise": 64900,
                        "cadence": "monthly",
                        "billing_day": 31,
                        "payout_method": {"method_type": "upi_id", "value": "alice@okaxis"},
                        "members": [
                            {"display_name": "Alice", "is_host": True},
                            {"display_name": "Bob"},
                        ],
                    },
                )
        assert resp.status_code == 201
        assert resp.json()["template"]["title"] == "Netflix 4K"

        # Outsider cannot read foreign template -> 404
        app.dependency_overrides[get_current_user_id] = lambda: OUTSIDER_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.get_template_by_id", AsyncMock(return_value=tpl)),
            patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=members)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_out = await client.get(f"/v1/subscriptions/templates/{TPL_ID}")
        assert r_out.status_code == 404

        # Non-host member cannot update template -> 403
        app.dependency_overrides[get_current_user_id] = lambda: MEMBER_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=tpl)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_forbid = await client.patch(
                    f"/v1/subscriptions/templates/{TPL_ID}",
                    json={"title": "Hacked"},
                )
        assert r_forbid.status_code == 403
    finally:
        app.dependency_overrides.clear()


@pytest.mark.asyncio
async def test_finalize_variable_cycle_and_override_payer() -> None:
    app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
    _conn, get_conn = _fake_db_ctx()
    draft_session = {
        "id": SESS_1,
        "host_id": HOST_ID,
        "title": "KSEB Electricity (2026-12)",
        "category": "subscription",
        "template_id": TPL_ID,
        "cycle_key": "2026-12",
        "status": "draft",
        "total_paise": 0,
    }
    participants = [
        {"id": P_HOST, "user_id": HOST_ID, "role": "host", "display_name": "Alice"},
        {"id": P_MEM, "user_id": MEMBER_ID, "role": "participant", "display_name": "Bob"},
    ]
    try:
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.sessions_repo.lock_session_for_update", AsyncMock(return_value=draft_session)),
            patch("app.repositories.sessions_repo.list_participants", AsyncMock(return_value=participants)),
            patch("app.repositories.subscriptions_repo.get_template_by_id", AsyncMock(return_value=_sample_template(mode="variable", default_amount_paise=None))),
            patch("app.repositories.subscriptions_repo.create_subscription_bill_item", AsyncMock(return_value={"id": ITEM_1})),
            patch("app.repositories.claims_repo.bulk_insert_host_claims", AsyncMock()),
            patch("app.repositories.settlements_repo.bulk_create_settlements", AsyncMock()),
            patch("app.services.subscriptions_service._copy_payout_to_session", AsyncMock()),
            patch("app.repositories.subscriptions_repo.insert_nudges_idempotent", AsyncMock(return_value=1)),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r = await client.post(
                    f"/v1/subscriptions/cycles/{SESS_1}/finalize-variable",
                    json={
                        "total_paise": 90000,
                        "weight_overrides": [
                            {"participant_id": P_HOST, "weight": 30},
                            {"participant_id": P_MEM, "weight": 15},
                        ],
                    },
                )
        assert r.status_code == 200
        assert r.json()["final_amounts"] == {P_HOST: 60000, P_MEM: 30000}

        # Payer override blocked once payment left unpaid -> 409
        finalized_session = {**draft_session, "status": "finalized", "total_paise": 90000}
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.sessions_repo.lock_session_for_update", AsyncMock(return_value=finalized_session)),
            patch("app.repositories.subscriptions_repo.get_template_by_id", AsyncMock(return_value=_sample_template())),
            patch("app.repositories.settlements_repo.count_non_host_active_settlements", AsyncMock(return_value=1)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_block = await client.post(
                    f"/v1/subscriptions/cycles/{SESS_1}/override-payer",
                    json={"new_payer_participant_id": P_MEM},
                )
        assert r_block.status_code == 409

        # Payer override succeeds while unpaid
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.sessions_repo.lock_session_for_update", AsyncMock(return_value=finalized_session)),
            patch("app.repositories.subscriptions_repo.get_template_by_id", AsyncMock(return_value=_sample_template())),
            patch("app.repositories.settlements_repo.count_non_host_active_settlements", AsyncMock(return_value=0)),
            patch("app.repositories.sessions_repo.list_participants", AsyncMock(return_value=participants)),
            patch("app.services.subscriptions_service._copy_payout_to_session", AsyncMock()),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_ok = await client.post(
                    f"/v1/subscriptions/cycles/{SESS_1}/override-payer",
                    json={"new_payer_participant_id": P_MEM},
                )
        assert r_ok.status_code == 200
        assert r_ok.json()["is_payer_overridden"] is True
        assert r_ok.json()["template_host_id"] == HOST_ID
        assert r_ok.json()["new_host_id"] == MEMBER_ID
    finally:
        app.dependency_overrides.clear()


@pytest.mark.asyncio
async def test_combined_overdue_bundle_and_mixed_host_reject() -> None:
    app.dependency_overrides[get_current_user_id] = lambda: MEMBER_ID
    _conn, get_conn = _fake_db_ctx()
    s1 = {"id": SESS_1, "host_id": HOST_ID, "category": "subscription", "status": "finalized", "cycle_key": "2026-10", "title": "Netflix (2026-10)"}
    s2 = {"id": SESS_2, "host_id": HOST_ID, "category": "subscription", "status": "finalized", "cycle_key": "2026-11", "title": "Netflix (2026-11)"}
    try:
        # Mixed hosts rejected with 409
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_sessions_ordered", AsyncMock(return_value=[s1, {**s2, "host_id": OUTSIDER_ID}])),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_mix = await client.post(
                    "/v1/subscriptions/overdue/payment-intent",
                    json={"session_ids": [SESS_1, SESS_2]},
                )
        assert r_mix.status_code == 409

        # Same host returns exact summed amount
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_sessions_ordered", AsyncMock(return_value=[s1, s2])),
            patch("app.repositories.sessions_repo.get_participant", AsyncMock(return_value={"id": P_MEM, "role": "participant"})),
            patch("app.repositories.settlements_repo.get_settlement", AsyncMock(return_value={"final_amount_paise": 19900, "pay_status": "unpaid"})),
            patch("app.services.subscriptions_service._decrypt_latest_host_payout", AsyncMock(return_value=("upi_id", "alice@okaxis"))),
            patch("app.repositories.sessions_repo.list_participants", AsyncMock(return_value=[{"id": P_HOST, "role": "host", "display_name": "Alice"}])),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_ok = await client.post(
                    "/v1/subscriptions/overdue/payment-intent",
                    json={"session_ids": [SESS_1, SESS_2]},
                )
        assert r_ok.status_code == 200
        assert r_ok.json()["total_amount_paise"] == 39800
        assert r_ok.json()["formatted_amount"] == "398.00"
        assert r_ok.json()["payout_method_value"] == "alice@okaxis"

        # Non-host cannot confirm batch payments -> 403
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_sessions_ordered", AsyncMock(return_value=[s1])),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_forbid = await client.post(
                    "/v1/subscriptions/overdue/confirm",
                    json={
                        "action": "confirm_paid",
                        "items": [{"session_id": SESS_1, "participant_id": P_MEM}],
                    },
                )
        assert r_forbid.status_code == 403
    finally:
        app.dependency_overrides.clear()


@pytest.mark.asyncio
async def test_parse_utility_bill_and_hub() -> None:
    app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
    _conn, get_conn = _fake_db_ctx()
    try:
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.list_templates_for_user", AsyncMock(return_value=[_sample_template()])),
            patch("app.repositories.subscriptions_repo.list_unpaid_cycles_for_user", AsyncMock(return_value=[])),
            patch("app.repositories.subscriptions_repo.list_host_pending_subscription_cycles", AsyncMock(return_value=[])),
            patch("app.repositories.subscriptions_repo.list_pending_variable_drafts_for_host", AsyncMock(return_value=[])),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_hub = await client.get("/v1/subscriptions/hub")
        assert r_hub.status_code == 200
        assert len(r_hub.json()["templates"]) == 1

        # Utility bill scan returns mock extraction in test env
        draft = {"id": SESS_1, "host_id": HOST_ID, "category": "subscription", "status": "draft"}
        fake_jpeg = b"\xff\xd8\xff\xe0" + (b"\x00" * 64)
        async def _echo_parts(parts: Any, **_kwargs: Any) -> Any:
            return parts

        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.sessions_repo.get_session_by_id", AsyncMock(return_value=draft)),
            patch("app.integrations.gemini_subscription._prepare_parts", AsyncMock(side_effect=_echo_parts)),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_scan = await client.post(
                    f"/v1/subscriptions/cycles/{SESS_1}/parse-bill",
                    files=[("files", ("kseb.jpg", fake_jpeg, "image/jpeg"))],
                )
        assert r_scan.status_code == 200
        assert r_scan.json()["total_paise"] == 184200
        assert r_scan.json()["needs_review"] is True
    finally:
        app.dependency_overrides.clear()


# ---------------------------------------------------------------------------
# 4. Static SQL Migration Security Lint
# ---------------------------------------------------------------------------


def test_subscriptions_migration_static_security_lint() -> None:
    sql_path = Path("supabase/migrations/20261226000001_subscriptions_recurring.sql")
    raw = sql_path.read_text(encoding="utf-8")
    code = "\n".join(line for line in raw.splitlines() if not line.lstrip().startswith("--")).lower()

    assert "for all" not in code
    assert "phone_e164" not in code
    assert "numeric(" not in code
    assert "float" not in code
    assert "double precision" not in code
    assert "uq_sessions_template_cycle" in code
    assert "security definer" in code
    assert "set search_path to 'public', 'pg_temp'" in code
    for tbl in (
        "recurring_templates",
        "recurring_template_payout_methods",
        "recurring_members",
        "subscription_nudges",
    ):
        assert f"alter table public.{tbl} enable row level security;" in code
        assert f"alter table only public.{tbl} force row level security;" in code


# ---------------------------------------------------------------------------
# 5. Additional Coverage Tests (Service, Repo, Gemini Utility Parser)
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_spawn_cycle_fixed_variable_and_duplicate() -> None:
    from app.services import subscriptions_service

    conn, _ = _fake_db_ctx()
    fixed_tpl = _sample_template(mode="fixed", default_amount_paise=64900)
    members = _sample_members()
    participants = [
        {"id": P_HOST, "user_id": HOST_ID, "role": "host", "display_name": "Alice"},
        {"id": P_MEM, "user_id": MEMBER_ID, "role": "participant", "display_name": "Bob"},
    ]
    with (
        patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=members)),
        patch(
            "app.repositories.subscriptions_repo.create_spawned_subscription_session",
            AsyncMock(return_value={"id": SESS_1}),
        ),
        patch(
            "app.repositories.subscriptions_repo.bulk_insert_subscription_participants",
            AsyncMock(return_value=participants),
        ),
        patch(
            "app.repositories.subscriptions_repo.create_subscription_bill_item",
            AsyncMock(return_value={"id": ITEM_1}),
        ),
        patch("app.repositories.claims_repo.bulk_insert_host_claims", AsyncMock()),
        patch("app.repositories.settlements_repo.bulk_create_settlements", AsyncMock()),
        patch("app.services.subscriptions_service._copy_payout_to_session", AsyncMock()),
        patch("app.repositories.subscriptions_repo.insert_nudges_idempotent", AsyncMock(return_value=1)),
        patch("app.repositories.subscriptions_repo.advance_template_next_run_date", AsyncMock()) as mock_adv,
        patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
    ):
        outcome, sid = await subscriptions_service.spawn_cycle_for_template(
            conn, fixed_tpl, run_date=date(2026, 12, 31),
        )
    assert outcome == "fixed"
    assert sid == SESS_1
    mock_adv.assert_awaited_once_with(conn, TPL_ID, date(2027, 1, 31))

    # Duplicate cycle returns ("duplicate", None) and advances schedule
    with (
        patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=members)),
        patch("app.repositories.subscriptions_repo.create_spawned_subscription_session", AsyncMock(return_value=None)),
        patch("app.repositories.subscriptions_repo.advance_template_next_run_date", AsyncMock()) as mock_adv_dup,
    ):
        out_dup, sid_dup = await subscriptions_service.spawn_cycle_for_template(
            conn, fixed_tpl, run_date=date(2026, 12, 31),
        )
    assert out_dup == "duplicate"
    assert sid_dup is None
    mock_adv_dup.assert_awaited_once()

    # Variable cycle spawns draft and nudges host only
    var_tpl = _sample_template(mode="variable", default_amount_paise=None)
    with (
        patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=members)),
        patch("app.repositories.subscriptions_repo.create_spawned_subscription_session", AsyncMock(return_value={"id": SESS_2})),
        patch("app.repositories.subscriptions_repo.bulk_insert_subscription_participants", AsyncMock(return_value=participants)),
        patch("app.repositories.subscriptions_repo.insert_nudges_idempotent", AsyncMock(return_value=1)) as mock_nudge,
        patch("app.repositories.subscriptions_repo.advance_template_next_run_date", AsyncMock()),
        patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
    ):
        out_var, sid_var = await subscriptions_service.spawn_cycle_for_template(
            conn, var_tpl, run_date=date(2026, 12, 31),
        )
    assert out_var == "variable"
    assert sid_var == SESS_2
    assert mock_nudge.await_args is not None
    assert mock_nudge.await_args.args[1] == [(SESS_2, P_HOST, "variable_bill_due")]


@pytest.mark.asyncio
async def test_update_run_now_and_combined_mark_confirm() -> None:
    app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
    _conn, get_conn = _fake_db_ctx()
    tpl = _sample_template()
    members = _sample_members()
    try:
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=tpl)),
            patch("app.repositories.subscriptions_repo.update_template_fields", AsyncMock(return_value={**tpl, "title": "Netflix Pro", "is_active": False})),
            patch("app.repositories.subscriptions_repo.soft_replace_template_members", AsyncMock(return_value=members)),
            patch("app.repositories.subscriptions_repo.lookup_user_ids_by_phone_bidx", AsyncMock(return_value={})),
            patch("app.repositories.subscriptions_repo.get_template_payout_method", AsyncMock(return_value={"id": "pm-1"})),
            patch("app.repositories.subscriptions_repo.list_cycles_for_template", AsyncMock(return_value=[])),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_upd = await client.patch(
                    f"/v1/subscriptions/templates/{TPL_ID}",
                    json={
                        "title": "Netflix Pro",
                        "is_active": False,
                        "members": [{"id": P_HOST, "display_name": "Alice", "is_host": True}],
                    },
                )
        assert r_upd.status_code == 200
        assert r_upd.json()["template"]["title"] == "Netflix Pro"

        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.idempotency_repo.get_idempotency_record", AsyncMock(return_value=None)),
            patch("app.repositories.idempotency_repo.save_idempotency_record", AsyncMock()),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=tpl)),
            patch("app.services.subscriptions_service.spawn_cycle_for_template", AsyncMock(return_value=("fixed", SESS_1))),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_run = await client.post(
                    f"/v1/subscriptions/templates/{TPL_ID}/run-now",
                    headers={"Idempotency-Key": "run-now-1"},
                )
        assert r_run.status_code == 200
        assert r_run.json()["outcome"] == "fixed"

        # Confirm combined payments as host
        s1 = {"id": SESS_1, "host_id": HOST_ID, "category": "subscription", "status": "finalized"}
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.idempotency_repo.get_idempotency_record", AsyncMock(return_value=None)),
            patch("app.repositories.idempotency_repo.save_idempotency_record", AsyncMock()),
            patch("app.repositories.subscriptions_repo.lock_sessions_ordered", AsyncMock(return_value=[s1])),
            patch("app.repositories.settlements_repo.get_settlement_for_update", AsyncMock(return_value={"session_id": SESS_1, "pay_status": "pending"})),
            patch("app.repositories.settlements_repo.update_pay_status", AsyncMock()),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_conf = await client.post(
                    "/v1/subscriptions/overdue/confirm",
                    headers={"Idempotency-Key": "conf-1"},
                    json={
                        "action": "confirm_paid",
                        "items": [{"session_id": SESS_1, "participant_id": P_MEM}],
                    },
                )
        assert r_conf.status_code == 200
        assert r_conf.json()["pay_status"] == "paid"

        # Mark combined payments pending as member
        app.dependency_overrides[get_current_user_id] = lambda: MEMBER_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.idempotency_repo.get_idempotency_record", AsyncMock(return_value=None)),
            patch("app.repositories.idempotency_repo.save_idempotency_record", AsyncMock()),
            patch("app.repositories.subscriptions_repo.lock_sessions_ordered", AsyncMock(return_value=[s1])),
            patch("app.repositories.sessions_repo.get_participant", AsyncMock(return_value={"id": P_MEM, "role": "participant"})),
            patch("app.repositories.settlements_repo.get_settlement_for_update", AsyncMock(return_value={"final_amount_paise": 19900, "pay_status": "unpaid"})),
            patch("app.repositories.settlements_repo.update_pay_preference", AsyncMock()),
            patch("app.repositories.settlements_repo.update_pay_status", AsyncMock()),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_pend = await client.post(
                    "/v1/subscriptions/overdue/mark-pending",
                    headers={"Idempotency-Key": "pend-1"},
                    json={"session_ids": [SESS_1]},
                )
        assert r_pend.status_code == 200
        assert r_pend.json()["pay_status"] == "pending"

        # Overdue summary GET
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.list_unpaid_cycles_for_user", AsyncMock(return_value=[{"session_id": SESS_1, "template_id": TPL_ID, "template_title": "Netflix", "icon_key": "streaming", "cycle_key": "2026-10", "host_id": HOST_ID, "host_display_name": "Alice", "amount_paise": 19900, "pay_status": "unpaid"}])),
            patch("app.repositories.subscriptions_repo.list_host_pending_subscription_cycles", AsyncMock(return_value=[{"session_id": SESS_2, "participant_id": P_MEM, "template_title": "WiFi", "cycle_key": "2026-11", "member_user_id": MEMBER_ID, "member_display_name": "Bob", "amount_paise": 25000}])),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_ov = await client.get("/v1/subscriptions/overdue")
        assert r_ov.status_code == 200
        assert r_ov.json()["overdue_by_host"][0]["total_amount_paise"] == 19900
        assert r_ov.json()["host_pending_by_member"][0]["total_amount_paise"] == 25000
    finally:
        app.dependency_overrides.clear()


@pytest.mark.asyncio
async def test_subscriptions_repo_queries_and_batching() -> None:
    from app.repositories import subscriptions_repo

    conn, _ = _fake_db_ctx()
    conn.fetchrow = AsyncMock(return_value=_sample_template())
    conn.fetchval = AsyncMock(return_value=2)
    conn.fetch = AsyncMock(return_value=[])

    assert await subscriptions_repo.count_host_templates(conn, HOST_ID) == 2
    assert await subscriptions_repo.get_template_by_id(conn, TPL_ID) is not None
    assert await subscriptions_repo.lock_template_for_update(conn, TPL_ID) is not None
    await subscriptions_repo.advance_template_next_run_date(conn, TPL_ID, date(2027, 1, 31))
    await subscriptions_repo.upsert_template_payout_method(conn, TPL_ID, "upi_id", b"enc", "b" * 64)
    assert await subscriptions_repo.get_template_payout_method(conn, TPL_ID) is not None
    await subscriptions_repo.list_template_members(conn, TPL_ID, active_only=True)
    await subscriptions_repo.list_templates_for_user(conn, HOST_ID)
    await subscriptions_repo.list_due_templates_for_cron(conn, date(2026, 12, 31))
    await subscriptions_repo.list_cycles_for_template(conn, TPL_ID, HOST_ID)
    await subscriptions_repo.list_pending_variable_drafts_for_host(conn, HOST_ID)
    await subscriptions_repo.create_spawned_subscription_session(
        conn, host_id=HOST_ID, template_id=TPL_ID, cycle_key="2026-12", title="T", total_paise=100, status="finalized",
    )
    await subscriptions_repo.bulk_insert_subscription_participants(conn, SESS_1, _sample_members())
    await subscriptions_repo.create_subscription_bill_item(conn, SESS_1, "T", 100)
    await subscriptions_repo.list_unpaid_cycles_for_user(conn, MEMBER_ID)
    await subscriptions_repo.list_host_pending_subscription_cycles(conn, HOST_ID)
    await subscriptions_repo.lock_sessions_ordered(conn, [SESS_2, SESS_1])
    assert conn.fetch.await_args is not None
    assert conn.fetch.await_args.args[1] == [SESS_1, SESS_2]
    await subscriptions_repo.lookup_user_ids_by_phone_bidx(conn, ["b" * 64])
    assert await subscriptions_repo.insert_nudges_idempotent(conn, [(SESS_1, P_MEM, "day_3")]) == 0
    await subscriptions_repo.list_overdue_unpaid_for_nudge(conn, min_days_elapsed=3, nudge_kind="day_3")
    await subscriptions_repo.soft_replace_template_members(conn, TPL_ID, _sample_members())
    assert await subscriptions_repo.bulk_insert_template_members(conn, TPL_ID, []) == []


@pytest.mark.asyncio
async def test_soft_replace_template_members_deduplicates_host_and_user_without_id() -> None:
    """Draft auto-saves without member `id` must update host/user row, never pause & duplicate."""
    from app.repositories import subscriptions_repo

    conn, _ = _fake_db_ctx()
    existing_rows = [
        {
            "id": P_HOST,
            "template_id": TPL_ID,
            "user_id": HOST_ID,
            "role": "host",
            "display_name": "@deva.kesu",
            "phone_number_bidx": None,
            "rule": "equal",
            "share_value": 1,
            "is_active": True,
        },
        {
            "id": P_MEM,
            "template_id": TPL_ID,
            "user_id": MEMBER_ID,
            "role": "participant",
            "display_name": "Bob",
            "phone_number_bidx": None,
            "rule": "equal",
            "share_value": 1,
            "is_active": True,
        },
    ]
    incoming_without_ids = [
        {
            "id": None,
            "user_id": HOST_ID,
            "role": "host",
            "display_name": "@deva.kesu",
            "phone_number_bidx": None,
            "rule": "equal",
            "share_value": 1,
        },
        {
            "id": None,
            "user_id": MEMBER_ID,
            "role": "participant",
            "display_name": "Bob Updated",
            "phone_number_bidx": None,
            "rule": "equal",
            "share_value": 1,
        },
    ]
    with (
        patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=existing_rows)),
        patch("app.repositories.subscriptions_repo.bulk_insert_template_members", AsyncMock()) as mock_insert,
    ):
        await subscriptions_repo.soft_replace_template_members(conn, TPL_ID, incoming_without_ids)

    mock_insert.assert_not_awaited()
    # Only the bulk UPDATE query runs (no deactivate UPDATE!)
    assert conn.execute.await_count == 1
    assert "set display_name" in conn.execute.await_args.args[0].lower()


@pytest.mark.asyncio
async def test_soft_replace_preserves_concurrently_joined_member_when_removed_ids_passed() -> None:
    """Draft -> Live publish with explicit `removed_member_ids` must keep newly joined members."""
    from app.repositories import subscriptions_repo

    joined_id = "33333333-3333-3333-3333-333333333388"
    conn, _ = _fake_db_ctx()
    existing_rows = [
        {
            "id": P_HOST,
            "template_id": TPL_ID,
            "user_id": HOST_ID,
            "role": "host",
            "display_name": "Host",
            "phone_number_bidx": None,
            "rule": "equal",
            "share_value": 1,
            "is_active": True,
        },
        {
            "id": joined_id,
            "template_id": TPL_ID,
            "user_id": MEMBER_ID,
            "role": "participant",
            "display_name": "JoinedFriend",
            "phone_number_bidx": None,
            "rule": "equal",
            "share_value": 1,
            "is_active": True,
        },
    ]
    host_only_incoming = [
        {
            "id": P_HOST,
            "user_id": HOST_ID,
            "role": "host",
            "display_name": "Host",
            "phone_number_bidx": None,
            "rule": "equal",
            "share_value": 1,
        },
    ]

    # Empty removed_member_ids -> JoinedFriend is preserved (NO deactivate UPDATE!)
    with (
        patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=existing_rows)),
        patch("app.repositories.subscriptions_repo.bulk_insert_template_members", AsyncMock()) as mock_insert,
    ):
        await subscriptions_repo.soft_replace_template_members(
            conn,
            TPL_ID,
            host_only_incoming,
            removed_member_ids=set(),
        )
    mock_insert.assert_not_awaited()
    assert conn.execute.await_count == 1
    assert "set is_active = false" not in conn.execute.await_args.args[0].lower()

    # Explicit removal deactivates ONLY the explicitly removed non-host member
    conn2, _ = _fake_db_ctx()
    with (
        patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=existing_rows)),
        patch("app.repositories.subscriptions_repo.bulk_insert_template_members", AsyncMock()),
    ):
        await subscriptions_repo.soft_replace_template_members(
            conn2,
            TPL_ID,
            host_only_incoming,
            removed_member_ids={joined_id, P_HOST},
        )
    deactivate_sql = conn2.execute.await_args_list[0].args[0].lower()
    deactivate_ids = conn2.execute.await_args_list[0].args[2]
    assert "set is_active = false" in deactivate_sql
    assert deactivate_ids == [joined_id]


def test_subscriptions_realtime_migration_static_lint() -> None:
    sql_path = Path("supabase/migrations/20261226000003_subscriptions_realtime.sql")
    raw = sql_path.read_text(encoding="utf-8")
    code = "\n".join(line for line in raw.splitlines() if not line.lstrip().startswith("--")).lower()
    assert "supabase_realtime" in code
    assert "alter publication supabase_realtime add table public.recurring_templates;" in code
    assert "alter publication supabase_realtime add table public.recurring_members;" in code


@pytest.mark.asyncio
async def test_end_template_authz_revokes_invites_and_blocks_mutations() -> None:
    from datetime import UTC, datetime

    app.dependency_overrides[get_current_user_id] = lambda: MEMBER_ID
    _conn, get_conn = _fake_db_ctx()
    tpl = _sample_template()
    ended_at = datetime(2026, 12, 26, 13, 0, tzinfo=UTC)
    ended_tpl = {**tpl, "is_active": False, "is_draft": False, "ended_at": ended_at}
    try:
        # Non-host cannot end template -> 403
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=tpl)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_forbid = await client.post(f"/v1/subscriptions/templates/{TPL_ID}/end")
        assert r_forbid.status_code == 403

        # Host ends template -> 200, revokes invites, audits
        app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=tpl)),
            patch("app.repositories.subscriptions_repo.end_template_row", AsyncMock(return_value=ended_tpl)),
            patch("app.repositories.subscriptions_repo.revoke_active_template_invites", AsyncMock(return_value=3)) as mock_rev,
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()) as mock_audit,
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_ok = await client.post(f"/v1/subscriptions/templates/{TPL_ID}/end")
        assert r_ok.status_code == 200
        assert r_ok.json()["revoked_invites_count"] == 3
        mock_rev.assert_awaited_once()
        mock_audit.assert_awaited_once()

        # Ended template rejects edit & invite creation -> 409
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=ended_tpl)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_upd = await client.patch(f"/v1/subscriptions/templates/{TPL_ID}", json={"title": "Again"})
                r_inv = await client.post(f"/v1/subscriptions/templates/{TPL_ID}/invites")
        assert r_upd.status_code == 409
        assert r_inv.status_code == 409
    finally:
        app.dependency_overrides.clear()


def test_subscriptions_ended_at_migration_static_lint() -> None:
    sql_path = Path("supabase/migrations/20261226000004_subscriptions_ended_at.sql")
    raw = sql_path.read_text(encoding="utf-8")
    code = "\n".join(line for line in raw.splitlines() if not line.lstrip().startswith("--")).lower()
    assert "ended_at timestamptz" in code
    assert "recurring_templates_ended_inactive_chk" in code
    assert "ended_at is null" in code


@pytest.mark.asyncio
async def test_host_only_cannot_spawn_or_finalize_variable_cycle() -> None:
    from app.core.errors import ConflictError
    from app.services import subscriptions_service

    conn, get_conn = _fake_db_ctx()
    host_only_member = [
        {
            "id": P_HOST,
            "template_id": TPL_ID,
            "user_id": HOST_ID,
            "role": "host",
            "display_name": "Alice",
            "phone_number_bidx": None,
            "rule": "equal",
            "share_value": 1,
            "is_active": True,
        },
    ]
    with (
        patch(
            "app.repositories.subscriptions_repo.list_template_members",
            AsyncMock(return_value=host_only_member),
        ),
        pytest.raises(ConflictError, match="at least one other member"),
    ):
        await subscriptions_service.spawn_cycle_for_template(
            conn,
            _sample_template(),
            run_date=date(2026, 12, 31),
        )

    app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
    draft_session = {
        "id": SESS_1,
        "host_id": HOST_ID,
        "title": "KSEB (2026-12)",
        "category": "subscription",
        "template_id": TPL_ID,
        "cycle_key": "2026-12",
        "status": "draft",
        "total_paise": 0,
    }
    try:
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.sessions_repo.lock_session_for_update", AsyncMock(return_value=draft_session)),
            patch("app.repositories.sessions_repo.list_participants", AsyncMock(return_value=host_only_member)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r = await client.post(
                    f"/v1/subscriptions/cycles/{SESS_1}/finalize-variable",
                    json={"total_paise": 90000},
                )
        assert r.status_code == 409
    finally:
        app.dependency_overrides.clear()


@pytest.mark.asyncio
async def test_draft_publish_and_payout_required() -> None:
    """Draft templates can save without payout/amount; publishing requires payout."""
    app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
    _conn, get_conn = _fake_db_ctx()
    draft_tpl = {**_sample_template(default_amount_paise=None), "is_draft": True, "is_active": False}
    members = _sample_members()
    try:
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.idempotency_repo.get_idempotency_record", AsyncMock(return_value=None)),
            patch("app.repositories.idempotency_repo.save_idempotency_record", AsyncMock()),
            patch("app.repositories.subscriptions_repo.count_host_templates", AsyncMock(return_value=0)),
            patch("app.repositories.subscriptions_repo.create_template", AsyncMock(return_value=draft_tpl)),
            patch("app.repositories.subscriptions_repo.lookup_user_ids_by_phone_bidx", AsyncMock(return_value={})),
            patch("app.repositories.subscriptions_repo.bulk_insert_template_members", AsyncMock(return_value=members)),
            patch("app.repositories.subscriptions_repo.list_cycles_for_template", AsyncMock(return_value=[])),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_draft = await client.post(
                    "/v1/subscriptions/templates",
                    headers={"Idempotency-Key": "draft-create-1"},
                    json={
                        "title": "Spotify Family",
                        "icon_key": "music",
                        "mode": "fixed",
                        "split_rule": "equal",
                        "cadence": "monthly",
                        "billing_day": 5,
                        "is_draft": True,
                        "members": [{"display_name": "Alice", "is_host": True}],
                    },
                )
        assert r_draft.status_code == 201
        assert r_draft.json()["template"]["is_draft"] is True

        # Publishing draft without payout method -> 422
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value={**draft_tpl, "default_amount_paise": 17900})),
            patch("app.repositories.subscriptions_repo.get_template_payout_method", AsyncMock(return_value=None)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_pub_fail = await client.patch(
                    f"/v1/subscriptions/templates/{TPL_ID}",
                    json={"is_draft": False, "default_amount_paise": 17900},
                )
        assert r_pub_fail.status_code == 422

        # Publishing draft with payout method -> 200
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value={**draft_tpl, "default_amount_paise": 17900})),
            patch("app.repositories.subscriptions_repo.get_template_payout_method", AsyncMock(return_value={"id": "pm-1"})),
            patch("app.repositories.subscriptions_repo.update_template_fields", AsyncMock(return_value={**draft_tpl, "default_amount_paise": 17900, "is_draft": False, "is_active": True})),
            patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=members)),
            patch("app.services.subscriptions_service._encrypt_and_store_template_payout", AsyncMock(return_value="al***@okaxis")),
            patch("app.repositories.subscriptions_repo.list_cycles_for_template", AsyncMock(return_value=[])),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_pub_ok = await client.patch(
                    f"/v1/subscriptions/templates/{TPL_ID}",
                    json={
                        "is_draft": False,
                        "default_amount_paise": 17900,
                        "payout_method": {"method_type": "upi_id", "value": "alice@okaxis"},
                    },
                )
        assert r_pub_ok.status_code == 200
        assert r_pub_ok.json()["template"]["is_draft"] is False

        # Publishing draft with spawn_first_cycle_now=True spawns first cycle immediately
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value={**draft_tpl, "default_amount_paise": 17900})),
            patch("app.repositories.subscriptions_repo.get_template_payout_method", AsyncMock(return_value={"id": "pm-1"})),
            patch("app.repositories.subscriptions_repo.update_template_fields", AsyncMock(return_value={**draft_tpl, "default_amount_paise": 17900, "is_draft": False, "is_active": True})),
            patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=members)),
            patch("app.services.subscriptions_service.spawn_cycle_for_template", AsyncMock(return_value=("fixed", SESS_1))) as mock_spawn,
            patch("app.repositories.subscriptions_repo.get_template_by_id", AsyncMock(return_value={**draft_tpl, "default_amount_paise": 17900, "is_draft": False, "is_active": True})),
            patch("app.repositories.subscriptions_repo.list_cycles_for_template", AsyncMock(return_value=[])),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_spawn = await client.patch(
                    f"/v1/subscriptions/templates/{TPL_ID}",
                    json={
                        "is_draft": False,
                        "default_amount_paise": 17900,
                        "spawn_first_cycle_now": True,
                    },
                )
        assert r_spawn.status_code == 200
        mock_spawn.assert_awaited_once()
    finally:
        app.dependency_overrides.clear()


@pytest.mark.asyncio
async def test_template_invites_create_revoke_preview_join() -> None:
    app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
    _conn, get_conn = _fake_db_ctx()
    tpl = _sample_template()
    members = _sample_members()
    try:
        # Host creates invite -> 201
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=tpl)),
            patch("app.repositories.subscriptions_repo.revoke_active_template_invites", AsyncMock(return_value=1)),
            patch("app.repositories.subscriptions_repo.create_template_invite", AsyncMock(return_value={"id": "inv-1"})),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_inv = await client.post(
                    f"/v1/subscriptions/templates/{TPL_ID}/invites",
                    json={"revoke_previous": True},
                )
        assert r_inv.status_code == 201
        token = r_inv.json()["invite_token"]
        assert len(token) >= 24

        # Non-host cannot create or revoke invites -> 403
        app.dependency_overrides[get_current_user_id] = lambda: MEMBER_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=tpl)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_forbid = await client.post(f"/v1/subscriptions/templates/{TPL_ID}/invites")
                r_rev_forbid = await client.post(f"/v1/subscriptions/templates/{TPL_ID}/invites/revoke")
        assert r_forbid.status_code == 403
        assert r_rev_forbid.status_code == 403

        # Host revokes invites -> 200
        app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=tpl)),
            patch("app.repositories.subscriptions_repo.revoke_active_template_invites", AsyncMock(return_value=2)),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_rev = await client.post(f"/v1/subscriptions/templates/{TPL_ID}/invites/revoke")
        assert r_rev.status_code == 200
        assert r_rev.json()["revoked_count"] == 2

        # Invalid token preview -> 404
        app.dependency_overrides[get_current_user_id] = lambda: OUTSIDER_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.get_active_template_invite", AsyncMock(return_value=None)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_bad = await client.post(
                    "/v1/subscriptions/invites/preview",
                    json={"invite_token": token},
                )
        assert r_bad.status_code == 404

        # Valid preview -> 200
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.get_active_template_invite", AsyncMock(return_value={"template_id": TPL_ID})),
            patch("app.repositories.subscriptions_repo.get_template_by_id", AsyncMock(return_value=tpl)),
            patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=members)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_prev = await client.post(
                    "/v1/subscriptions/invites/preview",
                    json={"invite_token": token},
                )
        assert r_prev.status_code == 200
        assert r_prev.json()["title"] == "Netflix 4K"
        assert r_prev.json()["already_member"] is False

        # Outsider joins -> 200
        new_member_id = "33333333-3333-3333-3333-333333333309"
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.get_active_template_invite", AsyncMock(return_value={"template_id": TPL_ID})),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=tpl)),
            patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=members)),
            patch("app.repositories.subscriptions_repo.add_or_reactivate_template_member", AsyncMock(return_value=({"id": new_member_id}, False))),
            patch("app.repositories.audit_repo.record_audit_event", AsyncMock()),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_join = await client.post(
                    "/v1/subscriptions/join",
                    json={"invite_token": token, "display_name": "Charlie"},
                )
        assert r_join.status_code == 200
        assert r_join.json()["already_member"] is False
        assert r_join.json()["member_id"] == new_member_id

        # Existing member joins -> already_member True
        app.dependency_overrides[get_current_user_id] = lambda: MEMBER_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.get_active_template_invite", AsyncMock(return_value={"template_id": TPL_ID})),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=tpl)),
            patch("app.repositories.subscriptions_repo.list_template_members", AsyncMock(return_value=members)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_dup = await client.post(
                    "/v1/subscriptions/join",
                    json={"invite_token": token},
                )
        assert r_dup.status_code == 200
        assert r_dup.json()["already_member"] is True
    finally:
        app.dependency_overrides.clear()


def test_subscriptions_draft_and_invites_migration_static_security_lint() -> None:
    sql_path = Path("supabase/migrations/20261226000002_subscriptions_draft_and_invites.sql")
    raw = sql_path.read_text(encoding="utf-8")
    code = "\n".join(line for line in raw.splitlines() if not line.lstrip().startswith("--")).lower()

    assert "for all" not in code
    assert "phone_e164" not in code
    assert "numeric(" not in code
    assert "float" not in code
    assert "double precision" not in code
    assert "is_draft" in code
    assert "recurring_template_invites" in code
    assert "alter table public.recurring_template_invites enable row level security;" in code
    assert "alter table only public.recurring_template_invites force row level security;" in code
    assert "revoke all on public.recurring_template_invites from public, anon, authenticated;" in code
    assert "spliqo_api_recurring_template_invites_select" in code
    assert "spliqo_api_recurring_template_invites_insert" in code
    assert "spliqo_api_recurring_template_invites_update" in code
    assert "spliqo_api_recurring_template_invites_delete" in code


@pytest.mark.asyncio
async def test_gemini_utility_parser_extract_and_payload() -> None:
    from app.integrations.gemini import ReceiptUploadPart
    from app.integrations.gemini_subscription import (
        _build_utility_payload,
        _extract_utility_data,
        _normalize_metadata,
    )

    payload = _build_utility_payload([ReceiptUploadPart(data=b"\xff\xd8\xff\xe0", content_type="image/jpeg")])
    assert "contents" in payload
    parsed = _extract_utility_data(
        {
            "candidates": [
                {
                    "content": {
                        "parts": [
                            {
                                "text": '{"provider_name":"BESCOM","total_paise":145000,"billing_period":"Dec 2026","due_date":"2027-01-10","bill_metadata":[{"key":"Units","value":"210"}]}',
                            },
                        ],
                    },
                },
            ],
        },
    )
    assert parsed.total_paise == 145000
    meta = _normalize_metadata(parsed)
    assert meta["Billing Period"] == "Dec 2026"
    assert meta["Due Date"] == "2027-01-10"
    assert meta["Units"] == "210"


@pytest.mark.asyncio
async def test_delete_draft_template_authz_and_non_draft_reject() -> None:
    _conn, get_conn = _fake_db_ctx()
    draft_tpl = {**_sample_template(), "is_draft": True}
    live_tpl = {**_sample_template(), "is_draft": False}
    try:
        # Missing draft -> 404
        app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=None)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_missing = await client.delete(f"/v1/subscriptions/templates/{TPL_ID}")
        assert r_missing.status_code == 404

        # Non-host -> 403
        app.dependency_overrides[get_current_user_id] = lambda: MEMBER_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=draft_tpl)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_forbid = await client.delete(f"/v1/subscriptions/templates/{TPL_ID}")
        assert r_forbid.status_code == 403

        # Host deleting published (non-draft) template -> 409
        app.dependency_overrides[get_current_user_id] = lambda: HOST_ID
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=live_tpl)),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_live = await client.delete(f"/v1/subscriptions/templates/{TPL_ID}")
        assert r_live.status_code == 409

        # Host deleting draft -> 204 and writes audit event
        mock_delete = AsyncMock(return_value=True)
        mock_audit = AsyncMock()
        with (
            patch("app.services.subscriptions_service.get_db_connection", get_conn),
            patch("app.repositories.subscriptions_repo.lock_template_for_update", AsyncMock(return_value=draft_tpl)),
            patch("app.repositories.subscriptions_repo.delete_draft_template_row", mock_delete),
            patch("app.repositories.audit_repo.record_audit_event", mock_audit),
        ):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                r_ok = await client.delete(f"/v1/subscriptions/templates/{TPL_ID}")
        assert r_ok.status_code == 204
        mock_delete.assert_awaited_once()
        mock_audit.assert_awaited_once()
    finally:
        app.dependency_overrides.clear()

