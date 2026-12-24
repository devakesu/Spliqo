"""Pydantic schemas for Sessions and Bill Items."""

import re
import unicodedata
from typing import Any, Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    StrictInt,
    field_validator,
    model_validator,
)

from app.schemas.payments import normalize_upi_id, normalize_upi_mobile

_CONTROL_CHARS_RE = re.compile(r"[\x00-\x1f\x7f]")
SessionCategory = Literal["food", "travel_transit"]
BillItemKind = Literal["standard", "ticket", "shared_fee"]
MAX_BILL_METADATA_ENTRIES = 30
MAX_BILL_METADATA_KEY_LEN = 60
MAX_BILL_METADATA_VALUE_LEN = 200


def normalize_clean_text(value: str) -> str:
    """Canonicalize user text via NFC, trim whitespace, and reject control chars."""
    normalized = unicodedata.normalize("NFC", value).strip()
    if _CONTROL_CHARS_RE.search(normalized):
        raise ValueError("Text must not contain control characters.")
    if not normalized:
        raise ValueError("Text must not be empty.")
    return normalized


def normalize_bill_metadata(raw: dict[str, str]) -> dict[str, str]:
    """Validate and canonicalize bounded non-monetary key-value bill metadata."""
    if len(raw) > MAX_BILL_METADATA_ENTRIES:
        raise ValueError(
            f"Bill metadata cannot exceed {MAX_BILL_METADATA_ENTRIES} entries.",
        )
    cleaned: dict[str, str] = {}
    for raw_key, raw_value in raw.items():
        key = unicodedata.normalize("NFC", raw_key).strip()
        value = unicodedata.normalize("NFC", raw_value).strip()
        if _CONTROL_CHARS_RE.search(key) or _CONTROL_CHARS_RE.search(value):
            raise ValueError("Bill metadata must not contain control characters.")
        if not key or len(key) > MAX_BILL_METADATA_KEY_LEN:
            raise ValueError(
                f"Bill metadata keys must be 1 to {MAX_BILL_METADATA_KEY_LEN} chars.",
            )
        if len(value) > MAX_BILL_METADATA_VALUE_LEN:
            raise ValueError(
                f"Bill metadata values must be at most {MAX_BILL_METADATA_VALUE_LEN} chars.",
            )
        cleaned[key] = value
    return cleaned


class CreateDraftItemSchema(BaseModel):
    """Schema for creating a bill item within a draft."""

    model_config = ConfigDict(extra="forbid")

    name: str = Field(..., min_length=1, max_length=80)
    price_paise: StrictInt = Field(..., ge=1, le=10_000_000)
    position: StrictInt = Field(0, ge=0)
    item_kind: BillItemKind = "standard"

    @field_validator("name")
    @classmethod
    def clean_name(cls, v: str) -> str:
        return normalize_clean_text(v)


class CreateDraftSessionRequest(BaseModel):
    """Request payload to create a new draft session."""

    model_config = ConfigDict(extra="forbid")

    title: str = Field(..., min_length=1, max_length=80)
    category: SessionCategory = "food"
    subtotal_paise: StrictInt = Field(..., ge=1, le=10_000_000)
    tax_paise: StrictInt = Field(0, ge=0)
    service_charge_paise: StrictInt = Field(0, ge=0)
    discount_paise: StrictInt = Field(0, ge=0)
    round_off_paise: StrictInt = Field(0)
    total_paise: StrictInt = Field(..., ge=1, le=10_000_000)
    host_display_name: str = Field("Host", min_length=1, max_length=40)
    bill_metadata: dict[str, str] = Field(default_factory=dict[str, str])
    items: list[CreateDraftItemSchema] = Field(..., min_length=1, max_length=200)

    @field_validator("title", "host_display_name")
    @classmethod
    def clean_text_fields(cls, v: str) -> str:
        return normalize_clean_text(v)

    @field_validator("bill_metadata")
    @classmethod
    def clean_bill_metadata(cls, v: dict[str, str]) -> dict[str, str]:
        return normalize_bill_metadata(v)


