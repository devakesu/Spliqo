"""Unit tests for upgraded Gemini Vision receipt parsing (images, multi-page, PDF)."""

import json
from io import BytesIO
from typing import Any
from unittest.mock import AsyncMock, patch

import httpx
import pytest
from PIL import Image

from app.core.config import settings
from app.core.errors import SpliqoBaseError
from app.integrations import gemini
from app.integrations.gemini import (
    GeminiCircuitBreaker,
    ParsedLineItem,
    ParsedMetadataEntry,
    ParsedReceiptData,
    ReceiptUploadPart,
    _build_gemini_payload,
    _detect_gst_bps,
    _expand_quantities,
    _normalize_bill_metadata,
    _reconcile_parsed_receipt,
    _sanitize_image_sync,
    _validate_upload_parts,
    format_session_title,
    parse_receipt_documents,
    validate_receipt_bytes,
)
from app.schemas.sessions import (
    CreateDraftItemSchema,
    CreateDraftSessionRequest,
)


def _make_jpeg_bytes(width: int = 1600, height: int = 900) -> bytes:
    """Create a real in-memory JPEG image using Pillow."""
    img = Image.new("RGB", (width, height), color=(240, 240, 240))
    buf = BytesIO()
    img.save(buf, format="JPEG", quality=80)
    return buf.getvalue()


def _make_png_bytes(width: int = 640, height: int = 480) -> bytes:
    """Create a real in-memory PNG image using Pillow."""
    img = Image.new("RGBA", (width, height), color=(255, 255, 255, 255))
    buf = BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def _make_webp_bytes(width: int = 320, height: int = 240) -> bytes:
    """Create a real in-memory WEBP image using Pillow."""
    img = Image.new("RGB", (width, height), color=(250, 250, 250))
    buf = BytesIO()
    img.save(buf, format="WEBP")
    return buf.getvalue()


def test_validate_receipt_bytes_supported_and_rejected() -> None:
    """JPEG, PNG, WEBP, and PDF magic bytes pass; spoofed/empty files fail."""
    validate_receipt_bytes(_make_jpeg_bytes(100, 100), "image/jpeg")
    validate_receipt_bytes(_make_png_bytes(100, 100), "image/png")
    validate_receipt_bytes(_make_webp_bytes(100, 100), "image/webp")
    validate_receipt_bytes(b"%PDF-1.7\n1 0 obj\n<<>>\nendobj\n", "application/pdf")

    with pytest.raises(SpliqoBaseError) as empty_exc:
        validate_receipt_bytes(b"", "image/jpeg")
    assert empty_exc.value.code == "empty_file"

    with pytest.raises(SpliqoBaseError) as spoof_exc:
        validate_receipt_bytes(b"NOT_A_PDF", "application/pdf")
    assert spoof_exc.value.code == "invalid_file_header"

    with pytest.raises(SpliqoBaseError) as type_exc:
        validate_receipt_bytes(b"GIF89a", "image/gif")
    assert type_exc.value.code == "invalid_file_type"


def test_validate_upload_parts_rejects_mixed_and_excess_pages() -> None:
    """Rejects mixing PDF with images, 0 files, or > 5 pages."""
    jpg = ReceiptUploadPart(data=_make_jpeg_bytes(80, 80), content_type="image/jpeg")
    pdf = ReceiptUploadPart(data=b"%PDF-1.4\n%", content_type="application/pdf")

    assert _validate_upload_parts([jpg, jpg]) is False
    assert _validate_upload_parts([pdf]) is True

    with pytest.raises(SpliqoBaseError) as mixed_exc:
        _validate_upload_parts([jpg, pdf])
    assert mixed_exc.value.code == "mixed_upload_not_allowed"

    with pytest.raises(SpliqoBaseError) as count_exc:
        _validate_upload_parts([jpg] * 6)
    assert count_exc.value.code == "invalid_page_count"


def test_sanitize_image_downscales_and_strips_exif() -> None:
    """Images wider than 1280px are downscaled cleanly and re-encoded as RGB JPEG."""
    raw_bytes = _make_jpeg_bytes(width=2000, height=1000)
    clean_bytes, mime = _sanitize_image_sync(raw_bytes)
    assert mime == "image/jpeg"
    with Image.open(BytesIO(clean_bytes)) as result:
        assert result.width == 1280
        assert result.height == 640
        assert result.mode == "RGB"
        assert len(result.getexif()) == 0


def test_sanitize_corrupted_image_raises_400() -> None:
    """Truncated/polyglot bytes with valid JPEG magic fail Pillow decoding."""
    with pytest.raises(SpliqoBaseError) as exc:
        _sanitize_image_sync(b"\xff\xd8\xff\xe0CORRUPT_PAYLOAD")
    assert exc.value.code == "invalid_file_header"
    assert exc.value.status_code == 400


