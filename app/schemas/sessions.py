"""Pydantic schemas for Sessions and Bill Items."""

import json
import re
import unicodedata
import uuid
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
SessionCategory = Literal[
    "food",
    "travel_transit",
    "travel_ride",
    "subscription",
    "other_purchase",
    "other_ticket",
]
BillItemKind = Literal[
    "standard",
    "ticket",
    "shared_fee",
    "leg",
    "subscription_cycle",
    "casual_share",
    "event_ticket",
    "addon",
]
RideVehicleType = Literal["auto", "taxi", "self_drive"]
RideDistanceMode = Literal["auto_route", "manual", "equal_legs"]
RideDistanceSource = Literal["osrm", "manual", "equal"]
MAX_BILL_METADATA_ENTRIES = 30
MAX_BILL_METADATA_KEY_LEN = 60
MAX_BILL_METADATA_VALUE_LEN = 200
MAX_BILL_METADATA_BYTES = 8192
MAX_RECEIPT_TOTAL_PAISE = 10_000_000


def _ensure_unique_item_positions(items: list["CreateDraftItemSchema"]) -> None:
    """Fill missing item positions sequentially and reject explicit duplicates."""
    used: set[int] = set()
    for item in items:
        if item.position is not None:
            if item.position in used:
                raise ValueError("Duplicate item position values are not allowed.")
            used.add(item.position)
    next_pos = 0
    for item in items:
        if item.position is None:
            while next_pos in used:
                next_pos += 1
            item.position = next_pos
            used.add(next_pos)
            next_pos += 1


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
    encoded_len = len(json.dumps(cleaned, ensure_ascii=False).encode("utf-8"))
    if encoded_len > MAX_BILL_METADATA_BYTES:
        raise ValueError(
            f"Bill metadata must not exceed {MAX_BILL_METADATA_BYTES} UTF-8 bytes.",
        )
    return cleaned


class CreateDraftItemSchema(BaseModel):
    """Schema for creating a bill item within a draft."""

    model_config = ConfigDict(extra="forbid")

    id: uuid.UUID | None = None
    name: str = Field(..., min_length=1, max_length=80)
    price_paise: StrictInt = Field(..., ge=1, le=MAX_RECEIPT_TOTAL_PAISE)
    position: StrictInt | None = Field(default=None, ge=0)
    item_kind: BillItemKind = "standard"

    @field_validator("name")
    @classmethod
    def clean_name(cls, v: str) -> str:
        return normalize_clean_text(v)


class RideStopInputSchema(BaseModel):
    """Strict ordered stop payload for a travel_ride session."""

    model_config = ConfigDict(extra="forbid")

    stop_order: StrictInt = Field(..., ge=0, le=14)
    label: str = Field(..., min_length=1, max_length=80)
    latitude_e6: StrictInt | None = Field(default=None, ge=-90_000_000, le=90_000_000)
    longitude_e6: StrictInt | None = Field(
        default=None,
        ge=-180_000_000,
        le=180_000_000,
    )
    distance_from_prev_meters: StrictInt | None = Field(
        default=None,
        ge=1,
        le=50_000_000,
    )
    distance_source: RideDistanceSource | None = None

    @field_validator("label")
    @classmethod
    def clean_label(cls, v: str) -> str:
        return normalize_clean_text(v)


class RideDetailsRequest(BaseModel):
    """Structured vehicle, charge pools, and ordered stops for travel_ride sessions."""

    model_config = ConfigDict(extra="forbid")

    vehicle_type: RideVehicleType
    distance_mode: RideDistanceMode
    base_fare_paise: StrictInt = Field(0, ge=0, le=10_000_000)
    fuel_paise: StrictInt = Field(0, ge=0, le=10_000_000)
    tolls_paise: StrictInt = Field(0, ge=0, le=10_000_000)
    other_charges_paise: StrictInt = Field(0, ge=0, le=10_000_000)
    stops: list[RideStopInputSchema] = Field(..., min_length=2, max_length=15)


class RideStopResponse(BaseModel):
    """Response DTO for a single persisted ride stop."""

    id: str | None = None
    stop_order: int
    label: str
    latitude_e6: int | None = None
    longitude_e6: int | None = None
    distance_from_prev_meters: int | None = None
    distance_source: str | None = None

    @field_validator("id", mode="before")
    @classmethod
    def stringify_optional_uuid(cls, v: Any) -> str | None:
        return None if v is None else str(v)


class RideDetailsResponse(BaseModel):
    """Response DTO for structured travel_ride metadata and stops."""

    vehicle_type: str
    distance_mode: str
    base_fare_paise: int
    fuel_paise: int
    tolls_paise: int
    other_charges_paise: int
    stops: list[RideStopResponse] = Field(default_factory=list[RideStopResponse])


