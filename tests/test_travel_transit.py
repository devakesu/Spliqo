"""Tests for Phase 2 Travel (Bus / Metro / Train) backend API, OCR, duplicates, placeholders, and slot invites."""

import time
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from io import BytesIO
from typing import Any
from unittest.mock import AsyncMock, MagicMock, patch

import jwt
import pytest
from httpx import ASGITransport, AsyncClient
from PIL import Image

from app.core.config import settings
from app.integrations.gemini import ReceiptUploadPart
from app.integrations.gemini_travel import (
    ParsedTravelPassenger,
    ParsedTravelTicketData,
    TicketFingerprint,
    compute_image_dhash,
    compute_sha256,
    detect_travel_duplicates,
    hamming_distance_hex,
    parse_travel_documents,
)
from app.main import app
from tests.conftest import TEST_EC_PRIVATE_KEY

HOST_ID = "00000000-0000-0000-0000-000000000001"
GUEST_ID = "00000000-0000-0000-0000-000000000002"
SESSION_ID = "10000000-0000-0000-0000-000000000001"
ITEM_1_ID = "20000000-0000-0000-0000-000000000001"
ITEM_2_ID = "20000000-0000-0000-0000-000000000002"
FEE_ID = "20000000-0000-0000-0000-000000000003"
HOST_PARTICIPANT_ID = "30000000-0000-0000-0000-000000000001"
PLACEHOLDER_ID = "30000000-0000-0000-0000-000000000002"
GUEST_PARTICIPANT_ID = "30000000-0000-0000-0000-000000000003"


def _make_jpeg_bytes(color: tuple[int, int, int] = (20, 80, 160), size: int = 40) -> bytes:
    img = Image.new("RGB", (size, size), color=color)
    buf = BytesIO()
    img.save(buf, format="JPEG", quality=90)
    return buf.getvalue()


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
    )
    return {"Authorization": f"Bearer {token}"}


# ---------------------------------------------------------------------------
# Duplicate detection & Gemini travel mock parser unit tests
# ---------------------------------------------------------------------------


def test_sha256_and_dhash_duplicate_detection() -> None:
    img_a = _make_jpeg_bytes((25, 100, 190))
    sha_a = compute_sha256(img_a)
    dhash_a = compute_image_dhash(img_a)
    assert dhash_a is not None
    assert hamming_distance_hex(dhash_a, dhash_a) == 0

    warnings = detect_travel_duplicates(
        image_fps=[TicketFingerprint(image_sha256=sha_a, image_dhash=dhash_a)],
        tickets=[],
        existing_fingerprints=[TicketFingerprint(image_sha256=sha_a)],
    )
    assert any(w.code == "exact_image_duplicate" for w in warnings)

    near_warnings = detect_travel_duplicates(
        image_fps=[TicketFingerprint(image_sha256="other_sha", image_dhash=dhash_a)],
        tickets=[],
        existing_fingerprints=[TicketFingerprint(image_dhash=dhash_a)],
    )
    assert any(w.code == "similar_image_duplicate" for w in near_warnings)


def test_pnr_and_ticket_ref_duplicate_detection() -> None:
    ticket = ParsedTravelTicketData(
        operator_name="IRCTC",
        transit_mode="train",
        ticket_type="named",
        pnr_or_ref="4218-765432",
        passengers=[
            ParsedTravelPassenger(name="KARTHIK R", fare_paise=45000),
        ],
        total_paise=45000,
    )
    warnings = detect_travel_duplicates(
        image_fps=[TicketFingerprint(image_sha256="fresh")],
        tickets=[ticket],
        existing_fingerprints=[
            TicketFingerprint(ticket_ref="4218765432", passenger_name="Karthik R"),
        ],
    )
    assert any(w.code == "duplicate_ticket_ref" for w in warnings)


