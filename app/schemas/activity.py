"""Strict Pydantic DTOs for the unified Activity tab overview and history."""

from datetime import date, datetime
from typing import Any, Literal

from pydantic import BaseModel, Field, StrictInt, field_validator

from app.schemas.sessions import SessionCategory
from app.schemas.subscriptions import (
    HostPendingMemberBundleResponse,
    OverdueHostBundleResponse,
    SubscriptionCycleSummaryResponse,
)

ActivityFilterStatus = Literal[
    "all",
    "unpaid",
    "live",
    "settled",
    "drafts",
    "cancelled",
]
ActivityFilterCategory = Literal[
    "all",
    "food",
    "travel",
    "subscription",
    "other_purchase",
    "other_ticket",
]
ActivityNudgeKind = Literal[
    "cycle_created",
    "variable_bill_due",
    "day_3",
    "day_7",
    "manual_host",
]
SessionStatusLiteral = Literal[
    "draft",
    "active",
    "reviewing",
    "finalized",
    "cancelled",
]
PayPreferenceLiteral = Literal[
    "undecided",
    "pay_to_host",
    "pay_restaurant",
    "pay_later",
]
PayStatusLiteral = Literal["unpaid", "pending", "paid"]


class ActivitySessionItem(BaseModel):
    """Unified session summary projected for the Activity overview & ledger."""

    session_id: str
    title: str
    category: SessionCategory = "food"
    status: SessionStatusLiteral
    total_paise: StrictInt = Field(..., ge=0)
    my_role: Literal["host", "participant"]
    is_host: bool
    my_accepted: bool = True
    my_selection_completed: bool = False
    participant_count: int = Field(0, ge=0)
    completed_count: int = Field(0, ge=0)
    host_display_name: str = "Host"
    template_id: str | None = None
    cycle_key: str | None = None
    bill_metadata: dict[str, str] = Field(default_factory=dict[str, str])
    has_transfers: bool = False
    my_final_amount_paise: StrictInt | None = None
    my_pay_preference: PayPreferenceLiteral = "undecided"
    my_pay_status: PayStatusLiteral = "unpaid"
    unpaid_count: int = Field(0, ge=0)
    pay_later_count: int = Field(0, ge=0)
    pending_confirmation_count: int = Field(0, ge=0)
    settled_count: int = Field(0, ge=0)
    outstanding_paise: StrictInt = Field(0, ge=0)
    is_settled: bool = False
    latest_nudge_kind: ActivityNudgeKind | None = None
    latest_nudge_at: datetime | None = None
    my_assigned_item_names: list[str] = Field(default_factory=list[str])
    created_at: datetime | None = None
    updated_at: datetime | None = None
    finalized_at: datetime | None = None

    @field_validator("session_id", mode="before")
    @classmethod
    def stringify_session_id(cls, v: Any) -> str:
        return str(v)

    @field_validator("template_id", mode="before")
    @classmethod
    def stringify_opt_template_id(cls, v: Any) -> str | None:
        return None if v is None else str(v)


class ActivityTransferItem(BaseModel):
    """Standalone multi-payer transfer row projected for the Activity tab."""

    transfer_id: str
    session_id: str
    session_title: str
    session_category: SessionCategory = "other_purchase"
    bill_metadata: dict[str, str] = Field(default_factory=dict[str, str])
    from_name: str
    to_name: str
    direction: Literal["outgoing", "incoming"]
    amount_paise: StrictInt = Field(..., ge=1)
    pay_status: PayStatusLiteral
    marked_pending_at: datetime | None = None
    updated_at: datetime | None = None

    @field_validator("transfer_id", "session_id", mode="before")
    @classmethod
    def stringify_ids(cls, v: Any) -> str:
        return str(v)


