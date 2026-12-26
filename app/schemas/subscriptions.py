"""Strict Pydantic DTOs for Subscriptions (Fixed & Variable Recurring)."""

import re
import unicodedata
import uuid
from datetime import date, datetime
from typing import Any, Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    StrictBool,
    StrictInt,
    field_validator,
    model_validator,
)

from app.domain.allocation import MAX_RECEIPT_TOTAL_PAISE
from app.schemas.payments import normalize_upi_id, normalize_upi_mobile
from app.schemas.users import normalize_e164_phone

MAX_RECURRING_MEMBERS = 30
MAX_SUBSCRIPTION_WEIGHT = 100_000
MAX_COMBINED_OVERDUE_CYCLES = 24
_CONTROL_CHARS_RE = re.compile(r"[\x00-\x1F\x7F]")

AmountMode = Literal["fixed", "variable"]
CadenceType = Literal["monthly", "bimonthly", "quarterly", "yearly"]
SplitRule = Literal["equal", "weight", "fixed_paise"]
SubscriptionIconKey = Literal[
    "streaming",
    "music",
    "wifi",
    "rent",
    "electricity",
    "water",
    "gas",
    "cloud",
    "gym",
    "subscription",
]


def _clean_str(value: str, min_len: int, max_len: int, field_name: str) -> str:
    cleaned = _CONTROL_CHARS_RE.sub("", unicodedata.normalize("NFC", value)).strip()
    if not min_len <= len(cleaned) <= max_len:
        raise ValueError(f"{field_name} must be {min_len} to {max_len} characters.")
    return cleaned


class TemplatePayoutMethodInput(BaseModel):
    """Default payout method stored FLE-encrypted for a recurring template."""

    model_config = ConfigDict(extra="forbid")

    method_type: Literal["upi_id", "upi_phone"]
    value: str = Field(..., min_length=5, max_length=100)

    @model_validator(mode="after")
    def validate_value(self) -> "TemplatePayoutMethodInput":
        if self.method_type == "upi_id":
            self.value = normalize_upi_id(self.value)
        else:
            self.value = normalize_upi_mobile(self.value)
        return self


class RecurringMemberInput(BaseModel):
    """Strict input describing one recurring template member."""

    model_config = ConfigDict(extra="forbid")

    id: uuid.UUID | None = None
    user_id: uuid.UUID | None = None
    display_name: str = Field(..., min_length=1, max_length=40)
    phone_number: str | None = Field(default=None, min_length=10, max_length=20)
    rule: SplitRule = "equal"
    share_value: StrictInt = Field(default=1, ge=0, le=MAX_RECEIPT_TOTAL_PAISE)
    is_host: StrictBool = False

    @field_validator("display_name")
    @classmethod
    def clean_display_name(cls, v: str) -> str:
        return _clean_str(v, 1, 40, "display_name")

    @field_validator("phone_number")
    @classmethod
    def clean_phone(cls, v: str | None) -> str | None:
        if v is None or not v.strip():
            return None
        return normalize_e164_phone(v)

    @model_validator(mode="after")
    def validate_rule_value(self) -> "RecurringMemberInput":
        if self.rule == "equal" and self.share_value != 1:
            self.share_value = 1
        elif (
            self.rule == "weight"
            and not 1 <= self.share_value <= MAX_SUBSCRIPTION_WEIGHT
        ):
            raise ValueError(
                f"Weight share_value must be between 1 and {MAX_SUBSCRIPTION_WEIGHT}.",
            )
        elif (
            self.rule == "fixed_paise"
            and not 0 <= self.share_value <= MAX_RECEIPT_TOTAL_PAISE
        ):
            raise ValueError("Fixed share_value must be valid integer paise.")
        return self


def _normalize_member_rules(
    split_rule: SplitRule,
    members: list[RecurringMemberInput],
) -> None:
    for m in members:
        m.rule = split_rule
        if split_rule == "equal":
            m.share_value = 1


