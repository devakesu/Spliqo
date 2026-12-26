"""Tests for Phase 2 Travel Ride (Auto / Taxi / Self-Drive Fuel) domain, routing proxy, and API."""

import time
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from typing import Any
from unittest.mock import AsyncMock, MagicMock, patch

import httpx
import jwt
import pytest
from httpx import ASGITransport, AsyncClient

from app.core.config import settings
from app.domain.allocation import calculate_split
from app.domain.travel_ride import (
    RideStopInput,
    calculate_ride_legs,
    format_leg_name,
)
from app.integrations import routing
from app.main import app
from tests.conftest import TEST_EC_PRIVATE_KEY

HOST_ID = "00000000-0000-0000-0000-000000000001"
SESSION_ID = "10000000-0000-0000-0000-000000000010"


def _auth_header(user_id: str) -> dict[str, str]:
    now = int(time.time())
    token = jwt.encode(
        {
            "sub": user_id,
            "iss": f"{settings.supabase_url.rstrip('/')}/auth/v1",
            "aud": "authenticated",
            "iat": now,
            "nbf": now - 5,
            "exp": now + 3600,
        },
        TEST_EC_PRIVATE_KEY,
        algorithm="ES256",
        headers={"kid": "test-ec-key"},
    )
    return {"Authorization": f"Bearer {token}"}


def _mock_db_conn(conn: MagicMock) -> Any:
    @asynccontextmanager
    async def _ctx() -> AsyncGenerator[MagicMock]:
        yield conn

    return _ctx


def _make_conn() -> MagicMock:
    conn = MagicMock()
    tx = AsyncMock()
    tx.__aenter__ = AsyncMock(return_value=tx)
    tx.__aexit__ = AsyncMock(return_value=False)
    conn.transaction = MagicMock(return_value=tx)
    conn.execute = AsyncMock()
    conn.fetch = AsyncMock(return_value=[])
    conn.fetchval = AsyncMock(return_value=0)
    conn.fetchrow = AsyncMock(return_value=None)
    return conn


# ---------------------------------------------------------------------------
# Pure Domain: Shared Segment Math
# ---------------------------------------------------------------------------


def test_shared_segment_200_rupee_auto_example() -> None:
    """₹200 auto: 4 km (A, B, C) + 6 km (A, B) -> ₹80 / ₹120 -> A=8667, B=8667, C=2666."""
    stops = [
        RideStopInput(stop_order=0, label="Stop 1"),
        RideStopInput(
            stop_order=1,
            label="Stop 2",
            distance_from_prev_meters=4000,
            distance_source="manual",
        ),
        RideStopInput(
            stop_order=2,
            label="Stop 3",
            distance_from_prev_meters=6000,
            distance_source="manual",
        ),
    ]
    res = calculate_ride_legs(
        stops=stops,
        distance_mode="manual",
        base_fare_paise=20_000,
        fuel_paise=0,
        tolls_paise=0,
        other_charges_paise=0,
    )
    assert res.subtotal_paise == 20_000
    assert res.service_charge_paise == 0
    assert res.total_paise == 20_000
    assert [leg.price_paise for leg in res.legs] == [8000, 12_000]
    assert [leg.name for leg in res.legs] == ["Stop 1 → Stop 2", "Stop 2 → Stop 3"]

    # Plug directly into core Largest Remainder engine with canonical UUID tie-break.
    p_a = "00000000-0000-0000-0000-00000000000a"
    p_b = "00000000-0000-0000-0000-00000000000b"
    p_c = "00000000-0000-0000-0000-00000000000c"
    shares = calculate_split(
        items={"leg0": res.legs[0].price_paise, "leg1": res.legs[1].price_paise},
        claims={"leg0": [p_a, p_b, p_c], "leg1": [p_a, p_b]},
        participants=[p_a, p_b, p_c],
        subtotal_paise=res.subtotal_paise,
        total_paise=res.total_paise,
    )
    assert shares == {p_a: 8667, p_b: 8667, p_c: 2666}
    assert sum(shares.values()) == 20_000