class CreateDraftSessionRequest(BaseModel):
    """Request payload to create a new draft session."""

    model_config = ConfigDict(extra="forbid")

    title: str = Field(..., min_length=1, max_length=80)
    category: SessionCategory = "food"
    subtotal_paise: StrictInt = Field(..., ge=1, le=MAX_RECEIPT_TOTAL_PAISE)
    tax_paise: StrictInt = Field(default=0, ge=0, le=MAX_RECEIPT_TOTAL_PAISE)
    service_charge_paise: StrictInt = Field(default=0, ge=0, le=MAX_RECEIPT_TOTAL_PAISE)
    discount_paise: StrictInt = Field(default=0, ge=0, le=MAX_RECEIPT_TOTAL_PAISE)
    round_off_paise: StrictInt = Field(
        default=0,
        ge=-MAX_RECEIPT_TOTAL_PAISE,
        le=MAX_RECEIPT_TOTAL_PAISE,
    )
    total_paise: StrictInt = Field(..., ge=1, le=MAX_RECEIPT_TOTAL_PAISE)
    host_display_name: str = Field(default="Host", min_length=1, max_length=40)
    bill_metadata: dict[str, str] = Field(default_factory=dict[str, str])
    items: list[CreateDraftItemSchema] = Field(..., min_length=1, max_length=200)
    ride_details: RideDetailsRequest | None = None
    event_id: uuid.UUID | None = None

    @field_validator("title", "host_display_name")
    @classmethod
    def clean_text_fields(cls, v: str) -> str:
        return normalize_clean_text(v)

    @field_validator("bill_metadata")
    @classmethod
    def clean_bill_metadata(cls, v: dict[str, str]) -> dict[str, str]:
        return normalize_bill_metadata(v)

    @model_validator(mode="after")
    def validate_item_positions(self) -> "CreateDraftSessionRequest":
        _ensure_unique_item_positions(self.items)
        return self


class UpdateDraftSessionRequest(BaseModel):
    """Request payload to update a draft session and its line items before activation."""

    model_config = ConfigDict(extra="forbid")

    title: str | None = Field(default=None, min_length=1, max_length=80)
    subtotal_paise: StrictInt = Field(..., ge=1, le=MAX_RECEIPT_TOTAL_PAISE)
    tax_paise: StrictInt = Field(default=0, ge=0, le=MAX_RECEIPT_TOTAL_PAISE)
    service_charge_paise: StrictInt = Field(default=0, ge=0, le=MAX_RECEIPT_TOTAL_PAISE)
    discount_paise: StrictInt = Field(default=0, ge=0, le=MAX_RECEIPT_TOTAL_PAISE)
    round_off_paise: StrictInt = Field(
        default=0,
        ge=-MAX_RECEIPT_TOTAL_PAISE,
        le=MAX_RECEIPT_TOTAL_PAISE,
    )
    total_paise: StrictInt = Field(..., ge=1, le=MAX_RECEIPT_TOTAL_PAISE)
    bill_metadata: dict[str, str] | None = None
    items: list[CreateDraftItemSchema] = Field(..., min_length=1, max_length=200)
    ride_details: RideDetailsRequest | None = None
    event_id: uuid.UUID | None = None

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

    @model_validator(mode="after")
    def validate_item_positions(self) -> "UpdateDraftSessionRequest":
        _ensure_unique_item_positions(self.items)
        return self


class PatchDraftSessionRequest(BaseModel):
    """Request payload for partial, optimistic-concurrency updates to a draft session."""

    model_config = ConfigDict(extra="forbid")

    expected_revision: StrictInt | None = Field(default=None, ge=0)
    title: str | None = Field(default=None, min_length=1, max_length=80)
    subtotal_paise: StrictInt | None = Field(
        default=None,
        ge=1,
        le=MAX_RECEIPT_TOTAL_PAISE,
    )
    tax_paise: StrictInt | None = Field(default=None, ge=0, le=MAX_RECEIPT_TOTAL_PAISE)
    service_charge_paise: StrictInt | None = Field(
        default=None,
        ge=0,
        le=MAX_RECEIPT_TOTAL_PAISE,
    )
    discount_paise: StrictInt | None = Field(
        default=None,
        ge=0,
        le=MAX_RECEIPT_TOTAL_PAISE,
    )
    round_off_paise: StrictInt | None = Field(
        default=None,
        ge=-MAX_RECEIPT_TOTAL_PAISE,
        le=MAX_RECEIPT_TOTAL_PAISE,
    )
    total_paise: StrictInt | None = Field(default=None, ge=1, le=MAX_RECEIPT_TOTAL_PAISE)
    bill_metadata: dict[str, str] | None = None
    items: list[CreateDraftItemSchema] | None = Field(
        default=None,
        min_length=1,
        max_length=200,
    )
    ride_details: RideDetailsRequest | None = None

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

    @model_validator(mode="after")
    def validate_item_positions(self) -> "PatchDraftSessionRequest":
        if self.items is not None:
            _ensure_unique_item_positions(self.items)
        return self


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
    template_id: str | None = None
    cycle_key: str | None = None
    event_id: str | None = None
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
    ride_details: RideDetailsResponse | None = None

    @field_validator("id", "host_id", mode="before")
    @classmethod
    def stringify_uuid(cls, v: Any) -> str:
        return str(v)

    @field_validator("event_id", "template_id", mode="before")
    @classmethod
    def stringify_opt_uuid(cls, v: Any) -> str | None:
        return None if v is None else str(v)


