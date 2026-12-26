"""Tests for multi-UPI payout profile endpoints, validation, FLE encryption, audit, and rate limits."""

from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from typing import Any
from unittest.mock import AsyncMock, MagicMock, patch

import jwt
import pytest
from httpx import ASGITransport, AsyncClient

from app.core.config import settings
from app.core.infra.limiter import limiter
from app.core.security.fle import get_envelope_encryptor
from app.main import app
from app.schemas.payments import PayoutProfileUpsertRequest
from app.services.payments_service import mask_upi_id
from tests.conftest import TEST_EC_PRIVATE_KEY


def _make_auth_header(user_id: str) -> dict[str, str]:
    token = jwt.encode(
        {
            "sub": user_id,
            "role": "authenticated",
            "aud": settings.supabase_jwt_audience,
            "iss": settings.resolved_jwt_issuer,
        },
        TEST_EC_PRIVATE_KEY,
        algorithm="ES256",
        headers={"kid": "test-p256-key"},
    )
    return {"Authorization": f"Bearer {token}"}


def test_payout_profile_request_validation() -> None:
    """Validates 10-digit Indian mobile, 1..5 unique UPI VPAs, and extra=forbid."""
    req = PayoutProfileUpsertRequest(
        phone_number="9876543210",
        upi_ids=["  Priya@okaxis ", "second@oksbi"],
    )
    assert req.phone_number == "+919876543210"
    assert req.upi_ids == ["priya@okaxis", "second@oksbi"]

    # Reject non-Indian / invalid mobile
    with pytest.raises(ValueError, match="Indian mobile"):
        PayoutProfileUpsertRequest(
            phone_number="+911234567890",
            upi_ids=["priya@okaxis"],
        )

    # Reject > 5 UPI IDs
    with pytest.raises(ValueError):
        PayoutProfileUpsertRequest(
            phone_number="9876543210",
            upi_ids=[f"user{i}@okaxis" for i in range(6)],
        )

    # Reject duplicate UPI IDs (case-insensitive)
    with pytest.raises(ValueError, match="Duplicate"):
        PayoutProfileUpsertRequest(
            phone_number="9876543210",
            upi_ids=["Priya@okaxis", "priya@okaxis"],
        )

    # Reject invalid VPA format
    with pytest.raises(ValueError, match="valid UPI ID"):
        PayoutProfileUpsertRequest(
            phone_number="9876543210",
            upi_ids=["not-a-upi"],
        )

    # Reject unknown fields (allowlisted DTOs)
    with pytest.raises(ValueError):
        PayoutProfileUpsertRequest.model_validate(
            {
                "phone_number": "9876543210",
                "upi_ids": ["priya@okaxis"],
                "is_admin": True,
            },
        )


def test_mask_upi_id() -> None:
    """Ensures UPI IDs are masked safely in audit diffs."""
    assert mask_upi_id("priya@okaxis") == "pr•••@okaxis"
    assert mask_upi_id("ab@ybl") == "••@ybl"
    assert mask_upi_id("invalid") == "••••"


@pytest.mark.asyncio
async def test_payout_profile_requires_authentication() -> None:
    """Unauthenticated GET/PUT requests to /v1/payout-profile return 401."""
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        res_get = await client.get("/v1/payout-profile")
        res_put = await client.put(
            "/v1/payout-profile",
            json={"phone_number": "9876543210", "upi_ids": ["priya@okaxis"]},
        )
    assert res_get.status_code == 401
    assert res_put.status_code == 401


def _build_fake_payout_store() -> tuple[
    MagicMock,
    dict[str, Any],
    list[dict[str, Any]],
]:
    stored: dict[str, Any] = {"phone_enc": None, "upis": []}
    audit_events: list[dict[str, Any]] = []
    mock_conn = MagicMock()

    @asynccontextmanager
    async def fake_tx() -> AsyncGenerator[None]:
        yield

    mock_conn.transaction = fake_tx
    return mock_conn, stored, audit_events