class ActivityUpcomingSubscriptionItem(BaseModel):
    """Upcoming active recurring subscription template due within 30 days."""

    template_id: str
    title: str
    icon_key: str = "subscription"
    mode: Literal["fixed", "variable"]
    cadence: Literal["monthly", "bimonthly", "quarterly", "yearly"]
    default_amount_paise: StrictInt | None = None
    next_run_date: date
    is_host: bool = False
    active_member_count: int = Field(0, ge=0)

    @field_validator("template_id", mode="before")
    @classmethod
    def stringify_template_id(cls, v: Any) -> str:
        return str(v)


class ActivityBalanceSummary(BaseModel):
    """Integer-paise summary of strictly finalized obligations (zero estimates)."""

    you_owe_paise: StrictInt = Field(default=0, ge=0)
    you_owe_count: int = Field(default=0, ge=0)
    pay_later_paise: StrictInt = Field(default=0, ge=0)
    pay_later_count: int = Field(default=0, ge=0)
    awaiting_confirmation_outgoing_paise: StrictInt = Field(default=0, ge=0)
    awaiting_confirmation_outgoing_count: int = Field(default=0, ge=0)
    owed_to_you_paise: StrictInt = Field(default=0, ge=0)
    owed_to_you_count: int = Field(default=0, ge=0)
    pending_confirmations_incoming_count: int = Field(default=0, ge=0)
    pending_confirmations_incoming_paise: StrictInt = Field(default=0, ge=0)


class ActivityOverviewResponse(BaseModel):
    """Consolidated Action view response for the Activity tab."""

    balances: ActivityBalanceSummary = Field(default_factory=ActivityBalanceSummary)
    pending_confirmations_sessions: list[ActivitySessionItem] = Field(
        default_factory=list[ActivitySessionItem],
    )
    pending_confirmations_transfers: list[ActivityTransferItem] = Field(
        default_factory=list[ActivityTransferItem],
    )
    host_pending_subscriptions: list[HostPendingMemberBundleResponse] = Field(
        default_factory=list[HostPendingMemberBundleResponse],
    )
    unaccepted_invites: list[ActivitySessionItem] = Field(
        default_factory=list[ActivitySessionItem],
    )
    pending_variable_bills: list[SubscriptionCycleSummaryResponse] = Field(
        default_factory=list[SubscriptionCycleSummaryResponse],
    )
    host_reviewing_sessions: list[ActivitySessionItem] = Field(
        default_factory=list[ActivitySessionItem],
    )
    overdue_subscriptions: list[OverdueHostBundleResponse] = Field(
        default_factory=list[OverdueHostBundleResponse],
    )
    overdue_subscription_nudges: dict[str, ActivityNudgeKind] = Field(
        default_factory=dict[str, ActivityNudgeKind],
    )
    pay_later_sessions: list[ActivitySessionItem] = Field(
        default_factory=list[ActivitySessionItem],
    )
    unpaid_sessions: list[ActivitySessionItem] = Field(
        default_factory=list[ActivitySessionItem],
    )
    outgoing_transfers: list[ActivityTransferItem] = Field(
        default_factory=list[ActivityTransferItem],
    )
    awaiting_confirmation_sessions: list[ActivitySessionItem] = Field(
        default_factory=list[ActivitySessionItem],
    )
    waiting_to_collect_sessions: list[ActivitySessionItem] = Field(
        default_factory=list[ActivitySessionItem],
    )
    incoming_unpaid_transfers: list[ActivityTransferItem] = Field(
        default_factory=list[ActivityTransferItem],
    )
    live_sessions: list[ActivitySessionItem] = Field(
        default_factory=list[ActivitySessionItem],
    )
    draft_sessions: list[ActivitySessionItem] = Field(
        default_factory=list[ActivitySessionItem],
    )
    upcoming_subscriptions: list[ActivityUpcomingSubscriptionItem] = Field(
        default_factory=list[ActivityUpcomingSubscriptionItem],
    )
    total_history_count: int = Field(0, ge=0)


class ActivityHistoryResponse(BaseModel):
    """Keyset-paginated chronological ledger of all user sessions."""

    items: list[ActivitySessionItem] = Field(
        default_factory=list[ActivitySessionItem],
    )
    next_cursor: str | None = None
    has_more: bool = False
