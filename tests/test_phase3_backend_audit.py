"""Phase 3 backend security, rate-limit, upload, lock-order, and invariant tests."""

from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from io import BytesIO
from pathlib import Path
from typing import Any
from unittest.mock import AsyncMock, MagicMock, patch

import httpx
import pytest
from fastapi import UploadFile
from httpx import ASGITransport, AsyncClient
from PIL import Image
from starlette.requests import Request

from app.api.v1.sessions import _read_bounded_uploads
from app.core.errors import SpliqoBaseError
from app.core.infra.correlation import reset_actor_id, set_actor_id
from app.core.infra.limiter import get_user_or_ip
from app.core.security.kms import InfisicalKMSClient, KMSAuthError, KMSKeyError
from app.integrations import gemini
from app.main import app
from app.schemas.events import JoinEventRequest
from app.services import events_service, sessions_others_service, sessions_service


def _fake_db_cm(conn: Any = None) -> Any:
    target = conn or MagicMock()
    tx = MagicMock()
    tx.__aenter__ = AsyncMock(return_value=tx)
    tx.__aexit__ = AsyncMock(return_value=False)
    target.transaction = MagicMock(return_value=tx)

    @asynccontextmanager
    async def _cm() -> AsyncGenerator[Any]:
        yield target

    return _cm


def test_rate_limiter_uses_actor_id_contextvar_before_ip() -> None:
    scope: dict[str, Any] = {
        "type": "http",
        "method": "GET",
        "path": "/v1/sessions",
        "headers": [],
        "client": ("203.0.113.10", 54321),
    }
    req = Request(scope)
    assert get_user_or_ip(req) == "203.0.113.10"

    tok = set_actor_id("11111111-1111-1111-1111-111111111111")
    try:
        assert get_user_or_ip(req) == "user:11111111-1111-1111-1111-111111111111"
    finally:
        reset_actor_id(tok)


@pytest.mark.asyncio
async def test_middleware_order_and_413_headers() -> None:
    cls_names = [getattr(m.cls, "__name__", "") for m in app.user_middleware]
    # Starlette stores outermost first in user_middleware.
    assert cls_names.index("CorrelationIdMiddleware") < cls_names.index(
        "RequestLoggingMiddleware",
    )
    assert cls_names.index("RequestLoggingMiddleware") < cls_names.index(
        "SecurityHeadersMiddleware",
    )
    assert cls_names.index("SecurityHeadersMiddleware") < cls_names.index(
        "RequestSizeLimitMiddleware",
    )
    assert cls_names.index("RequestSizeLimitMiddleware") < cls_names.index(
        "SlowAPIMiddleware",
    )

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        resp = await client.post(
            "/v1/sessions/draft",
            headers={
                "Content-Length": str(11 * 1024 * 1024),
                "X-Request-ID": "req-phase3-413",
            },
        )
    assert resp.status_code == 413
    assert resp.headers.get("x-request-id") == "req-phase3-413"
    assert resp.headers.get("x-content-type-options") == "nosniff"
    assert resp.json()["error"]["code"] == "payload_too_large"


@pytest.mark.asyncio
async def test_read_bounded_uploads_rejects_excess_pages_and_oversized_file() -> None:
    too_many = [
        UploadFile(file=BytesIO(b"a"), filename=f"p{i}.jpg")
        for i in range(gemini.MAX_RECEIPT_PAGES + 1)
    ]
    with pytest.raises(SpliqoBaseError) as exc_info:
        await _read_bounded_uploads(None, too_many, missing_message="missing")
    assert exc_info.value.code == "invalid_page_count"

    oversized = UploadFile(
        file=BytesIO(b"x" * (gemini.MAX_RECEIPT_BYTES + 10)),
        filename="big.jpg",
    )
    with pytest.raises(SpliqoBaseError) as size_exc:
        await _read_bounded_uploads(oversized, None, missing_message="missing")
    assert size_exc.value.code == "file_too_large"


def test_gemini_decompression_bomb_rejected() -> None:
    with (
        patch.object(
            gemini.Image,
            "open",
            side_effect=Image.DecompressionBombError("too many pixels"),
        ),
        pytest.raises(SpliqoBaseError) as exc_info,
    ):
        gemini._sanitize_image_sync(b"fake-image")
    assert exc_info.value.code == "invalid_file_header"
    assert exc_info.value.status_code == 400


@pytest.mark.asyncio
async def test_kms_handles_invalid_json_and_oversized_response() -> None:
    async def _bad_json_handler(_request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, content=b"not-json")

    async with httpx.AsyncClient(
        transport=httpx.MockTransport(_bad_json_handler),
    ) as client:
        kms = InfisicalKMSClient(
            api_url="https://kms.test/api",
            key_id="k1",
            client_id="cid",
            client_secret="csec",
            http_client=client,
        )
        with pytest.raises(KMSAuthError):
            await kms._get_access_token()

    async def _huge_handler(_request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, content=b"{" + b"a" * 70_000 + b"}")

    async with httpx.AsyncClient(
        transport=httpx.MockTransport(_huge_handler),
    ) as client:
        kms = InfisicalKMSClient(
            api_url="https://kms.test/api",
            key_id="k1",
            client_id="cid",
            client_secret="csec",
            http_client=client,
        )
        kms._access_token = "tok"
        kms._token_expires_at = 9_999_999_999.0
        with pytest.raises(KMSKeyError):
            await kms._kms_post("encrypt", {"plaintext": "aaaa"})