def _validate_members_against_template(
    mode: AmountMode,
    split_rule: SplitRule,
    default_amount_paise: int | None,
    members: list[RecurringMemberInput],
    *,
    is_draft: bool = False,
) -> None:
    if not is_draft and mode == "fixed" and default_amount_paise is None:
        raise ValueError("Fixed recurring template requires default_amount_paise.")
    if mode == "variable" and default_amount_paise is not None:
        raise ValueError(
            "Variable recurring template must not set default_amount_paise.",
        )
    if mode == "variable" and split_rule == "fixed_paise":
        raise ValueError(
            "Variable recurring template cannot use fixed_paise split rule.",
        )
    if not members or len(members) > MAX_RECURRING_MEMBERS:
        raise ValueError(f"Provide between 1 and {MAX_RECURRING_MEMBERS} members.")
    _normalize_member_rules(split_rule, members)
    if (
        not is_draft
        and split_rule == "fixed_paise"
        and default_amount_paise is not None
        and sum(m.share_value for m in members) != default_amount_paise
    ):
        raise ValueError(
            "Fixed member shares must sum exactly to default_amount_paise.",
        )


class CreateTemplateRequest(BaseModel):
    """Create a Fixed or Variable recurring subscription blueprint."""

    model_config = ConfigDict(extra="forbid")

    title: str = Field(..., min_length=1, max_length=80)
    icon_key: SubscriptionIconKey = "subscription"
    mode: AmountMode
    split_rule: SplitRule = "equal"
    default_amount_paise: StrictInt | None = Field(
        default=None,
        ge=1,
        le=MAX_RECEIPT_TOTAL_PAISE,
    )
    cadence: CadenceType = "monthly"
    billing_day: StrictInt = Field(..., ge=1, le=31)
    first_run_date: date | None = None
    spawn_first_cycle_now: StrictBool = False
    is_draft: StrictBool = False
    members: list[RecurringMemberInput] = Field(
        ...,
        min_length=1,
        max_length=MAX_RECURRING_MEMBERS,
    )
    payout_method: TemplatePayoutMethodInput | None = None

    @field_validator("title")
    @classmethod
    def clean_title(cls, v: str) -> str:
        return _clean_str(v, 1, 80, "title")

    @model_validator(mode="after")
    def validate_template(self) -> "CreateTemplateRequest":
        _validate_members_against_template(
            self.mode,
            self.split_rule,
            self.default_amount_paise,
            self.members,
            is_draft=self.is_draft,
        )
        if not self.is_draft and self.payout_method is None:
            raise ValueError(
                "A default payout UPI method is required to activate a subscription.",
            )
        return self