def test_self_drive_fuel_plus_tolls_and_tolls_only_fallback() -> None:
    stops = [
        RideStopInput(stop_order=0, label="Home"),
        RideStopInput(
            stop_order=1,
            label="Airport",
            distance_from_prev_meters=35_000,
            distance_source="osrm",
        ),
    ]
    res = calculate_ride_legs(
        stops=stops,
        distance_mode="auto_route",
        base_fare_paise=0,
        fuel_paise=50_000,
        tolls_paise=12_000,
        other_charges_paise=5_000,
    )
    assert res.subtotal_paise == 50_000
    assert res.service_charge_paise == 17_000
    assert res.total_paise == 67_000

    tolls_only = calculate_ride_legs(
        stops=stops,
        distance_mode="auto_route",
        base_fare_paise=0,
        fuel_paise=0,
        tolls_paise=15_000,
        other_charges_paise=0,
    )
    assert tolls_only.subtotal_paise == 15_000
    assert tolls_only.service_charge_paise == 0
    assert tolls_only.total_paise == 15_000


def test_equal_legs_and_zero_paisa_guard() -> None:
    stops = [
        RideStopInput(stop_order=0, label="A"),
        RideStopInput(stop_order=1, label="B"),
        RideStopInput(stop_order=2, label="C"),
    ]
    eq = calculate_ride_legs(
        stops=stops,
        distance_mode="equal_legs",
        base_fare_paise=10_001,
        fuel_paise=0,
        tolls_paise=0,
        other_charges_paise=0,
    )
    assert [leg.price_paise for leg in eq.legs] == [5001, 5000]
    assert all(leg.distance_meters is None for leg in eq.legs)

    extreme_stops = [
        RideStopInput(stop_order=0, label="A"),
        RideStopInput(
            stop_order=1,
            label="B",
            distance_from_prev_meters=1,
            distance_source="manual",
        ),
        RideStopInput(
            stop_order=2,
            label="C",
            distance_from_prev_meters=1_000_000,
            distance_source="manual",
        ),
    ]
    guarded = calculate_ride_legs(
        stops=extreme_stops,
        distance_mode="manual",
        base_fare_paise=100,
        fuel_paise=0,
        tolls_paise=0,
        other_charges_paise=0,
    )
    assert all(leg.price_paise >= 1 for leg in guarded.legs)
    assert sum(leg.price_paise for leg in guarded.legs) == 100


def test_format_leg_name_truncates_cleanly() -> None:
    long_a = "Kempegowda International Airport Terminal 2 Departures Gate"
    long_b = "Electronic City Phase 1 Infosys Main Campus Gate Number 4"
    formatted = format_leg_name(long_a, long_b)
    assert " → " in formatted
    assert len(formatted) <= 80


def test_calculate_ride_legs_rejects_invalid_inputs() -> None:
    with pytest.raises(ValueError):
        calculate_ride_legs(
            stops=[RideStopInput(stop_order=0, label="Only One")],
            distance_mode="equal_legs",
            base_fare_paise=1000,
            fuel_paise=0,
            tolls_paise=0,
            other_charges_paise=0,
        )
    with pytest.raises(ValueError):
        calculate_ride_legs(
            stops=[
                RideStopInput(stop_order=0, label="A"),
                RideStopInput(stop_order=1, label="B"),
            ],
            distance_mode="equal_legs",
            base_fare_paise=0,
            fuel_paise=0,
            tolls_paise=0,
            other_charges_paise=0,
        )


# ---------------------------------------------------------------------------
# Routing Proxy: Photon & OSRM Integration
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_photon_search_success_and_circuit_breaker() -> None:
    routing.reset_circuit_breakers()
    sample_payload = {
        "features": [
            {
                "geometry": {"coordinates": [77.6412, 12.9719]},
                "properties": {
                    "name": "Indiranagar",
                    "district": "Indiranagar",
                    "city": "Bengaluru",
                    "state": "Karnataka",
                },
            },
        ],
    }
    with patch(
        "app.integrations.routing._fetch_json_bounded",
        new=AsyncMock(return_value=sample_payload),
    ):
        res = await routing.search_places(query="Indira")
    assert not res.degraded
    assert len(res.suggestions) == 1
    assert res.suggestions[0].label == "Indiranagar"
    assert res.suggestions[0].subtitle == "Bengaluru, Karnataka"

    # Trigger 5 failures to open the circuit breaker.
    with patch(
        "app.integrations.routing._fetch_json_bounded",
        new=AsyncMock(side_effect=httpx.ReadTimeout("timeout")),
    ):
        for _ in range(5):
            failed = await routing.search_places(query="Indira")
            assert failed.degraded
            assert failed.suggestions == []

    # Next call returns degraded immediately without hitting upstream.
    spy = AsyncMock(return_value=sample_payload)
    with patch("app.integrations.routing._fetch_json_bounded", new=spy):
        short_circuit = await routing.search_places(query="Indira")
    assert short_circuit.degraded
    assert spy.await_count == 0
    routing.reset_circuit_breakers()