class UpdateDraftSessionRequest(BaseModel):
    """Request payload to update a draft session and its line items before activation."""

    model_config = ConfigDict(extra="forbid")

    title: str | None = Field(None, min_length=1, max_length=80)
    subtotal_paise: StrictInt = Field(..., ge=1, le=10_000_000)
    tax_paise: StrictInt = Field(0, ge=0)
    service_charge_paise: StrictInt = Field(0, ge=0)
    discount_paise: StrictInt = Field(0, ge=0)
    round_off_paise: StrictInt = Field(0)
    total_paise: StrictInt = Field(..., ge=1, le=10_000_000)
    bill_metadata: dict[str, str] | None = None
    items: list[CreateDraftItemSchema] = Field(..., min_length=1, max_length=200)

    @field_validator("title")
    @classmethod
    def clean_title(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return normalize_clean_text(v)

    @field_validator("bill_metadata")
    @classmethod
    def clean_bill_metadata(cls, v: dict[str, str] | None) -> dict[str, str] | None:
        if v is None:
            return None
        return normalize_bill_metadata(v)


class PatchDraftSessionRequest(BaseModel):
    """Request payload for partial, optimistic-concurrency updates to a draft session."""

    model_config = ConfigDict(extra="forbid")

    expected_revision: StrictInt | None = Field(None, ge=0)
    title: str | None = Field(None, min_length=1, max_length=80)
    subtotal_paise: StrictInt | None = Field(None, ge=1, le=10_000_000)
    tax_paise: StrictInt | None = Field(None, ge=0)
    service_charge_paise: StrictInt | None = Field(None, ge=0)
    discount_paise: StrictInt | None = Field(None, ge=0)
    round_off_paise: StrictInt | None = None
    total_paise: StrictInt | None = Field(None, ge=1, le=10_000_000)
    bill_metadata: dict[str, str] | None = None
    items: list[CreateDraftItemSchema] | None = Field(None, min_length=1, max_length=200)

    @field_validator("title")
    @classmethod
    def clean_title(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return normalize_clean_text(v)

    @field_validator("bill_metadata")
    @classmethod
    def clean_bill_metadata(cls, v: dict[str, str] | None) -> dict[str, str] | None:
        if v is None:
            return None
        return normalize_bill_metadata(v)


class BillItemResponse(BaseModel):
    """Response DTO for an individual line item."""

    id: str
    session_id: str
    position: int
    name: str
    price_paise: int
    item_kind: str = "standard"

    @field_validator("id", "session_id", mode="before")
    @classmethod
    def stringify_uuid(cls, v: Any) -> str:
        return str(v)


class SessionResponse(BaseModel):
    """Response DTO for session state and item list."""

    id: str
    host_id: str
    title: str
    category: str = "food"
    currency: str
    subtotal_paise: int
    tax_paise: int
    service_charge_paise: int
    discount_paise: int
    round_off_paise: int
    total_paise: int
    status: str
    revision: int
    bill_metadata: dict[str, str] = Field(default_factory=dict[str, str])
    items: list[BillItemResponse] = Field(default_factory=list[BillItemResponse])

    @field_validator("id", "host_id", mode="before")
    @classmethod
    def stringify_uuid(cls, v: Any) -> str:
        return str(v)


class ResolveUnclaimedRequest(BaseModel):
    """Request payload for host bulk resolution of unclaimed items."""

    model_config = ConfigDict(extra="forbid")

    action: Literal["assign_to_participant", "split_all", "host_absorb"]
    target_participant_id: str | None = None
    item_ids: list[str] | None = None


class FinalizeSessionRequest(BaseModel):
    """Strict payload requiring the host's single chosen payout method at finalisation."""

    model_config = ConfigDict(extra="forbid")

    payout_method_type: Literal["upi_id", "upi_phone"]
    payout_method_value: str = Field(..., min_length=5, max_length=100)

    @model_validator(mode="after")
    def validate_payout_method(self) -> "FinalizeSessionRequest":
        """Canonicalize and validate payout_method_value according to payout_method_type."""
        if self.payout_method_type == "upi_id":
            self.payout_method_value = normalize_upi_id(self.payout_method_value)
        else:
            self.payout_method_value = normalize_upi_mobile(self.payout_method_value)
        return self


class FinalizeSessionResponse(BaseModel):
    """Response payload returned when session finalization succeeds."""

    session_id: str
    status: str
    final_amounts: dict[str, int]


class ParsedGroupItemResponse(BaseModel):
    """Pre-expansion grouped line item returned for editing with quantity stepper."""

    name: str
    quantity: int
    unit_price_paise: int
    line_total_paise: int


class ParseReceiptResponse(BaseModel):
    """Response payload returned when receipt image or PDF OCR completes."""

    session: SessionResponse
    needs_review: bool = True
    flags: list[str] = Field(default_factory=list[str])
    parsed_items: list[ParsedGroupItemResponse] = Field(
        default_factory=list[ParsedGroupItemResponse],
    )
    detected_gst_bps: int | None = None
    model_id: str | None = None


class ExistingTicketFingerprint(BaseModel):
    """Fingerprint of an already added travel ticket for duplicate detection."""

    model_config = ConfigDict(extra="forbid")

    image_sha256: str | None = Field(default=None, max_length=128)
    image_dhash: str | None = Field(default=None, max_length=32)
    ticket_ref: str | None = Field(default=None, max_length=80)
    passenger_name: str | None = Field(default=None, max_length=80)
    fare_paise: StrictInt | None = Field(default=None, ge=0, le=10_000_000)


class ParsedTravelPassengerResponse(BaseModel):
    """Extracted passenger or unnamed bus/metro ticket row."""

    name: str | None = None
    fare_paise: int
    boarding: str | None = None
    destination: str | None = None
    seat_or_class: str | None = None
    booking_status: str = "confirmed"
    ticket_ref: str | None = None


class ParsedTravelTicketResponse(BaseModel):
    """Extracted Bus / Metro / Train ticket payload."""

    operator_name: str
    transit_mode: str
    boarding: str | None = None
    destination: str | None = None
    route_summary: str | None = None
    ticket_type: str
    pnr_or_ref: str | None = None
    journey_date: str | None = None
    passengers: list[ParsedTravelPassengerResponse]
    flat_fees_paise: int = 0
    pg_charges_paise: int = 0
    gst_paise: int = 0
    discount_paise: int = 0
    round_off_paise: int = 0
    total_paise: int
    bill_metadata: dict[str, str] = Field(default_factory=dict[str, str])


class TravelDuplicateWarningResponse(BaseModel):
    """Non-blocking duplicate warning emitted during travel ticket parsing."""

    code: str
    message: str
    ticket_index: int
    matched_ref: str | None = None


class TicketFingerprintResponse(BaseModel):
    """Fingerprint metadata for each uploaded ticket document."""

    image_sha256: str | None = None
    image_dhash: str | None = None


class ParseTravelTicketsResponse(BaseModel):
    """Response payload returned when Bus/Metro/Train ticket OCR completes."""

    tickets: list[ParsedTravelTicketResponse]
    image_fingerprints: list[TicketFingerprintResponse] = Field(
        default_factory=list[TicketFingerprintResponse],
    )
    duplicate_warnings: list[TravelDuplicateWarningResponse] = Field(
        default_factory=list[TravelDuplicateWarningResponse],
    )
    flags: list[str] = Field(default_factory=list[str])
    needs_review: bool = True
    model_id: str | None = None


class TicketAssignmentEntry(BaseModel):
    """Host assignment mapping one bill item to zero or more participants."""

    model_config = ConfigDict(extra="forbid")

    item_id: str = Field(..., min_length=1, max_length=64)
    participant_ids: list[str] = Field(default_factory=list, max_length=30)


class UpdateTicketAssignmentsRequest(BaseModel):
    """Request payload for host-managed travel ticket assignments."""

    model_config = ConfigDict(extra="forbid")

    assignments: list[TicketAssignmentEntry] = Field(..., max_length=200)
    sync_shared_fees: bool = True


class UpdateTicketAssignmentsResponse(BaseModel):
    """Response payload after updating host-managed travel ticket assignments."""

    session_id: str
    assigned_item_count: int
    total_claim_count: int