class UpdateTemplateRequest(BaseModel):
    """Update a recurring template; omitted members are soft-deactivated (churn-safe)."""

    model_config = ConfigDict(extra="forbid")

    title: str | None = Field(default=None, min_length=1, max_length=80)
    icon_key: SubscriptionIconKey | None = None
    split_rule: SplitRule | None = None
    default_amount_paise: StrictInt | None = Field(
        default=None,
        ge=1,
        le=MAX_RECEIPT_TOTAL_PAISE,
    )
    cadence: CadenceType | None = None
    billing_day: StrictInt | None = Field(default=None, ge=1, le=31)
    is_active: StrictBool | None = None
    is_draft: StrictBool | None = None
    spawn_first_cycle_now: StrictBool = False
    members: list[RecurringMemberInput] | None = Field(
        default=None,
        min_length=1,
        max_length=MAX_RECURRING_MEMBERS,
    )
    removed_member_ids: list[uuid.UUID] | None = Field(
        default=None,
        max_length=MAX_RECURRING_MEMBERS,
    )
    payout_method: TemplatePayoutMethodInput | None = None

    @field_validator("title")
    @classmethod
    def clean_title(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _clean_str(v, 1, 80, "title")


class MemberWeightOverrideInput(BaseModel):
    """Per-cycle integer weight override (e.g. days stayed for pro-rata utility)."""

    model_config = ConfigDict(extra="forbid")

    participant_id: uuid.UUID
    weight: StrictInt = Field(..., ge=0, le=MAX_SUBSCRIPTION_WEIGHT)


class FinalizeVariableCycleRequest(BaseModel):
    """Host enters/confirms a variable recurring bill and flips draft -> finalized."""

    model_config = ConfigDict(extra="forbid")

    total_paise: StrictInt = Field(..., ge=1, le=MAX_RECEIPT_TOTAL_PAISE)
    bill_metadata: dict[str, str] = Field(default_factory=dict)
    weight_overrides: list[MemberWeightOverrideInput] = Field(
        default_factory=list[MemberWeightOverrideInput],
    )
    payout_method: TemplatePayoutMethodInput | None = None

    @field_validator("bill_metadata")
    @classmethod
    def clean_metadata(cls, v: dict[str, str]) -> dict[str, str]:
        if len(v) > 30:
            raise ValueError("At most 30 metadata entries allowed.")
        cleaned: dict[str, str] = {}
        for k, val in v.items():
            ck = _clean_str(k, 1, 60, "metadata key")
            cv = _clean_str(val, 1, 200, "metadata value")
            cleaned[ck] = cv
        return cleaned


class OverrideCyclePayerRequest(BaseModel):
    """Override the payer/host for one spawned cycle without altering the template."""

    model_config = ConfigDict(extra="forbid")

    new_payer_participant_id: uuid.UUID
    payout_method: TemplatePayoutMethodInput | None = None


class CombinedPaymentIntentRequest(BaseModel):
    """Request host payout details for a combined multi-month overdue bundle."""

    model_config = ConfigDict(extra="forbid")

    session_ids: list[uuid.UUID] = Field(
        ...,
        min_length=1,
        max_length=MAX_COMBINED_OVERDUE_CYCLES,
    )


class CombinedMarkPendingRequest(BaseModel):
    """Participant marks a batch of overdue cycles as paid (pending host confirm)."""

    model_config = ConfigDict(extra="forbid")

    session_ids: list[uuid.UUID] = Field(
        ...,
        min_length=1,
        max_length=MAX_COMBINED_OVERDUE_CYCLES,
    )


class CombinedConfirmItemInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    session_id: uuid.UUID
    participant_id: uuid.UUID


class CombinedConfirmPaymentRequest(BaseModel):
    """Host confirms or rejects a batch of pending subscription settlements."""

    model_config = ConfigDict(extra="forbid")

    action: Literal["confirm_paid", "reject_unpaid"]
    items: list[CombinedConfirmItemInput] = Field(
        ...,
        min_length=1,
        max_length=MAX_COMBINED_OVERDUE_CYCLES,
    )


class CronProcessSubscriptionsRequest(BaseModel):
    """Optional override date for deterministic testing of the daily cron."""

    model_config = ConfigDict(extra="forbid")

    as_of_date: date | None = None


# ---------------------------------------------------------------------------
# Response DTOs
# ---------------------------------------------------------------------------


class RecurringMemberResponse(BaseModel):
    id: str
    template_id: str
    user_id: str | None = None
    role: str
    display_name: str
    rule: str
    share_value: int
    is_active: bool

    @field_validator("id", "template_id", mode="before")
    @classmethod
    def stringify_req_uuid(cls, v: Any) -> str:
        return str(v)

    @field_validator("user_id", mode="before")
    @classmethod
    def stringify_opt_uuid(cls, v: Any) -> str | None:
        return str(v) if v is not None else None


class SubscriptionCycleSummaryResponse(BaseModel):
    session_id: str
    template_id: str | None = None
    cycle_key: str | None = None
    title: str
    status: str
    total_paise: int
    host_id: str
    host_display_name: str
    is_payer_overridden: bool = False
    participant_count: int = 0
    settled_count: int = 0
    my_amount_paise: int | None = None
    my_pay_status: str | None = None
    created_at: datetime | None = None


class RecurringTemplateResponse(BaseModel):
    id: str
    host_id: str
    title: str
    icon_key: str
    mode: str
    split_rule: str
    default_amount_paise: int | None = None
    cadence: str
    billing_day: int
    next_run_date: date
    is_active: bool
    is_draft: bool = False
    is_host: bool = False
    ended_at: datetime | None = None
    active_member_count: int = 0
    unpaid_cycles_count: int = 0
    has_payout_method: bool = False
    latest_cycle_key: str | None = None
    latest_cycle_status: str | None = None
    created_at: datetime | None = None
    updated_at: datetime | None = None


class TemplateDetailResponse(BaseModel):
    template: RecurringTemplateResponse
    members: list[RecurringMemberResponse] = Field(
        default_factory=list[RecurringMemberResponse],
    )
    cycles: list[SubscriptionCycleSummaryResponse] = Field(
        default_factory=list[SubscriptionCycleSummaryResponse],
    )


class OverdueCycleItemResponse(BaseModel):
    session_id: str
    template_id: str | None = None
    template_title: str
    icon_key: str = "subscription"
    cycle_key: str | None = None
    amount_paise: int
    pay_status: str
    created_at: datetime | None = None


class OverdueHostBundleResponse(BaseModel):
    host_id: str
    host_display_name: str
    total_amount_paise: int
    cycles: list[OverdueCycleItemResponse] = Field(
        default_factory=list[OverdueCycleItemResponse],
    )


class HostPendingMemberBundleResponse(BaseModel):
    member_user_id: str | None = None
    member_display_name: str
    total_amount_paise: int
    cycles: list[dict[str, Any]] = Field(default_factory=list[dict[str, Any]])


class OverdueSummaryResponse(BaseModel):
    overdue_by_host: list[OverdueHostBundleResponse] = Field(
        default_factory=list[OverdueHostBundleResponse],
    )
    host_pending_by_member: list[HostPendingMemberBundleResponse] = Field(
        default_factory=list[HostPendingMemberBundleResponse],
    )


class SubscriptionsHubResponse(BaseModel):
    templates: list[RecurringTemplateResponse] = Field(
        default_factory=list[RecurringTemplateResponse],
    )
    overdue_by_host: list[OverdueHostBundleResponse] = Field(
        default_factory=list[OverdueHostBundleResponse],
    )
    host_pending_by_member: list[HostPendingMemberBundleResponse] = Field(
        default_factory=list[HostPendingMemberBundleResponse],
    )
    pending_variable_drafts: list[SubscriptionCycleSummaryResponse] = Field(
        default_factory=list[SubscriptionCycleSummaryResponse],
    )


class ParseUtilityBillResponse(BaseModel):
    provider_name: str
    total_paise: int
    billing_period: str | None = None
    due_date: str | None = None
    bill_metadata: dict[str, str] = Field(default_factory=dict)
    flags: list[str] = Field(default_factory=list)
    needs_review: bool = True
    model_id: str


class OverrideCyclePayerResponse(BaseModel):
    session_id: str
    new_host_id: str
    new_host_display_name: str
    template_host_id: str
    is_payer_overridden: bool = True


class CombinedPaymentIntentResponse(BaseModel):
    host_id: str
    payee_name: str
    payout_method_type: Literal["upi_id", "upi_phone"] | None = None
    payout_method_value: str | None = None
    total_amount_paise: int
    formatted_amount: str
    reference_code: str
    session_ids: list[str] = Field(default_factory=list)
    cycle_labels: list[str] = Field(default_factory=list)


class CombinedPaymentActionResponse(BaseModel):
    updated_count: int
    pay_status: str
    session_ids: list[str] = Field(default_factory=list)


class CronProcessSubscriptionsResponse(BaseModel):
    as_of_date: date
    processed_templates: int
    spawned_fixed: int
    spawned_variable: int
    skipped_duplicates: int
    nudges_day_3: int
    nudges_day_7: int
    errors: int = 0


# ---------------------------------------------------------------------------
# Template Invite & QR Joining DTOs
# ---------------------------------------------------------------------------


class CreateTemplateInviteRequest(BaseModel):
    """Host action to generate a 256-bit invite token for a subscription template."""

    model_config = ConfigDict(extra="forbid")

    revoke_previous: StrictBool = False


class CreateTemplateInviteResponse(BaseModel):
    template_id: str
    invite_token: str
    expires_at: datetime


class RevokeTemplateInvitesResponse(BaseModel):
    template_id: str
    revoked_count: int


class PreviewTemplateInviteRequest(BaseModel):
    """POST body keeps the invite token out of URLs and access logs."""

    model_config = ConfigDict(extra="forbid")

    invite_token: str = Field(..., min_length=16, max_length=128)


class PreviewTemplateInviteResponse(BaseModel):
    template_id: str
    title: str
    icon_key: str
    mode: str
    cadence: str
    default_amount_paise: int | None = None
    host_display_name: str
    member_count: int
    already_member: bool = False


class JoinTemplateRequest(BaseModel):
    """Authenticated user joins a recurring subscription template via invite token."""

    model_config = ConfigDict(extra="forbid")

    invite_token: str = Field(..., min_length=16, max_length=128)
    display_name: str | None = Field(default=None, min_length=1, max_length=40)

    @field_validator("display_name")
    @classmethod
    def clean_optional_name(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _clean_str(v, 1, 40, "display_name")


class JoinTemplateResponse(BaseModel):
    template_id: str
    member_id: str
    title: str
    already_member: bool = False


class EndTemplateResponse(BaseModel):
    template_id: str
    ended_at: datetime
    revoked_invites_count: int = 0