@pytest.mark.asyncio
async def test_osrm_distances_success_and_noroute_degradation() -> None:
    routing.reset_circuit_breakers()
    with patch(
        "app.integrations.routing._fetch_json_bounded",
        new=AsyncMock(
            return_value={
                "code": "Ok",
                "routes": [{"legs": [{"distance": 4012.6}, {"distance": 5987.2}]}],
            },
        ),
    ):
        res = await routing.fetch_osrm_leg_distances(
            [(12.97, 77.64), (12.99, 77.66), (13.05, 77.68)],
        )
    assert not res.degraded
    assert res.leg_distances_meters == [4013, 5987]
    assert res.total_distance_meters == 10_000

    with patch(
        "app.integrations.routing._fetch_json_bounded",
        new=AsyncMock(return_value={"code": "NoRoute", "routes": []}),
    ):
        degraded = await routing.fetch_osrm_leg_distances(
            [(12.97, 77.64), (13.05, 77.68)],
        )
    assert degraded.degraded
    assert degraded.leg_distances_meters is None
    routing.reset_circuit_breakers()


# ---------------------------------------------------------------------------
# API / Service Integration Tests
# ---------------------------------------------------------------------------


def _sample_ride_payload(
    *,
    category: str = "travel_ride",
    item_kind: str = "leg",
    leg0_price: int = 8000,
    leg1_price: int = 12_000,
    include_ride_details: bool = True,
) -> dict[str, Any]:
    payload: dict[str, Any] = {
        "title": "Stop 1 → Stop 3",
        "category": category,
        "subtotal_paise": 20_000,
        "tax_paise": 0,
        "service_charge_paise": 0,
        "discount_paise": 0,
        "round_off_paise": 0,
        "total_paise": 20_000,
        "host_display_name": "Host",
        "items": [
            {
                "name": "Stop 1 → Stop 2",
                "price_paise": leg0_price,
                "position": 0,
                "item_kind": item_kind,
            },
            {
                "name": "Stop 2 → Stop 3",
                "price_paise": leg1_price,
                "position": 1,
                "item_kind": item_kind,
            },
        ],
    }
    if include_ride_details:
        payload["ride_details"] = {
            "vehicle_type": "auto",
            "distance_mode": "manual",
            "base_fare_paise": 20_000,
            "fuel_paise": 0,
            "tolls_paise": 0,
            "other_charges_paise": 0,
            "stops": [
                {"stop_order": 0, "label": "Stop 1"},
                {
                    "stop_order": 1,
                    "label": "Stop 2",
                    "distance_from_prev_meters": 4000,
                    "distance_source": "manual",
                },
                {
                    "stop_order": 2,
                    "label": "Stop 3",
                    "distance_from_prev_meters": 6000,
                    "distance_source": "manual",
                },
            ],
        }
    return payload