@pytest.mark.asyncio
async def test_parse_travel_documents_mock_named_and_unnamed(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(settings, "environment", "test")
    monkeypatch.setattr(settings, "gemini_api_key", "mock")
    img1 = _make_jpeg_bytes((10, 50, 120))
    img2 = _make_jpeg_bytes((200, 120, 30))

    named = await parse_travel_documents(
        [ReceiptUploadPart(data=img1, content_type="image/jpeg")],
    )
    assert named.tickets[0].ticket_type == "named"
    assert named.tickets[0].boarding == "SBC"
    assert named.tickets[0].destination == "MAS"
    assert named.tickets[0].passengers[0].boarding == "SBC"
    assert named.tickets[0].passengers[0].destination == "MAS"
    assert named.tickets[0].flat_fees_paise == 1770
    assert named.tickets[0].pg_charges_paise == 850
    assert len(named.image_fingerprints) == 1

    unnamed = await parse_travel_documents(
        [
            ReceiptUploadPart(data=img1, content_type="image/jpeg"),
            ReceiptUploadPart(data=img2, content_type="image/jpeg"),
        ],
    )
    assert unnamed.tickets[0].ticket_type == "unnamed"
    assert len(unnamed.tickets[0].passengers) == 5
    assert unnamed.tickets[0].passengers[0].destination == "Indiranagar"
    assert unnamed.tickets[0].passengers[3].destination == "Whitefield"


# ---------------------------------------------------------------------------
# FastAPI endpoint tests
# ---------------------------------------------------------------------------


@asynccontextmanager
async def _http_client() -> AsyncGenerator[AsyncClient]:
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        yield client


@pytest.mark.asyncio
async def test_parse_travel_endpoint_validates_and_returns_result(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(settings, "environment", "test")
    monkeypatch.setattr(settings, "gemini_api_key", "mock")
    conn = _make_conn()
    img = _make_jpeg_bytes((40, 110, 200))

    with (
        patch("app.services.sessions_service.get_db_connection", _mock_db_conn(conn)),
        patch("app.repositories.audit_repo.record_audit_event", new=AsyncMock()),
    ):
        async with _http_client() as client:
            resp = await client.post(
                "/v1/sessions/parse-travel",
                headers=_auth_header(HOST_ID),
                files=[("files", ("ticket.jpg", img, "image/jpeg"))],
                data={"existing_fingerprints": "[]"},
            )
            assert resp.status_code == 200
            body = resp.json()
            assert body["needs_review"] is True
            assert len(body["tickets"]) == 1
            assert body["tickets"][0]["ticket_type"] == "named"

            bad = await client.post(
                "/v1/sessions/parse-travel",
                headers=_auth_header(HOST_ID),
                files=[("files", ("ticket.jpg", img, "image/jpeg"))],
                data={"existing_fingerprints": "{not-json"},
            )
            assert bad.status_code == 400


@pytest.mark.asyncio
async def test_create_placeholders_returns_null_user_id() -> None:
    conn = _make_conn()
    session_row = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "status": "draft",
        "title": "Train Trip",
        "category": "travel_transit",
    }
    created_row = {
        "id": PLACEHOLDER_ID,
        "session_id": SESSION_ID,
        "user_id": None,
        "role": "participant",
        "display_name": "Karthik R",
        "selection_completed_at": None,
    }
    add_placeholder_mock = AsyncMock(return_value=created_row)

    with (
        patch("app.services.participants_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=session_row),
        ),
        patch(
            "app.repositories.invites_repo.count_participants",
            new=AsyncMock(return_value=1),
        ),
        patch(
            "app.repositories.users_repo.get_user_by_phone_bidx",
            new=AsyncMock(return_value=None),
        ),
        patch(
            "app.repositories.invites_repo.get_placeholder_by_phone_bidx",
            new=AsyncMock(return_value=None),
        ),
        patch(
            "app.repositories.invites_repo.add_placeholder_participant",
            new=add_placeholder_mock,
        ),
        patch("app.repositories.audit_repo.record_audit_event", new=AsyncMock()),
    ):
        async with _http_client() as client:
            resp = await client.post(
                f"/v1/sessions/{SESSION_ID}/participants/placeholders",
                headers=_auth_header(HOST_ID),
                json={
                    "participants": [
                        {"display_name": "Karthik R", "phone_number": "9876543210"},
                    ],
                },
            )

    assert resp.status_code == 201
    p = resp.json()["participants"][0]
    assert p["user_id"] is None
    assert p["is_placeholder"] is True
    assert p["display_name"] == "Karthik R"
    # Blind index must be persisted (never plaintext phone).
    assert add_placeholder_mock.await_args is not None
    bidx_kwarg = add_placeholder_mock.await_args.kwargs["phone_number_bidx"]
    assert isinstance(bidx_kwarg, str) and "9876543210" not in bidx_kwarg


@pytest.mark.asyncio
async def test_create_placeholders_skips_existing_and_adds_new_in_same_batch() -> None:
    conn = _make_conn()
    session_row = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "status": "active",
        "category": "travel_transit",
    }
    existing_placeholder = {
        "id": PLACEHOLDER_ID,
        "session_id": SESSION_ID,
        "user_id": None,
        "role": "participant",
        "display_name": "Karthik R",
        "selection_completed_at": None,
    }
    new_placeholder_id = "60000000-0000-0000-0000-000000000099"
    new_placeholder = {
        "id": new_placeholder_id,
        "session_id": SESSION_ID,
        "user_id": None,
        "role": "participant",
        "display_name": "Meera S",
        "selection_completed_at": None,
    }
    get_placeholder_mock = AsyncMock(side_effect=[existing_placeholder, None])
    add_placeholder_mock = AsyncMock(return_value=new_placeholder)
    audit_mock = AsyncMock()

    with (
        patch("app.services.participants_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=session_row),
        ),
        patch(
            "app.repositories.invites_repo.count_participants",
            new=AsyncMock(return_value=2),
        ),
        patch(
            "app.repositories.users_repo.get_user_by_phone_bidx",
            new=AsyncMock(return_value=None),
        ),
        patch(
            "app.repositories.invites_repo.get_placeholder_by_phone_bidx",
            new=get_placeholder_mock,
        ),
        patch(
            "app.repositories.invites_repo.add_placeholder_participant",
            new=add_placeholder_mock,
        ),
        patch("app.repositories.audit_repo.record_audit_event", new=audit_mock),
    ):
        async with _http_client() as client:
            resp = await client.post(
                f"/v1/sessions/{SESSION_ID}/participants/placeholders",
                headers=_auth_header(HOST_ID),
                json={
                    "participants": [
                        {"display_name": "Karthik Duplicate", "phone_number": "9876543210"},
                        {"display_name": "Meera S", "phone_number": "+91 9876543212"},
                        # Same phone repeated in the same request batch:
                        {"display_name": "Meera Again", "phone_number": "9876543212"},
                    ],
                },
            )
            assert resp.status_code == 201
            body = resp.json()

    assert len(body["participants"]) == 2
    assert {p["id"] for p in body["participants"]} == {PLACEHOLDER_ID, new_placeholder_id}
    # Only the genuinely new phone number triggered an INSERT.
    add_placeholder_mock.assert_awaited_once()
    assert audit_mock.await_args is not None
    audit_after = audit_mock.await_args.kwargs["after_state"]
    assert audit_after["added_count"] == 1
    assert audit_after["duplicate_skipped_count"] == 2