def test_expand_quantities_uses_split_exact() -> None:
    """Non-divisible line total (₹100.00 / 3) sums exactly without float drift."""
    expanded = _expand_quantities(
        [
            ParsedLineItem(
                name="Shared Naan",
                quantity=3,
                unit_price_paise=3333,
                line_total_paise=10000,
            ),
        ],
    )
    assert len(expanded) == 3
    assert [i.name for i in expanded] == [
        "Shared Naan #1",
        "Shared Naan #2",
        "Shared Naan #3",
    ]
    assert sum(i.price_paise for i in expanded) == 10000
    assert [i.price_paise for i in expanded] == [3334, 3333, 3333]


def test_reconcile_cgst_sgst_and_detect_gst_bps() -> None:
    """Component GST taxes sum cleanly and detect exact slab in integer bps."""
    parsed = ParsedReceiptData(
        merchant_name="MTR",
        items=[
            ParsedLineItem(
                name="Masala Dosa",
                quantity=2,
                unit_price_paise=15000,
                line_total_paise=30000,
            ),
        ],
        subtotal_paise=30000,
        cgst_paise=750,
        sgst_paise=750,
        tax_paise=1500,
        gst_rate_bps=500,
        total_paise=31500,
    )
    expanded = _expand_quantities(parsed.items)
    flags, bps = _reconcile_parsed_receipt(parsed, expanded)
    assert flags == []
    assert bps == 500
    assert _detect_gst_bps(parsed) == 500


def test_reconcile_flags_subtotal_and_total_mismatches() -> None:
    """Mismatched AI subtotal/total is flagged and adjusted to satisfy DB CHECK."""
    parsed = ParsedReceiptData(
        merchant_name="Spice Hub",
        items=[
            ParsedLineItem(
                name="Biryani",
                quantity=1,
                unit_price_paise=25000,
                line_total_paise=25000,
            ),
        ],
        subtotal_paise=24000,
        cgst_paise=600,
        sgst_paise=600,
        tax_paise=1000,
        total_paise=26500,
    )
    expanded = _expand_quantities(parsed.items)
    flags, _ = _reconcile_parsed_receipt(parsed, expanded)
    assert "tax_component_mismatch" in flags
    assert "subtotal_mismatch" in flags
    assert "total_mismatch" in flags
    assert parsed.tax_paise == 1200
    assert parsed.subtotal_paise == 25000
    assert (
        parsed.subtotal_paise
        + parsed.tax_paise
        + parsed.service_charge_paise
        - parsed.discount_paise
        + parsed.round_off_paise
        == parsed.total_paise
    )


def test_circuit_breaker_opens_after_threshold() -> None:
    """Circuit breaker fails fast after consecutive upstream failures."""
    cb = GeminiCircuitBreaker(failure_threshold=2, recovery_seconds=60.0)
    cb.ensure_closed()
    cb.record_failure()
    cb.ensure_closed()
    cb.record_failure()
    with pytest.raises(SpliqoBaseError) as exc:
        cb.ensure_closed()
    assert exc.value.code == "ocr_service_unavailable"
    assert exc.value.status_code == 503
    cb.record_success()
    cb.ensure_closed()


def test_build_gemini_payload_supports_multipage_and_schema() -> None:
    """Payload includes all pages, responseFormat schema, thinkingLevel, and zero temp."""
    parts = [
        ReceiptUploadPart(data=b"\xff\xd8\xff", content_type="image/jpeg"),
        ReceiptUploadPart(data=b"\xff\xd8\xff", content_type="image/jpeg"),
    ]
    payload = _build_gemini_payload(parts)
    content_parts = payload["contents"][0]["parts"]
    assert len(content_parts) == 3  # prompt + 2 pages
    gen_config = payload["generationConfig"]
    assert gen_config["temperature"] == 0.0
    assert gen_config["responseFormat"]["text"]["mimeType"] == "APPLICATION_JSON"
    assert "schema" in gen_config["responseFormat"]["text"]
    assert gen_config["thinkingConfig"]["thinkingLevel"] == settings.gemini_thinking_level


