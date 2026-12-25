"""Pydantic schemas for payments, settlement, and UPI intents."""

import re
import unicodedata
import uuid
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.schemas.users import normalize_e164_phone

MAX_PAYOUT_UPI_IDS = 5

_CONTROL_CHARS_RE = re.compile(r"[\x00-\x1F\x7F]")
_WHITESPACE_RE = re.compile(r"\s")
_INDIAN_MOBILE_E164_RE = re.compile(r"^\+91[6-9]\d{9}$")
_UPI_VPA_RE = re.compile(r"^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$")


def normalize_upi_mobile(raw: str) -> str:
    """Canonicalize and validate a 10-digit Indian UPI mobile number (+91[6-9]xxxxxxxxx)."""
    normalized = normalize_e164_phone(raw)
    if not _INDIAN_MOBILE_E164_RE.match(normalized):
        raise ValueError(
            "UPI Phone Number must be a valid 10-digit Indian mobile number (starting with 6-9).",
        )
    return normalized


def normalize_upi_id(raw: str) -> str:
    """Canonicalize and validate a UPI VPA against an allowlist pattern (Section 7.3.7)."""
    cleaned = _CONTROL_CHARS_RE.sub("", unicodedata.normalize("NFC", raw)).strip()
    if _WHITESPACE_RE.search(cleaned):
        raise ValueError("UPI ID must not contain spaces.")
    if not 5 <= len(cleaned) <= 100 or not _UPI_VPA_RE.match(cleaned):
        raise ValueError("Enter a valid UPI ID (e.g. name@okaxis).")
    return cleaned.lower()


class PayoutProfileUpsertRequest(BaseModel):
    """Strict DTO for saving the authenticated user's UPI phone number and up to 5 UPI IDs."""

    model_config = ConfigDict(extra="forbid")

    phone_number: str = Field(..., min_length=10, max_length=20)
    upi_ids: list[str] = Field(..., min_length=1, max_length=MAX_PAYOUT_UPI_IDS)

    @field_validator("phone_number")
    @classmethod
    def validate_phone_number(cls, v: str) -> str:
        """Canonicalize and validate Indian 10-digit UPI mobile number."""
        return normalize_upi_mobile(v)

    @field_validator("upi_ids")
    @classmethod
    def validate_upi_ids(cls, values: list[str]) -> list[str]:
        """Validate 1..5 unique UPI VPAs."""
        if not 1 <= len(values) <= MAX_PAYOUT_UPI_IDS:
            raise ValueError(f"Provide between 1 and {MAX_PAYOUT_UPI_IDS} UPI IDs.")
        normalized: list[str] = []
        seen: set[str] = set()
        for raw in values:
            vpa = normalize_upi_id(raw)
            if vpa in seen:
                raise ValueError("Duplicate UPI IDs are not allowed.")
            seen.add(vpa)
            normalized.append(vpa)
        return normalized


class PayoutProfileResponse(BaseModel):
    """Authenticated caller's decrypted payout configuration for profile editing."""

    phone_number: str | None = None
    masked_phone_number: str | None = None
    upi_ids: list[str] = Field(default_factory=list)


class PaymentIntentResponse(BaseModel):
    """Server-supplied single session payout method for a finalized session (no upi://pay deep link)."""

    payout_method_type: Literal["upi_id", "upi_phone"] | None = None
    payout_method_value: str | None = None
    amount_paise: int
    formatted_amount: str
    payee_name: str
    reference_code: str


class UpdatePayPreferenceRequest(BaseModel):
    """Payload to select payment preference."""

    model_config = ConfigDict(extra="forbid")

    preference: Literal["pay_to_host", "pay_restaurant", "pay_later"]


class ConfirmPaymentRequest(BaseModel):
    """Host action to confirm or reject payment status."""

    model_config = ConfigDict(extra="forbid")

    action: Literal["confirm_paid", "reject_unpaid"]
    target_participant_id: uuid.UUID


class SettlementResponse(BaseModel):
    """Response DTO for participant settlement state."""

    participant_id: str
    session_id: str
    final_amount_paise: int | None
    pay_preference: str
    pay_status: str

    @field_validator("participant_id", "session_id", mode="before")
    @classmethod
    def stringify_uuid(cls, v: Any) -> str:
        return str(v)