@pytest.mark.asyncio
async def test_create_placeholders_links_existing_spliqo_user_by_phone() -> None:
    conn = _make_conn()
    session_row = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "status": "draft",
        "title": "Metro Ride",
        "category": "travel_transit",
    }
    linked_row = {
        "id": GUEST_PARTICIPANT_ID,
        "session_id": SESSION_ID,
        "user_id": GUEST_ID,
        "role": "participant",
        "display_name": "Guest Spliqo",
        "selection_completed_at": None,
        "accepted_at": None,
    }
    add_part_mock = AsyncMock(return_value=linked_row)

    with (
        patch("app.services.participants_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=session_row),
        ),
        patch(
            "app.repositories.invites_repo.count_participants",
            new=AsyncMock(return_value=1),
        ),
        patch(
            "app.repositories.users_repo.get_user_by_phone_bidx",
            new=AsyncMock(return_value={"id": GUEST_ID, "display_name": "Guest Spliqo"}),
        ),
        patch(
            "app.repositories.sessions_repo.get_participant",
            new=AsyncMock(return_value=None),
        ),
        patch(
            "app.repositories.invites_repo.add_participant",
            new=add_part_mock,
        ),
        patch("app.repositories.audit_repo.record_audit_event", new=AsyncMock()),
    ):
        async with _http_client() as client:
            resp = await client.post(
                f"/v1/sessions/{SESSION_ID}/participants/placeholders",
                headers=_auth_header(HOST_ID),
                json={
                    "participants": [
                        {"display_name": "Friend Alias", "phone_number": "+91 98765 43211"},
                    ],
                },
            )

    assert resp.status_code == 201
    p = resp.json()["participants"][0]
    assert p["user_id"] == GUEST_ID
    assert p["is_placeholder"] is False
    assert p["display_name"] == "Guest Spliqo"
    assert p["accepted_at"] is None
    assert p["session_category"] == "travel_transit"
    assert add_part_mock.await_args is not None
    assert add_part_mock.await_args.kwargs["accepted"] is False