@pytest.mark.asyncio
async def test_join_event_locks_event_before_invite() -> None:
    call_order: list[str] = []
    invite_row = {
        "id": "inv-1",
        "event_id": "11111111-1111-1111-1111-111111111111",
        "expires_at": None,
        "revoked_at": None,
        "max_uses": None,
        "use_count": 0,
    }

    async def _get_invite(_conn: Any, _h: str, *, for_update: bool = False) -> dict[str, Any]:
        call_order.append(f"get_invite(for_update={for_update})")
        return invite_row

    async def _lock_event(_conn: Any, _eid: str) -> dict[str, Any]:
        call_order.append("lock_event_for_update")
        return {"id": "11111111-1111-1111-1111-111111111111", "status": "open"}

    def _identity(row: dict[str, Any]) -> dict[str, Any]:
        return row

    with (
        patch.object(events_service, "get_db_connection", _fake_db_cm()),
        patch.object(events_service.events_repo, "get_event_invite_by_hash", side_effect=_get_invite),
        patch.object(events_service.events_repo, "lock_event_for_update", side_effect=_lock_event),
        patch.object(
            events_service.events_repo,
            "get_active_member_by_user",
            AsyncMock(return_value={"id": "mem-1"}),
        ),
        patch.object(
            events_service,
            "_validate_invite_row",
            side_effect=_identity,
        ),
    ):
        resp = await events_service.join_event_via_invite(
            user_id="22222222-2222-2222-2222-222222222222",
            data=JoinEventRequest(token="a" * 32, display_name="Alice"),
        )

    assert resp.already_member is True
    assert call_order == [
        "get_invite(for_update=False)",
        "lock_event_for_update",
        "get_invite(for_update=True)",
    ]


@pytest.mark.asyncio
async def test_payment_intent_phone_strips_plus91() -> None:
    fake_enc = MagicMock()
    fake_enc.decrypt = AsyncMock(return_value="+919876543210")

    event_transfer = {
        "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
        "from_user_id": "11111111-1111-1111-1111-111111111111",
        "to_user_id": "22222222-2222-2222-2222-222222222222",
        "to_name": "Host",
        "amount_paise": 5000,
        "pay_status": "unpaid",
    }
    with (
        patch.object(events_service, "get_db_connection", _fake_db_cm()),
        patch.object(events_service, "get_envelope_encryptor", return_value=fake_enc),
        patch.object(
            events_service.events_repo,
            "get_event_by_id",
            AsyncMock(return_value={"status": "settling"}),
        ),
        patch.object(
            events_service.events_repo,
            "get_event_settlement",
            AsyncMock(return_value=event_transfer),
        ),
        patch.object(
            events_service.settlements_repo,
            "list_active_payout_profiles",
            AsyncMock(return_value=[]),
        ),
        patch.object(
            events_service.users_repo,
            "get_user_profile",
            AsyncMock(return_value={"phone_number_encrypted": b"enc"}),
        ),
    ):
        ev_intent = await events_service.get_event_settlement_payment_intent(
            user_id="11111111-1111-1111-1111-111111111111",
            event_id="33333333-3333-3333-3333-333333333333",
            settlement_id="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
        )
    assert ev_intent.payout_method_value == "9876543210"

    with (
        patch.object(sessions_others_service, "get_db_connection", _fake_db_cm()),
        patch.object(
            sessions_others_service,
            "get_envelope_encryptor",
            return_value=fake_enc,
        ),
        patch.object(
            sessions_others_service.sessions_repo,
            "get_session_by_id",
            AsyncMock(return_value={"status": "finalized"}),
        ),
        patch.object(
            sessions_others_service.sessions_repo,
            "get_session_transfer",
            AsyncMock(return_value=event_transfer),
        ),
        patch.object(
            sessions_others_service.settlements_repo,
            "list_active_payout_profiles",
            AsyncMock(return_value=[]),
        ),
        patch.object(
            sessions_others_service.users_repo,
            "get_user_profile",
            AsyncMock(return_value={"phone_number_encrypted": b"enc"}),
        ),
    ):
        st_intent = await sessions_others_service.get_session_transfer_payment_intent(
            user_id="11111111-1111-1111-1111-111111111111",
            session_id="33333333-3333-3333-3333-333333333333",
            transfer_id="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
        )
    assert st_intent.payout_method_value == "9876543210"


@pytest.mark.asyncio
async def test_sessions_service_captures_runtime_invariant_failure() -> None:
    session_row = {
        "id": "sess-1",
        "subtotal_paise": 1000,
        "total_paise": 1000,
        "category": "food",
    }
    participants = [
        {"id": "p1", "role": "host", "selection_completed_at": "2026-01-01T00:00:00Z"},
    ]
    items = [{"id": "i1", "price_paise": 1000}]
    with (
        patch.object(
            sessions_service.sessions_repo,
            "list_participants",
            AsyncMock(return_value=participants),
        ),
        patch.object(
            sessions_service.sessions_repo,
            "get_session_items",
            AsyncMock(return_value=items),
        ),
        patch.object(
            sessions_service.claims_repo,
            "get_claims_by_session",
            AsyncMock(return_value={"i1": ["p1"]}),
        ),
        patch.object(
            sessions_service,
            "calculate_split",
            side_effect=RuntimeError("sum_invariant_failed"),
        ),
        patch.object(sessions_service, "capture_invariant_violation") as mock_alert,
        pytest.raises(SpliqoBaseError) as exc_info,
    ):
        await sessions_service._compute_and_store_final_settlements(
            MagicMock(),
            "sess-1",
            session_row,
        )
    assert exc_info.value.status_code == 500
    assert exc_info.value.code == "internal_error"
    mock_alert.assert_called_once()


def test_invites_repo_has_no_select_or_returning_star() -> None:
    content = (
        Path(__file__).resolve().parent.parent
        / "app"
        / "repositories"
        / "invites_repo.py"
    ).read_text(encoding="utf-8")
    assert "SELECT *" not in content
    assert "RETURNING *" not in content