class ResolveUnclaimedRequest(BaseModel):
    """Request payload for host bulk resolution of unclaimed items."""

    model_config = ConfigDict(extra="forbid")

    action: Literal["assign_to_participant", "split_all", "host_absorb"]
    target_participant_id: uuid.UUID | None = None
    item_ids: list[uuid.UUID] | None = None


class FinalizeSessionRequest(BaseModel):
    """Strict payload requiring paired payout details when finalizing standalone single-payer sessions."""

    model_config = ConfigDict(extra="forbid")

    payout_method_type: Literal["upi_id", "upi_phone"] | None = None
    payout_method_value: str | None = Field(default=None, min_length=5, max_length=100)

    @model_validator(mode="after")
    def validate_payout_method(self) -> "FinalizeSessionRequest":
        """Ensure payout fields are paired; canonicalize when present."""
        if (self.payout_method_type is None) != (self.payout_method_value is None):
            raise ValueError(
                "payout_method_type and payout_method_value must be provided together.",
            )
        if self.payout_method_type is None or self.payout_method_value is None:
            return self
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

    item_id: uuid.UUID
    participant_ids: list[uuid.UUID] = Field(
        default_factory=list[uuid.UUID],
        max_length=30,
    )


class UpdateTicketAssignmentsRequest(BaseModel):
    """Request payload for host-managed travel ticket assignments."""

    model_config = ConfigDict(extra="forbid")

    assignments: list[TicketAssignmentEntry] = Field(..., max_length=200)
    sync_shared_fees: bool = True
    locked_participant_ids: list[uuid.UUID] = Field(
        default_factory=list[uuid.UUID],
        max_length=30,
    )


class UpdateTicketAssignmentsResponse(BaseModel):
    """Response payload after updating host-managed travel ticket assignments."""

    session_id: str
    assigned_item_count: int
    total_claim_count: int


# ---------------------------------------------------------------------------
# Phase 4: Casual Purchases, Split Payment at Checkout & Event Ticket OCR
# ---------------------------------------------------------------------------


class SessionPayerInput(BaseModel):
    """One participant's upfront payment at checkout (integer paise)."""

    model_config = ConfigDict(extra="forbid")

    participant_id: uuid.UUID
    paid_paise: StrictInt = Field(..., ge=0, le=MAX_RECEIPT_TOTAL_PAISE)


class UpdateSessionPayersRequest(BaseModel):
    """Replace the upfront checkout payers list for a session."""

    model_config = ConfigDict(extra="forbid")

    payers: list[SessionPayerInput] = Field(..., max_length=30)


class SessionPayerResponse(BaseModel):
    """Persisted upfront payment row."""

    id: str
    session_id: str
    participant_id: str
    paid_paise: StrictInt

    @field_validator("id", "session_id", "participant_id", mode="before")
    @classmethod
    def stringify_uuid(cls, v: Any) -> str:
        return str(v)


class SessionTransferResponse(BaseModel):
    """Simplified transfer generated for standalone multi-payer sessions."""

    id: str
    session_id: str
    from_participant_id: str
    to_participant_id: str
    from_user_id: str | None = None
    to_user_id: str | None = None
    from_name: str
    to_name: str
    amount_paise: StrictInt = Field(..., ge=1, le=MAX_RECEIPT_TOTAL_PAISE)
    pay_status: Literal["unpaid", "pending", "paid"]
    marked_pending_at: str | None = None
    confirmed_at: str | None = None

    @field_validator(
        "id", "session_id", "from_participant_id", "to_participant_id", mode="before",
    )
    @classmethod
    def stringify_id(cls, v: Any) -> str:
        return str(v)

    @field_validator("from_user_id", "to_user_id", mode="before")
    @classmethod
    def stringify_opt_id(cls, v: Any) -> str | None:
        return None if v is None else str(v)


class SessionTransferConfirmRequest(BaseModel):
    """Payee (or host for placeholder payee) confirmation action."""

    model_config = ConfigDict(extra="forbid")

    action: Literal["confirm_paid", "reject_unpaid"]


