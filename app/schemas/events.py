"""Pydantic schemas for Phase 4 Multi-Expense Events & Debt Simplification."""

import uuid
from typing import Any, Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    StrictBool,
    StrictInt,
    field_validator,
)

from app.domain.debt_simplifier import MAX_EVENT_TOTAL_PAISE
from app.schemas.sessions import SessionCategory, normalize_clean_text
from app.schemas.users import normalize_e164_phone

PayoutMethodType = Literal["upi_id", "upi_phone"]

EventStatus = Literal["open", "settling", "settled", "cancelled"]
EventIconKey = Literal[
    "trip",
    "birthday",
    "fest",
    "outing",
    "party",
    "office",
    "event",
]
EventTransferConfirmAction = Literal["confirm_paid", "reject_unpaid"]


class EventMemberInput(BaseModel):
    """Contact member added during event creation or management."""

    model_config = ConfigDict(extra="forbid")

    display_name: str = Field(..., min_length=1, max_length=40)
    phone_number: str = Field(..., min_length=10, max_length=20)

    @field_validator("display_name")
    @classmethod
    def clean_name(cls, v: str) -> str:
        return normalize_clean_text(v)

    @field_validator("phone_number")
    @classmethod
    def clean_phone(cls, v: str) -> str:
        return normalize_e164_phone(v)


class CreateEventRequest(BaseModel):
    """Create a new Multi-Expense Event container."""

    model_config = ConfigDict(extra="forbid")

    title: str = Field(..., min_length=1, max_length=80)
    icon_key: EventIconKey = "event"
    simplify_debts: StrictBool = True
    host_display_name: str = Field(default="Host", min_length=1, max_length=40)
    members: list[EventMemberInput] = Field(
        default_factory=list[EventMemberInput],
        max_length=29,
    )

    @field_validator("title", "host_display_name")
    @classmethod
    def clean_text(cls, v: str) -> str:
        return normalize_clean_text(v)


class UpdateEventRequest(BaseModel):
    """Update title, icon, or simplify_debts toggle while event is open."""

    model_config = ConfigDict(extra="forbid")

    title: str | None = Field(default=None, min_length=1, max_length=80)
    icon_key: EventIconKey | None = None
    simplify_debts: StrictBool | None = None

    @field_validator("title")
    @classmethod
    def clean_title(cls, v: str | None) -> str | None:
        return None if v is None else normalize_clean_text(v)


class AddEventMembersRequest(BaseModel):
    """Add contact-based members (matched to existing accounts via phone blind index)."""

    model_config = ConfigDict(extra="forbid")

    members: list[EventMemberInput] = Field(..., min_length=1, max_length=29)


class EventMemberResponse(BaseModel):
    """Member row returned inside Event Detail."""

    id: str
    event_id: str
    user_id: str | None = None
    role: Literal["host", "participant"]
    display_name: str
    is_active: bool
    is_placeholder: bool
    joined_at: str

    @field_validator("id", "event_id", mode="before")
    @classmethod
    def stringify_id(cls, v: Any) -> str:
        return str(v)

    @field_validator("user_id", mode="before")
    @classmethod
    def stringify_opt_id(cls, v: Any) -> str | None:
        return None if v is None else str(v)


class EventNetBalanceResponse(BaseModel):
    """Trust UX row showing exact Paid - Share = Net integer paise balance."""

    member_id: str
    user_id: str | None = None
    display_name: str
    paid_paise: StrictInt
    consumed_paise: StrictInt
    net_paise: StrictInt


class EventPreviewTransferResponse(BaseModel):
    """Preview transfer calculated while event is still open."""

    from_member_id: str
    to_member_id: str
    from_name: str
    to_name: str
    amount_paise: StrictInt = Field(..., ge=1, le=MAX_EVENT_TOTAL_PAISE)


class EventSessionSummaryResponse(BaseModel):
    """Summary of a linked session inside an Event container."""

    session_id: str
    title: str
    category: SessionCategory
    status: str
    host_id: str
    host_display_name: str
    total_paise: StrictInt
    participant_count: int
    bill_metadata: dict[str, str] = Field(default_factory=dict[str, str])
    created_at: str | None = None
    updated_at: str | None = None


class EventSettlementResponse(BaseModel):
    """Persisted simplified or pairwise transfer row in event_settlements."""

    id: str
    event_id: str
    from_member_id: str
    to_member_id: str
    from_user_id: str | None = None
    to_user_id: str | None = None
    from_name: str
    to_name: str
    amount_paise: StrictInt = Field(..., ge=1, le=MAX_EVENT_TOTAL_PAISE)
    pay_status: Literal["unpaid", "pending", "paid"]
    marked_pending_at: str | None = None
    confirmed_at: str | None = None
    created_at: str | None = None
    updated_at: str | None = None