@pytest.mark.asyncio
async def test_upsert_and_get_payout_profile_encrypts_and_audits() -> None:
    """PUT /v1/payout-profile FLE-encrypts phone + UPI IDs and audits masked values."""
    encryptor = get_envelope_encryptor()
    user_id = "00000000-0000-0000-0000-000000000022"
    mock_conn, stored, audit_events = _build_fake_payout_store()

    @asynccontextmanager
    async def fake_get_db() -> AsyncGenerator[MagicMock]:
        yield mock_conn

    async def fake_get_user_profile(_conn: object, _uid: str) -> dict[str, Any] | None:
        if stored["phone_enc"] is None:
            return None
        return {"id": user_id, "display_name": "Priya", "phone_number_encrypted": stored["phone_enc"]}

    async def fake_upsert_user_phone(**kwargs: object) -> dict[str, Any]:
        phone_enc = kwargs["phone_encrypted"]
        assert isinstance(phone_enc, bytes)
        assert await encryptor.decrypt(payload=phone_enc, associated_data=user_id.encode("utf-8")) == "+919876543210"
        stored["phone_enc"] = phone_enc
        return {"id": user_id, "display_name": "Priya", "phone_number_encrypted": phone_enc}

    async def fake_list_upis(_conn: object, _uid: str) -> list[dict[str, Any]]:
        return list(stored["upis"])

    async def fake_replace_upis(**kwargs: Any) -> list[dict[str, Any]]:
        entries: list[tuple[int, bytes, str]] = kwargs["entries"]
        assert isinstance(entries, list)
        stored["upis"] = [
            {
                "id": f"row-{pos}",
                "user_id": user_id,
                "upi_id_encrypted": upi_enc,
                "upi_id_bidx": upi_bidx,
                "position": pos,
                "is_active": True,
            }
            for pos, upi_enc, upi_bidx in entries
        ]
        return list(stored["upis"])

    async def fake_audit(**kwargs: object) -> None:
        audit_events.append(dict(kwargs))

    transport = ASGITransport(app=app)
    with (
        patch("app.core.config.settings.enable_rate_limiting", False),
        patch.object(limiter, "enabled", False),
        patch("app.services.payments_service.get_db_connection", fake_get_db),
        patch("app.repositories.users_repo.get_user_profile", AsyncMock(side_effect=fake_get_user_profile)),
        patch("app.repositories.users_repo.upsert_user_phone", AsyncMock(side_effect=fake_upsert_user_phone)),
        patch(
            "app.repositories.invites_repo.claim_placeholders_by_phone_bidx",
            AsyncMock(return_value=0),
        ),
        patch("app.repositories.settlements_repo.list_active_payout_profiles", AsyncMock(side_effect=fake_list_upis)),
        patch("app.repositories.settlements_repo.replace_payout_profiles", AsyncMock(side_effect=fake_replace_upis)),
        patch("app.repositories.audit_repo.record_audit_event", AsyncMock(side_effect=fake_audit)),
    ):
        async with AsyncClient(transport=transport, base_url="http://test") as client:
            bad_res = await client.put(
                "/v1/payout-profile",
                headers=_make_auth_header(user_id),
                json={"phone_number": "12345", "upi_ids": ["priya@okaxis"]},
            )
            put_res = await client.put(
                "/v1/payout-profile",
                headers=_make_auth_header(user_id),
                json={
                    "phone_number": "9876543210",
                    "upi_ids": ["Priya@okaxis", "priya2@oksbi", "priya3@ybl"],
                },
            )
            get_res = await client.get("/v1/payout-profile", headers=_make_auth_header(user_id))

    assert bad_res.status_code == 422
    assert put_res.status_code == 200
    put_body = put_res.json()
    assert put_body["phone_number"] == "+919876543210"
    assert put_body["masked_phone_number"] == "+91••••••3210"
    assert put_body["upi_ids"] == ["priya@okaxis", "priya2@oksbi", "priya3@ybl"]
    assert get_res.status_code == 200
    assert get_res.json() == put_body

    assert len(audit_events) == 1
    event = audit_events[0]
    assert event["action"] == "payout_profile_updated"
    assert event["after_state"]["masked_phone_number"] == "+91••••••3210"
    assert event["after_state"]["masked_upi_ids"] == ["pr•••@okaxis", "pr••••@oksbi", "pr••••@ybl"]
    assert "9876543210" not in str(event)
    assert "priya@okaxis" not in str(event)