@pytest.mark.asyncio
async def test_upsert_profile_does_not_auto_link_placeholders_on_unverified_phone() -> None:
    from app.schemas.users import UpdateProfileRequest
    from app.services import users_service

    conn = _make_conn()
    claim_mock = AsyncMock(return_value=2)
    profile_row = {
        "id": GUEST_ID,
        "display_name": "Guest",
        "phone_number_encrypted": None,
    }

    with (
        patch("app.services.users_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.users_repo.upsert_user_profile",
            new=AsyncMock(return_value=profile_row),
        ),
        patch(
            "app.repositories.invites_repo.claim_placeholders_by_phone_bidx",
            new=claim_mock,
        ),
    ):
        await users_service.upsert_my_profile(
            user_id=GUEST_ID,
            data=UpdateProfileRequest(display_name="Guest", phone_number="9876543210"),
        )

    # SECURITY (C1): Unverified profile phone updates must never claim placeholders.
    claim_mock.assert_not_awaited()


@pytest.mark.asyncio
async def test_update_ticket_assignments_syncs_shared_fees() -> None:
    conn = _make_conn()
    session_row = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "category": "travel_transit",
        "status": "draft",
    }
    items = [
        {"id": ITEM_1_ID, "item_kind": "ticket", "price_paise": 45000},
        {"id": ITEM_2_ID, "item_kind": "ticket", "price_paise": 22500},
        {"id": FEE_ID, "item_kind": "shared_fee", "price_paise": 1770},
    ]
    participants = [
        {"id": HOST_PARTICIPANT_ID, "role": "host"},
        {"id": PLACEHOLDER_ID, "role": "participant"},
    ]
    replace_mock = AsyncMock()
    claims_seq = [
        {ITEM_1_ID: [HOST_PARTICIPANT_ID], ITEM_2_ID: [PLACEHOLDER_ID]},
        {
            ITEM_1_ID: [HOST_PARTICIPANT_ID],
            ITEM_2_ID: [PLACEHOLDER_ID],
            FEE_ID: [HOST_PARTICIPANT_ID, PLACEHOLDER_ID],
        },
    ]

    with (
        patch("app.services.sessions_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=session_row),
        ),
        patch(
            "app.repositories.sessions_repo.get_session_items",
            new=AsyncMock(return_value=items),
        ),
        patch(
            "app.repositories.sessions_repo.list_participants",
            new=AsyncMock(return_value=participants),
        ),
        patch(
            "app.repositories.claims_repo.replace_item_claims_host",
            new=replace_mock,
        ),
        patch(
            "app.repositories.claims_repo.get_claims_by_session",
            new=AsyncMock(side_effect=claims_seq),
        ),
        patch("app.repositories.audit_repo.record_audit_event", new=AsyncMock()),
    ):
        async with _http_client() as client:
            resp = await client.put(
                f"/v1/sessions/{SESSION_ID}/assignments",
                headers=_auth_header(HOST_ID),
                json={
                    "assignments": [
                        {"item_id": ITEM_1_ID, "participant_ids": [HOST_PARTICIPANT_ID]},
                        {"item_id": ITEM_2_ID, "participant_ids": [PLACEHOLDER_ID]},
                    ],
                    "sync_shared_fees": True,
                },
            )

    assert resp.status_code == 200
    body = resp.json()
    assert body["assigned_item_count"] == 3
    assert body["total_claim_count"] == 4
    # Last call must assign shared_fee to union of ticket holders.
    fee_call = replace_mock.await_args_list[-1]
    assert fee_call.args[2] == FEE_ID
    assert set(fee_call.args[3]) == {HOST_PARTICIPANT_ID, PLACEHOLDER_ID}