class EventSummaryResponse(BaseModel):
    """Summary card DTO for Events Hub and Home."""

    id: str
    title: str
    icon_key: EventIconKey
    created_by: str
    status: EventStatus
    simplify_debts: bool
    is_organizer: bool
    member_count: int
    session_count: int
    unresolved_session_count: int
    total_spend_paise: StrictInt
    my_net_paise: StrictInt
    pending_transfer_count: int
    settled_at: str | None = None
    created_at: str | None = None
    updated_at: str | None = None


class EventsHubResponse(BaseModel):
    """Grouped payload for the Events Hub screen."""

    open_events: list[EventSummaryResponse] = Field(
        default_factory=list[EventSummaryResponse],
    )
    settling_events: list[EventSummaryResponse] = Field(
        default_factory=list[EventSummaryResponse],
    )
    settled_events: list[EventSummaryResponse] = Field(
        default_factory=list[EventSummaryResponse],
    )


class EventDetailResponse(BaseModel):
    """Full Event detail including Trust UX balances, linked sessions, and transfers."""

    id: str
    title: str
    icon_key: EventIconKey
    created_by: str
    status: EventStatus
    simplify_debts: bool
    is_organizer: bool
    total_spend_paise: StrictInt
    unresolved_session_count: int
    finalized_session_count: int
    total_settlement_count: int
    paid_settlement_count: int
    pending_settlement_count: int
    members: list[EventMemberResponse] = Field(
        default_factory=list[EventMemberResponse],
    )
    sessions: list[EventSessionSummaryResponse] = Field(
        default_factory=list[EventSessionSummaryResponse],
    )
    net_balances: list[EventNetBalanceResponse] = Field(
        default_factory=list[EventNetBalanceResponse],
    )
    preview_transfers: list[EventPreviewTransferResponse] = Field(
        default_factory=list[EventPreviewTransferResponse],
    )
    settlements: list[EventSettlementResponse] = Field(
        default_factory=list[EventSettlementResponse],
    )
    settled_at: str | None = None
    created_at: str | None = None
    updated_at: str | None = None


class EventInviteResponse(BaseModel):
    """Generated event invite link token returned to the organizer once."""

    event_id: str
    token: str
    expires_at: str
    max_uses: int | None = None


class EventInvitePreviewResponse(BaseModel):
    """Public-safe preview returned before a user confirms joining an event."""

    event_id: str
    title: str
    icon_key: EventIconKey
    organizer_name: str
    member_count: int
    status: EventStatus
    already_member: bool


class JoinEventRequest(BaseModel):
    """Join an event using a valid invite token."""

    model_config = ConfigDict(extra="forbid")

    token: str = Field(..., min_length=16, max_length=128)
    display_name: str | None = Field(default=None, min_length=1, max_length=40)

    @field_validator("token")
    @classmethod
    def strip_token(cls, v: str) -> str:
        return v.strip()

    @field_validator("display_name")
    @classmethod
    def clean_name(cls, v: str | None) -> str | None:
        return None if v is None else normalize_clean_text(v)


class JoinEventResponse(BaseModel):
    """Result returned after joining an event."""

    event_id: str
    member_id: str
    already_member: bool


class AttachSessionRequest(BaseModel):
    """Link an existing standalone session into an open event container."""

    model_config = ConfigDict(extra="forbid")

    session_id: uuid.UUID


class SettleEventResponse(BaseModel):
    """Response returned when an event transitions from open to settling/settled."""

    event_id: str
    status: EventStatus
    simplify_debts: bool
    transfer_count: int
    settlements: list[EventSettlementResponse] = Field(
        default_factory=list[EventSettlementResponse],
    )


class EventSettlementConfirmRequest(BaseModel):
    """Payee (or organizer for placeholder payee) confirmation action."""

    model_config = ConfigDict(extra="forbid")

    action: EventTransferConfirmAction


class EventPaymentIntentResponse(BaseModel):
    """Decrypted UPI hand-off details strictly for the eligible debtor of a transfer."""

    settlement_id: str
    event_id: str
    payee_name: str
    payout_method_type: PayoutMethodType
    payout_method_value: str
    amount_paise: StrictInt = Field(..., ge=1, le=MAX_EVENT_TOTAL_PAISE)
    formatted_amount: str
    reference_code: str