@pytest.mark.asyncio
async def test_create_and_update_travel_ride_draft_and_validation_guards() -> None:
    conn = _make_conn()
    session_row: dict[str, Any] = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "title": "Stop 1 → Stop 3",
        "category": "travel_ride",
        "currency": "INR",
        "subtotal_paise": 20_000,
        "tax_paise": 0,
        "service_charge_paise": 0,
        "discount_paise": 0,
        "round_off_paise": 0,
        "total_paise": 20_000,
        "status": "active",
        "revision": 1,
        "bill_metadata": {},
    }
    saved_items = [
        {
            "id": "20000000-0000-0000-0000-000000000001",
            "session_id": SESSION_ID,
            "position": 0,
            "name": "Stop 1 → Stop 2",
            "price_paise": 8000,
            "item_kind": "leg",
        },
        {
            "id": "20000000-0000-0000-0000-000000000002",
            "session_id": SESSION_ID,
            "position": 1,
            "name": "Stop 2 → Stop 3",
            "price_paise": 12_000,
            "item_kind": "leg",
        },
    ]
    saved_ride = {
        "vehicle_type": "auto",
        "distance_mode": "manual",
        "base_fare_paise": 20_000,
        "fuel_paise": 0,
        "tolls_paise": 0,
        "other_charges_paise": 0,
        "stops": [
            {
                "id": "40000000-0000-0000-0000-000000000001",
                "stop_order": 0,
                "label": "Stop 1",
            },
            {
                "id": "40000000-0000-0000-0000-000000000002",
                "stop_order": 1,
                "label": "Stop 2",
                "distance_from_prev_meters": 4000,
                "distance_source": "manual",
            },
            {
                "id": "40000000-0000-0000-0000-000000000003",
                "stop_order": 2,
                "label": "Stop 3",
                "distance_from_prev_meters": 6000,
                "distance_source": "manual",
            },
        ],
    }

    with (
        patch("app.services.sessions_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.services.sessions_service.sessions_repo.create_session_with_items",
            new=AsyncMock(return_value=(session_row, saved_items)),
        ),
        patch(
            "app.services.sessions_service.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=session_row),
        ),
        patch(
            "app.services.sessions_service.sessions_repo.update_draft_session_with_items",
            new=AsyncMock(return_value=(session_row, saved_items)),
        ),
        patch(
            "app.services.sessions_service.sessions_repo.upsert_ride_details_with_stops",
            new=AsyncMock(return_value=saved_ride),
        ),
        patch(
            "app.services.sessions_service.audit_repo.record_audit_event",
            new=AsyncMock(),
        ),
    ):
        async with AsyncClient(
            transport=ASGITransport(app=app),
            base_url="http://testserver",
        ) as client:
            headers = _auth_header(HOST_ID)

            # Valid create
            create_resp = await client.post(
                "/v1/sessions/draft",
                json=_sample_ride_payload(),
                headers=headers,
            )
            assert create_resp.status_code == 201
            body = create_resp.json()
            assert body["category"] == "travel_ride"
            assert body["ride_details"]["vehicle_type"] == "auto"
            assert len(body["ride_details"]["stops"]) == 3

            # Valid update while active (matches travel_transit behavior)
            update_payload = _sample_ride_payload()
            update_payload.pop("category")
            update_payload.pop("host_display_name")
            upd_resp = await client.put(
                f"/v1/sessions/{SESSION_ID}/draft",
                json=update_payload,
                headers=headers,
            )
            assert upd_resp.status_code == 200

            # Reject tampered leg prices that don't match Shared Segment math
            bad_leg = _sample_ride_payload(leg0_price=10_000, leg1_price=10_000)
            bad_leg_resp = await client.post(
                "/v1/sessions/draft",
                json=bad_leg,
                headers=headers,
            )
            assert bad_leg_resp.status_code == 409

            # Reject ticket item_kind in travel_ride
            bad_kind = _sample_ride_payload(item_kind="ticket")
            bad_kind_resp = await client.post(
                "/v1/sessions/draft",
                json=bad_kind,
                headers=headers,
            )
            assert bad_kind_resp.status_code == 422

            # Reject ride_details on food session
            bad_cat = _sample_ride_payload(category="food", item_kind="standard")
            bad_cat_resp = await client.post(
                "/v1/sessions/draft",
                json=bad_cat,
                headers=headers,
            )
            assert bad_cat_resp.status_code == 422

            # Reject missing ride_details on travel_ride
            missing_rd = _sample_ride_payload(include_ride_details=False)
            missing_rd_resp = await client.post(
                "/v1/sessions/draft",
                json=missing_rd,
                headers=headers,
            )
            assert missing_rd_resp.status_code == 422