@pytest.mark.asyncio
async def test_update_ticket_assignments_rejects_cross_session_item() -> None:
    conn = _make_conn()
    session_row = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "category": "travel_transit",
        "status": "draft",
    }

    with (
        patch("app.services.sessions_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=session_row),
        ),
        patch(
            "app.repositories.sessions_repo.get_session_items",
            new=AsyncMock(return_value=[{"id": ITEM_1_ID, "item_kind": "ticket"}]),
        ),
        patch(
            "app.repositories.sessions_repo.list_participants",
            new=AsyncMock(return_value=[{"id": HOST_PARTICIPANT_ID, "role": "host"}]),
        ),
    ):
        async with _http_client() as client:
            resp = await client.put(
                f"/v1/sessions/{SESSION_ID}/assignments",
                headers=_auth_header(HOST_ID),
                json={
                    "assignments": [
                        {"item_id": ITEM_2_ID, "participant_ids": [HOST_PARTICIPANT_ID]},
                    ],
                },
            )

    assert resp.status_code == 404


@pytest.mark.asyncio
async def test_slot_invite_preview_and_join_upgrades_placeholder() -> None:
    conn = _make_conn()
    raw_token = "slot_token_1234567890_abcdef123456"
    invite_row = {
        "id": "50000000-0000-0000-0000-000000000001",
        "session_id": SESSION_ID,
        "target_item_id": ITEM_2_ID,
        "target_participant_id": PLACEHOLDER_ID,
        "max_uses": 1,
        "use_count": 0,
    }
    session_row = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "title": "IRCTC SBC-MAS",
        "category": "travel_transit",
        "status": "active",
    }
    upgraded_row = {
        "id": PLACEHOLDER_ID,
        "session_id": SESSION_ID,
        "user_id": GUEST_ID,
        "role": "participant",
        "display_name": "Abhirami",
        "selection_completed_at": None,
    }
    increment_mock = AsyncMock()
    insert_claim_mock = AsyncMock()

    with (
        patch("app.services.participants_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.invites_repo.get_active_invite",
            new=AsyncMock(return_value=invite_row),
        ),
        patch(
            "app.repositories.invites_repo.lock_active_invite",
            new=AsyncMock(return_value=invite_row),
        ),
        patch(
            "app.repositories.sessions_repo.get_session_by_id",
            new=AsyncMock(return_value=session_row),
        ),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=session_row),
        ),
        patch(
            "app.repositories.sessions_repo.get_participant",
            new=AsyncMock(return_value=None),
        ),
        patch(
            "app.repositories.sessions_repo.get_participant_by_id",
            new=AsyncMock(return_value={"id": PLACEHOLDER_ID, "display_name": "Abhirami L"}),
        ),
        patch(
            "app.repositories.sessions_repo.get_session_items",
            new=AsyncMock(
                return_value=[{"id": ITEM_2_ID, "name": "Ticket 2", "price_paise": 22500}],
            ),
        ),
        patch(
            "app.repositories.invites_repo.count_participants",
            new=AsyncMock(return_value=2),
        ),
        patch(
            "app.repositories.invites_repo.claim_placeholder_participant",
            new=AsyncMock(return_value=upgraded_row),
        ),
        patch(
            "app.repositories.claims_repo.insert_single_claim",
            new=insert_claim_mock,
        ),
        patch(
            "app.repositories.invites_repo.increment_invite_use_count",
            new=increment_mock,
        ),
        patch("app.repositories.audit_repo.record_audit_event", new=AsyncMock()),
    ):
        async with _http_client() as client:
            preview = await client.post(
                "/v1/sessions/invites/preview",
                headers=_auth_header(GUEST_ID),
                json={"invite_token": raw_token},
            )
            assert preview.status_code == 200
            pbody = preview.json()
            assert pbody["session_category"] == "travel_transit"
            assert pbody["slot_item_name"] == "Ticket 2"
            assert pbody["slot_item_price_paise"] == 22500
            assert pbody["slot_participant_name"] == "Abhirami L"

            joined = await client.post(
                "/v1/sessions/join",
                headers=_auth_header(GUEST_ID),
                json={"invite_token": raw_token, "display_name": "Abhirami"},
            )
            assert joined.status_code == 200
            jbody = joined.json()
            assert jbody["id"] == PLACEHOLDER_ID
            assert jbody["user_id"] == GUEST_ID
            assert jbody["is_placeholder"] is False
            insert_claim_mock.assert_awaited_once()
            assert insert_claim_mock.await_args is not None
            assert insert_claim_mock.await_args.kwargs["source"] == "host_assigned"
            increment_mock.assert_awaited_once()