@pytest.mark.asyncio
async def test_parse_receipt_documents_calls_gemini_with_header_key() -> None:
    """API key is sent via header (never query string) and strict JSON is validated."""
    mock_body: dict[str, Any] = {
        "candidates": [
            {
                "content": {
                    "parts": [
                        {
                            "text": json.dumps(
                                {
                                    "merchant_name": "Karim's",
                                    "invoice_number": "#A-109",
                                    "items": [
                                        {
                                            "name": "Mutton Korma",
                                            "quantity": 2,
                                            "unit_price_paise": 35000,
                                            "line_total_paise": 70000,
                                        },
                                    ],
                                    "subtotal_paise": 70000,
                                    "cgst_paise": 1750,
                                    "sgst_paise": 1750,
                                    "igst_paise": 0,
                                    "other_tax_paise": 0,
                                    "tax_paise": 3500,
                                    "gst_rate_bps": 500,
                                    "service_charge_paise": 0,
                                    "discount_paise": 0,
                                    "round_off_paise": 0,
                                    "total_paise": 73500,
                                    "bill_metadata": [
                                        {
                                            "key": "GSTIN",
                                            "value": "07AABCK1234A1Z9",
                                        },
                                        {
                                            "key": "Payment Method",
                                            "value": "Card",
                                        },
                                    ],
                                },
                            ),
                        },
                    ],
                },
            },
        ],
    }
    captured: dict[str, Any] = {}

    async def fake_post(
        url: str,
        headers: dict[str, str],
        json: dict[str, Any],
    ) -> httpx.Response:
        captured["url"] = url
        captured["headers"] = headers
        captured["json"] = json
        return httpx.Response(200, json=mock_body)

    with (
        patch.object(settings, "gemini_api_key", "test-api-key-not-real"),
        patch.object(
            gemini,
            "_post_gemini_with_retry",
            new=AsyncMock(side_effect=fake_post),
        ),
    ):
        result = await parse_receipt_documents(
            [
                ReceiptUploadPart(
                    data=_make_jpeg_bytes(400, 600), content_type="image/jpeg",
                ),
            ],
        )

    assert "key=" not in captured["url"]
    assert captured["headers"]["x-goog-api-key"] == "test-api-key-not-real"
    assert result.parsed.merchant_name == "Karim's"
    assert result.session_title == "Karim's #A-109"
    assert result.bill_metadata["GSTIN"] == "07AABCK1234A1Z9"
    assert result.bill_metadata["Payment Method"] == "Card"
    assert result.bill_metadata["Restaurant Name"] == "Karim's"
    assert result.bill_metadata["Invoice No"] == "A-109"
    assert result.detected_gst_bps == 500
    assert len(result.expanded_items) == 2
    assert result.flags == []


def test_format_session_title_rules() -> None:
    """Appends #No cleanly, strips duplicate #, handles None, and enforces 80-char cap."""
    assert format_session_title("Paragon", "1234") == "Paragon #1234"
    assert format_session_title("Paragon", "#INV-9") == "Paragon #INV-9"
    assert format_session_title("Paragon #1234", "1234") == "Paragon #1234"
    assert format_session_title("Paragon", None) == "Paragon"
    assert format_session_title("Paragon", "   ") == "Paragon"
    long_title = format_session_title("A" * 90, "BILL-7788")
    assert len(long_title) <= 80
    assert long_title.endswith("#BILL-7788")


def test_normalize_bill_metadata_dedupes_and_populates_defaults() -> None:
    """Deduplicates case-insensitive keys and ensures Restaurant Name & Invoice No."""
    parsed = ParsedReceiptData(
        merchant_name="MTR",
        invoice_number="501",
        items=[ParsedLineItem(name="Dosa", unit_price_paise=10000, quantity=1)],
        subtotal_paise=10000,
        total_paise=10000,
        bill_metadata=[
            ParsedMetadataEntry(key="GSTIN", value="29ABCDE1234F1Z5"),
            ParsedMetadataEntry(key="gstin", value="DUPLICATE"),
            ParsedMetadataEntry(key="Table No", value="4"),
        ],
    )
    meta = _normalize_bill_metadata(parsed)
    assert meta["GSTIN"] == "29ABCDE1234F1Z5"
    assert meta["Table No"] == "4"
    assert meta["Restaurant Name"] == "MTR"
    assert meta["Invoice No"] == "501"
    assert len(meta) == 4


def test_draft_schema_validates_bill_metadata_bounds() -> None:
    """Rejects >30 metadata entries and control characters."""
    item = CreateDraftItemSchema(name="Tea", price_paise=2000, position=0)
    ok = CreateDraftSessionRequest(
        title="Cafe",
        subtotal_paise=2000,
        total_paise=2000,
        bill_metadata={"GSTIN": "29ABCDE1234F1Z5"},
        items=[item],
    )
    assert ok.bill_metadata == {"GSTIN": "29ABCDE1234F1Z5"}

    with pytest.raises(ValueError):
        CreateDraftSessionRequest(
            title="Cafe",
            subtotal_paise=2000,
            total_paise=2000,
            bill_metadata={f"Key {i}": "Val" for i in range(31)},
            items=[item],
        )

    with pytest.raises(ValueError):
        CreateDraftSessionRequest(
            title="Cafe",
            subtotal_paise=2000,
            total_paise=2000,
            bill_metadata={"Bad": "line\nbreak"},
            items=[item],
        )