class SessionTransferPaymentIntentResponse(BaseModel):
    """Decrypted UPI payout hand-off for a standalone multi-payer transfer."""

    transfer_id: str
    session_id: str
    payee_name: str
    payout_method_type: Literal["upi_id", "upi_phone"]
    payout_method_value: str
    amount_paise: StrictInt = Field(..., ge=1, le=MAX_RECEIPT_TOTAL_PAISE)
    formatted_amount: str
    reference_code: str


CasualSplitMode = Literal["equal", "ratio", "percentage", "exact_paise"]


class QuickSplitMemberInput(BaseModel):
    """One participant included in a Casual Purchase Quick Split."""

    model_config = ConfigDict(extra="forbid")

    key: str = Field(..., min_length=1, max_length=64)
    display_name: str = Field(..., min_length=1, max_length=40)
    phone_number: str | None = Field(default=None, min_length=10, max_length=20)
    user_id: uuid.UUID | None = None
    is_host: bool = False
    share_value: StrictInt = Field(default=0, ge=0, le=MAX_RECEIPT_TOTAL_PAISE)
    paid_paise: StrictInt = Field(default=0, ge=0, le=MAX_RECEIPT_TOTAL_PAISE)

    @field_validator("display_name")
    @classmethod
    def clean_display_name(cls, v: str) -> str:
        return normalize_clean_text(v)


class CreateQuickSplitRequest(BaseModel):
    """Atomic payload to create and finalize a Casual Purchase Quick Split."""

    model_config = ConfigDict(extra="forbid")

    title: str = Field(..., min_length=1, max_length=80)
    total_paise: StrictInt = Field(..., ge=1, le=MAX_RECEIPT_TOTAL_PAISE)
    split_mode: CasualSplitMode = "equal"
    exclude_payer: bool = False
    split_payment_at_checkout: bool = False
    event_id: uuid.UUID | None = None
    host_display_name: str = Field("Host", min_length=1, max_length=40)
    members: list[QuickSplitMemberInput] = Field(..., min_length=2, max_length=30)
    payout_method_type: Literal["upi_id", "upi_phone"] | None = None
    payout_method_value: str | None = Field(default=None, min_length=5, max_length=100)
    icon_key: str = Field(default="shopping", max_length=32)

    @field_validator("title", "host_display_name")
    @classmethod
    def clean_text_fields(cls, v: str) -> str:
        return normalize_clean_text(v)

    @model_validator(mode="after")
    def validate_quick_split(self) -> "CreateQuickSplitRequest":
        if (self.payout_method_type is None) != (self.payout_method_value is None):
            raise ValueError(
                "payout_method_type and payout_method_value must be provided together.",
            )
        if self.payout_method_type is not None and self.payout_method_value is not None:
            if self.payout_method_type == "upi_id":
                self.payout_method_value = normalize_upi_id(self.payout_method_value)
            else:
                self.payout_method_value = normalize_upi_mobile(
                    self.payout_method_value,
                )
        keys = [m.key for m in self.members]
        if len(keys) != len(set(keys)):
            raise ValueError("Duplicate member keys are not allowed.")
        return self


class CreateQuickSplitResponse(BaseModel):
    """Response returned when a Quick Split session is created and finalized."""

    session: SessionResponse
    final_amounts: dict[str, int]
    transfers: list[SessionTransferResponse] = Field(
        default_factory=list[SessionTransferResponse],
    )


class ParsedEventTicketLineResponse(BaseModel):
    """Expanded single seat-tier ticket line returned from event ticket OCR."""

    tier_name: str
    seat_label: str | None = None
    price_paise: int
    quantity: int = 1


class ParsedEventAddonLineResponse(BaseModel):
    """Expanded single F&B add-on line returned from event ticket OCR."""

    name: str
    price_paise: int
    quantity: int = 1


class ParseEventTicketResponse(BaseModel):
    """Response payload returned when movie/concert/event ticket OCR completes."""

    event_title: str
    venue: str | None = None
    platform: str | None = None
    event_kind: str = "movie"
    event_date: str | None = None
    show_time: str | None = None
    booking_ref: str | None = None
    tickets: list[ParsedEventTicketLineResponse] = Field(
        default_factory=list[ParsedEventTicketLineResponse],
    )
    addons: list[ParsedEventAddonLineResponse] = Field(
        default_factory=list[ParsedEventAddonLineResponse],
    )
    convenience_fees_paise: int = 0
    tax_paise: int = 0
    discount_paise: int = 0
    total_paise: int = 0
    image_fingerprints: list[TicketFingerprintResponse] = Field(
        default_factory=list[TicketFingerprintResponse],
    )
    duplicate_warnings: list[TravelDuplicateWarningResponse] = Field(
        default_factory=list[TravelDuplicateWarningResponse],
    )
    needs_review: bool = True
    model_id: str | None = None