def test_reconcile_strips_generic_placeholder_names_for_platform_tickets() -> None:
    from app.integrations.gemini_travel import _reconcile_ticket

    ticket = ParsedTravelTicketData(
        operator_name="Southern Railway UTS",
        transit_mode="train",
        ticket_type="named",
        passengers=[
            ParsedTravelPassenger(name="Person 1", fare_paise=4500),
            ParsedTravelPassenger(name="Passenger 2", fare_paise=4500),
            ParsedTravelPassenger(name="Adult", fare_paise=4500),
        ],
        total_paise=13500,
    )

    flags = _reconcile_ticket(ticket)
    assert "total_mismatch" not in flags
    assert ticket.ticket_type == "unnamed"
    assert all(p.name is None for p in ticket.passengers)


@pytest.mark.asyncio
async def test_accept_invitation_success_idempotent_non_member_and_cancelled() -> None:
    from datetime import UTC, datetime

    conn = _make_conn()
    now_dt = datetime.now(UTC)
    active_session = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "status": "active",
        "category": "travel_transit",
    }
    unaccepted_row = {
        "id": GUEST_PARTICIPANT_ID,
        "session_id": SESSION_ID,
        "user_id": GUEST_ID,
        "role": "participant",
        "display_name": "Guest",
        "selection_completed_at": None,
        "accepted_at": None,
    }
    accepted_row = {**unaccepted_row, "accepted_at": now_dt}
    audit_mock = AsyncMock()

    # 1. Success (records audit once)
    with (
        patch("app.services.participants_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=active_session),
        ),
        patch(
            "app.repositories.sessions_repo.get_participant",
            new=AsyncMock(return_value=unaccepted_row),
        ),
        patch(
            "app.repositories.invites_repo.accept_participant_invitation",
            new=AsyncMock(return_value=accepted_row),
        ),
        patch("app.repositories.audit_repo.record_audit_event", new=audit_mock),
    ):
        async with _http_client() as client:
            resp = await client.post(
                f"/v1/sessions/{SESSION_ID}/accept",
                headers=_auth_header(GUEST_ID),
            )
    assert resp.status_code == 200
    body = resp.json()
    assert body["accepted_at"] is not None
    assert body["session_category"] == "travel_transit"
    audit_mock.assert_awaited_once()

    # 2. Idempotent repeat (no duplicate audit event)
    audit_mock.reset_mock()
    with (
        patch("app.services.participants_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=active_session),
        ),
        patch(
            "app.repositories.sessions_repo.get_participant",
            new=AsyncMock(return_value=accepted_row),
        ),
        patch(
            "app.repositories.invites_repo.accept_participant_invitation",
            new=AsyncMock(return_value=accepted_row),
        ),
        patch("app.repositories.audit_repo.record_audit_event", new=audit_mock),
    ):
        async with _http_client() as client:
            resp = await client.post(
                f"/v1/sessions/{SESSION_ID}/accept",
                headers=_auth_header(GUEST_ID),
            )
    assert resp.status_code == 200
    audit_mock.assert_not_awaited()

    # 3. Non-member -> 404
    with (
        patch("app.services.participants_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=active_session),
        ),
        patch(
            "app.repositories.sessions_repo.get_participant",
            new=AsyncMock(return_value=None),
        ),
    ):
        async with _http_client() as client:
            resp = await client.post(
                f"/v1/sessions/{SESSION_ID}/accept",
                headers=_auth_header(GUEST_ID),
            )
    assert resp.status_code == 404

    # 4. Cancelled session -> 409
    cancelled_session = {**active_session, "status": "cancelled"}
    with (
        patch("app.services.participants_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=cancelled_session),
        ),
        patch(
            "app.repositories.sessions_repo.get_participant",
            new=AsyncMock(return_value=unaccepted_row),
        ),
    ):
        async with _http_client() as client:
            resp = await client.post(
                f"/v1/sessions/{SESSION_ID}/accept",
                headers=_auth_header(GUEST_ID),
            )
    assert resp.status_code == 409