@pytest.mark.asyncio
async def test_join_ride_defaults_to_full_ride_and_preserves_host_claims() -> None:
    from app.services import participants_service

    conn = _make_conn()
    rider_id = "30000000-0000-0000-0000-000000000099"
    rider_user_id = "10000000-0000-0000-0000-000000000099"
    leg1_id = "20000000-0000-0000-0000-000000000001"
    leg2_id = "20000000-0000-0000-0000-000000000002"
    ride_session = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "title": "Alappuzha → Kochi",
        "category": "travel_ride",
        "status": "active",
    }
    invite_row = {
        "id": "50000000-0000-0000-0000-000000000001",
        "session_id": SESSION_ID,
        "max_uses": None,
        "use_count": 0,
        "target_item_id": None,
        "target_participant_id": None,
    }
    leg_items = [
        {"id": leg1_id, "item_kind": "leg", "name": "Leg 1", "price_paise": 8000},
        {"id": leg2_id, "item_kind": "leg", "name": "Leg 2", "price_paise": 12000},
    ]
    participant_row = {
        "id": rider_id,
        "session_id": SESSION_ID,
        "user_id": rider_user_id,
        "role": "participant",
        "display_name": "Alex",
        "accepted_at": None,
        "selection_completed_at": None,
    }
    insert_spy = AsyncMock()

    with (
        patch(
            "app.services.participants_service.get_db_connection",
            _mock_db_conn(conn),
        ),
        patch(
            "app.services.participants_service.invites_repo.get_active_invite",
            new=AsyncMock(return_value=invite_row),
        ),
        patch(
            "app.services.participants_service.invites_repo.lock_active_invite",
            new=AsyncMock(return_value=invite_row),
        ),
        patch(
            "app.services.participants_service.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=ride_session),
        ),
        patch(
            "app.services.participants_service.sessions_repo.get_participant",
            new=AsyncMock(return_value=None),
        ),
        patch(
            "app.services.participants_service._resolve_slot_participant",
            new=AsyncMock(return_value=participant_row),
        ),
        patch(
            "app.services.participants_service.sessions_repo.get_session_items",
            new=AsyncMock(return_value=leg_items),
        ),
        patch(
            "app.services.participants_service.claims_repo.get_claims_by_session",
            new=AsyncMock(return_value={}),
        ),
        patch(
            "app.services.participants_service.claims_repo.bulk_insert_claims",
            new=insert_spy,
        ),
        patch(
            "app.services.participants_service.invites_repo.increment_invite_use_count",
            new=AsyncMock(),
        ),
        patch(
            "app.services.participants_service.audit_repo.record_audit_event",
            new=AsyncMock(),
        ),
    ):
        await participants_service.join_session(
            user_id=rider_user_id,
            invite_token="valid-token",
            display_name="Alex",
        )

    assert insert_spy.await_count == 1
    assert insert_spy.await_args is not None
    inserted_pairs = insert_spy.await_args.args[2]
    assert {pair[0] for pair in inserted_pairs} == {leg1_id, leg2_id}
    assert insert_spy.await_args.kwargs["source"] == "self"

    # Existing host-assigned claim prevents overwriting with default Full Ride.
    insert_spy.reset_mock()
    with (
        patch(
            "app.services.participants_service.sessions_repo.get_session_items",
            new=AsyncMock(return_value=leg_items),
        ),
        patch(
            "app.services.participants_service.claims_repo.get_claims_by_session",
            new=AsyncMock(return_value={leg2_id: [rider_id]}),
        ),
        patch(
            "app.services.participants_service.claims_repo.bulk_insert_claims",
            new=insert_spy,
        ),
    ):
        await participants_service._assign_default_full_ride_claims(
            conn,
            SESSION_ID,
            rider_id,
            source="self",
        )
    assert insert_spy.await_count == 0


@pytest.mark.asyncio
async def test_update_ticket_assignments_promotes_locked_participants() -> None:
    from uuid import UUID

    from app.schemas.sessions import (
        TicketAssignmentEntry,
        UpdateTicketAssignmentsRequest,
    )
    from app.services import sessions_service

    conn = _make_conn()
    rider_id = "30000000-0000-0000-0000-000000000099"
    leg1_id = "20000000-0000-0000-0000-000000000001"
    session_row = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "category": "travel_ride",
        "status": "active",
    }
    promote_spy = AsyncMock()

    with (
        patch("app.services.sessions_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.services.sessions_service.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=session_row),
        ),
        patch(
            "app.services.sessions_service.sessions_repo.get_session_items",
            new=AsyncMock(return_value=[{"id": leg1_id, "item_kind": "leg"}]),
        ),
        patch(
            "app.services.sessions_service.sessions_repo.list_participants",
            new=AsyncMock(return_value=[{"id": rider_id, "role": "participant"}]),
        ),
        patch(
            "app.services.sessions_service.claims_repo.replace_item_claims_host",
            new=AsyncMock(),
        ),
        patch(
            "app.services.sessions_service.claims_repo.promote_participant_claims_to_host",
            new=promote_spy,
        ),
        patch(
            "app.services.sessions_service.claims_repo.get_claims_by_session",
            new=AsyncMock(return_value={leg1_id: [rider_id]}),
        ),
        patch(
            "app.services.sessions_service.audit_repo.record_audit_event",
            new=AsyncMock(),
        ),
    ):
        resp = await sessions_service.update_ticket_assignments(
            user_id=HOST_ID,
            session_id=SESSION_ID,
            data=UpdateTicketAssignmentsRequest(
                assignments=[
                    TicketAssignmentEntry(
                        item_id=UUID(leg1_id),
                        participant_ids=[UUID(rider_id)],
                    ),
                ],
                sync_shared_fees=False,
                locked_participant_ids=[UUID(rider_id)],
            ),
        )

    assert resp.assigned_item_count == 1
    promote_spy.assert_awaited_once_with(conn, SESSION_ID, [rider_id])