@pytest.mark.asyncio
async def test_update_draft_allows_active_only_for_travel_and_enforces_item_kind() -> None:
    from app.core.errors import ConflictError, SpliqoBaseError
    from app.schemas.sessions import CreateDraftItemSchema, UpdateDraftSessionRequest
    from app.services import sessions_service

    conn = _make_conn()
    travel_active: dict[str, Any] = {
        "id": SESSION_ID,
        "host_id": HOST_ID,
        "title": "Train Trip",
        "category": "travel_transit",
        "currency": "INR",
        "subtotal_paise": 5000,
        "tax_paise": 0,
        "service_charge_paise": 0,
        "discount_paise": 0,
        "round_off_paise": 0,
        "total_paise": 5000,
        "status": "active",
        "revision": 1,
        "bill_metadata": {},
    }
    food_active: dict[str, Any] = {**travel_active, "category": "food"}

    ticket_req = UpdateDraftSessionRequest(
        title="Train Trip",
        subtotal_paise=5000,
        total_paise=5000,
        items=[
            CreateDraftItemSchema(
                name="Ticket 1", price_paise=5000, position=0, item_kind="ticket",
            ),
        ],
    )
    returned_item = {
        "id": ITEM_1_ID,
        "session_id": SESSION_ID,
        "position": 0,
        "name": "Ticket 1",
        "price_paise": 5000,
        "item_kind": "ticket",
    }

    # Travel active update succeeds
    with (
        patch("app.services.sessions_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=travel_active),
        ),
        patch(
            "app.repositories.sessions_repo.update_draft_session_with_items",
            new=AsyncMock(return_value=(travel_active, [returned_item])),
        ),
        patch("app.repositories.audit_repo.record_audit_event", new=AsyncMock()),
    ):
        updated = await sessions_service.update_draft(HOST_ID, SESSION_ID, ticket_req)
    assert updated.category == "travel_transit"

    # Food active update rejected with ConflictError
    food_req = UpdateDraftSessionRequest(
        title="Dinner",
        subtotal_paise=5000,
        total_paise=5000,
        items=[
            CreateDraftItemSchema(
                name="Dosa", price_paise=5000, position=0, item_kind="standard",
            ),
        ],
    )
    with (
        patch("app.services.sessions_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=food_active),
        ),
        pytest.raises(ConflictError),
    ):
        await sessions_service.update_draft(HOST_ID, SESSION_ID, food_req)

    # Mismatched item_kind rejected
    with (
        patch("app.services.sessions_service.get_db_connection", _mock_db_conn(conn)),
        patch(
            "app.repositories.sessions_repo.lock_session_for_update",
            new=AsyncMock(return_value=travel_active),
        ),
        pytest.raises(SpliqoBaseError, match="ticket and shared_fee"),
    ):
        await sessions_service.update_draft(HOST_ID, SESSION_ID, food_req)


@pytest.mark.asyncio
async def test_reconcile_bill_items_preserves_tickets_on_charge_changes() -> None:
    from app.repositories import sessions_repo

    existing_tickets = [
        {
            "id": ITEM_1_ID,
            "session_id": SESSION_ID,
            "position": 0,
            "name": "ALLP → EKM",
            "price_paise": 3000,
            "item_kind": "ticket",
        },
        {
            "id": ITEM_2_ID,
            "session_id": SESSION_ID,
            "position": 1,
            "name": "ALLP → EKM",
            "price_paise": 5000,
            "item_kind": "ticket",
        },
    ]
    conn = _make_conn()
    conn.execute = AsyncMock()
    with patch.object(
        sessions_repo,
        "get_session_items",
        new=AsyncMock(return_value=existing_tickets),
    ):
        await sessions_repo._reconcile_bill_items(
            conn,
            SESSION_ID,
            [
                {"position": 0, "name": "ALLP → EKM", "price_paise": 3000, "item_kind": "ticket"},
                {"position": 1, "name": "ALLP → EKM", "price_paise": 5000, "item_kind": "ticket"},
                {"position": 2, "name": "Convenience Fee", "price_paise": 1770, "item_kind": "shared_fee"},
            ],
        )

    sql_calls = [str(call.args[0]) for call in conn.execute.await_args_list]
    # Zero DELETEs and zero UPDATEs on existing tickets; only 1 INSERT for shared_fee.
    assert len(sql_calls) == 1
    assert "INSERT INTO public.bill_items" in sql_calls[0]
    assert conn.execute.await_args_list[0].args[5] == ["shared_fee"]


@pytest.mark.asyncio
async def test_reconcile_bill_items_shifts_position_safely_on_delete_first_ticket() -> None:
    from app.repositories import sessions_repo

    existing_tickets = [
        {
            "id": ITEM_1_ID,
            "session_id": SESSION_ID,
            "position": 0,
            "name": "Ticket A",
            "price_paise": 3000,
            "item_kind": "ticket",
        },
        {
            "id": ITEM_2_ID,
            "session_id": SESSION_ID,
            "position": 1,
            "name": "Ticket B",
            "price_paise": 5000,
            "item_kind": "ticket",
        },
    ]
    conn = _make_conn()
    conn.execute = AsyncMock()
    with patch.object(
        sessions_repo,
        "get_session_items",
        new=AsyncMock(return_value=existing_tickets),
    ):
        await sessions_repo._reconcile_bill_items(
            conn,
            SESSION_ID,
            [
                {"position": 0, "name": "Ticket B", "price_paise": 5000, "item_kind": "ticket"},
            ],
        )

    # Delete ITEM_1 only, shift ITEM_2 to temp position, then update ITEM_2 to position 0.
    calls = conn.execute.await_args_list
    assert len(calls) == 3
    assert "DELETE FROM public.bill_items" in calls[0].args[0]
    assert calls[0].args[2] == [ITEM_1_ID]
    assert calls[1].args[2] == [ITEM_2_ID]
    assert calls[1].args[3][0] >= 100
    assert calls[2].args[2] == [ITEM_2_ID]
    assert calls[2].args[3] == [0]


@pytest.mark.asyncio
async def test_replace_item_claims_host_preserves_existing_self_claims() -> None:
    from app.repositories import claims_repo

    kept_id = GUEST_ID
    removed_id = PLACEHOLDER_ID
    added_id = "60000000-0000-0000-0000-000000000055"
    conn = _make_conn()
    conn.fetch = AsyncMock(
        return_value=[
            {"participant_id": kept_id},
            {"participant_id": removed_id},
        ],
    )
    conn.execute = AsyncMock()

    await claims_repo.replace_item_claims_host(
        conn, SESSION_ID, ITEM_1_ID, [kept_id, added_id],
    )

    calls = conn.execute.await_args_list
    assert len(calls) == 3
    # 1. Promote ONLY the removed participant before delete.
    assert "UPDATE public.item_claims" in calls[0].args[0]
    assert calls[0].args[3] == [removed_id]
    # 2. Delete ONLY the removed participant.
    assert "DELETE FROM public.item_claims" in calls[1].args[0]
    assert calls[1].args[3] == [removed_id]
    # 3. Insert ONLY the newly added participant as host_assigned.
    assert "INSERT INTO public.item_claims" in calls[2].args[0]
    assert calls[2].args[3] == [added_id]
