"""Unit and contract tests for Phase 4 Others (Quick Split, Event Tickets OCR, Events)."""

import pytest
from pydantic import ValidationError

from app.integrations.gemini_event_ticket import (
    DuplicateWarning,
    ParsedEventAddonLine,
    ParsedEventTicketData,
    ParsedEventTicketLine,
    TicketFingerprint,
    _detect_duplicates,
    _expand_addon_lines,
    _expand_ticket_lines,
)
from app.schemas.events import (
    CreateEventRequest,
    EventMemberInput,
    JoinEventRequest,
)
from app.schemas.sessions import (
    CreateDraftItemSchema,
    CreateQuickSplitRequest,
    FinalizeSessionRequest,
    QuickSplitMemberInput,
)
from app.services._sessions_ride_validation import validate_item_kinds_for_category
from app.services.events_service import _compute_ledger
from app.services.sessions_others_service import _validate_quick_split_inputs


def test_quick_split_exclude_payer_and_checkout_reconciliation() -> None:
    req = CreateQuickSplitRequest(
        title="Birthday Gift",
        total_paise=150000,
        split_mode="equal",
        exclude_payer=True,
        split_payment_at_checkout=True,
        host_display_name="Alice",
        members=[
            QuickSplitMemberInput(
                key="h",
                display_name="Alice",
                is_host=True,
                paid_paise=100000,
            ),
            QuickSplitMemberInput(
                key="b",
                display_name="Bob",
                paid_paise=50000,
            ),
            QuickSplitMemberInput(
                key="c",
                display_name="Cara",
                paid_paise=0,
            ),
        ],
    )
    host_m, share_members, shares = _validate_quick_split_inputs(req)
    assert host_m.key == "h"
    assert [m.key for m in share_members] == ["b", "c"]
    assert shares == {"b": 75000, "c": 75000}


def test_quick_split_rejects_unbalanced_checkout_payers() -> None:
    req = CreateQuickSplitRequest(
        title="Blinkit Order",
        total_paise=100000,
        split_mode="equal",
        split_payment_at_checkout=True,
        host_display_name="Alice",
        members=[
            QuickSplitMemberInput(
                key="h",
                display_name="Alice",
                is_host=True,
                paid_paise=40000,
            ),
            QuickSplitMemberInput(
                key="b",
                display_name="Bob",
                paid_paise=40000,
            ),
        ],
    )
    with pytest.raises(Exception, match="Checkout payer amounts"):
        _validate_quick_split_inputs(req)


def test_finalize_request_requires_paired_payout_fields() -> None:
    # Both None is valid at schema level (for event-linked sessions).
    ok_empty = FinalizeSessionRequest()
    assert ok_empty.payout_method_type is None
    assert ok_empty.payout_method_value is None

    # Only one present must fail validation.
    with pytest.raises(ValidationError):
        FinalizeSessionRequest(payout_method_type="upi_id")

    # Valid paired UPI ID.
    ok_upi = FinalizeSessionRequest(
        payout_method_type="upi_id",
        payout_method_value="alice@okaxis",
    )
    assert ok_upi.payout_method_value == "alice@okaxis"


def test_item_kind_isolation_for_others_categories() -> None:
    validate_item_kinds_for_category(
        "other_purchase",
        [
            CreateDraftItemSchema(
                name="Share", price_paise=5000, item_kind="casual_share",
            ),
            CreateDraftItemSchema(name="Item", price_paise=1000, item_kind="standard"),
        ],
    )
    validate_item_kinds_for_category(
        "other_ticket",
        [
            CreateDraftItemSchema(
                name="Gold", price_paise=35000, item_kind="event_ticket",
            ),
            CreateDraftItemSchema(name="Popcorn", price_paise=45000, item_kind="addon"),
            CreateDraftItemSchema(name="Fee", price_paise=5000, item_kind="shared_fee"),
        ],
    )
    with pytest.raises(Exception, match="Event ticket splits"):
        validate_item_kinds_for_category(
            "other_ticket",
            [
                CreateDraftItemSchema(
                    name="Bad", price_paise=1000, item_kind="casual_share",
                ),
            ],
        )
    with pytest.raises(Exception, match="Casual purchases"):
        validate_item_kinds_for_category(
            "other_purchase",
            [
                CreateDraftItemSchema(
                    name="Bad", price_paise=1000, item_kind="event_ticket",
                ),
            ],
        )


def test_event_ticket_expansion_and_duplicate_warnings() -> None:
    tickets = _expand_ticket_lines(
        [
            ParsedEventTicketLine(
                tier_name="Gold", seat_label="G1", price_paise=1000, quantity=3,
            ),
        ],
    )
    assert [t.price_paise for t in tickets] == [334, 333, 333]
    assert sum(t.price_paise for t in tickets) == 1000

    addons = _expand_addon_lines(
        [ParsedEventAddonLine(name="Coke", price_paise=501, quantity=2)],
    )
    assert [a.price_paise for a in addons] == [251, 250]

    parsed = ParsedEventTicketData(
        event_title="Coldplay",
        event_kind="concert",
        tickets=tickets,
        addons=addons,
        convenience_fees_paise=8500,
    )
    assert parsed.convenience_fees_paise == 8500

    existing = [
        TicketFingerprint(
            image_sha256="abc123",
            image_dhash="0000000000000000",
            ticket_ref="BMS-999",
        ),
    ]
    incoming = [
        TicketFingerprint(
            image_sha256="abc123",
            image_dhash="0000000000000000",
            ticket_ref="bms 999",
        ),
    ]
    warnings: list[DuplicateWarning] = _detect_duplicates(incoming, existing)
    codes = {w.code for w in warnings}
    assert "exact_image_duplicate" in codes
    assert "duplicate_ticket_ref" in codes


def test_event_ledger_computes_multi_payer_and_single_payer_correctly() -> None:
    members = [
        {
            "id": "m1",
            "user_id": "u1",
            "display_name": "Alice",
            "phone_number_bidx": None,
        },
        {"id": "m2", "user_id": "u2", "display_name": "Bob", "phone_number_bidx": None},
        {
            "id": "m3",
            "user_id": "u3",
            "display_name": "Cara",
            "phone_number_bidx": None,
        },
    ]
    sessions = [
        # Session 1: single payer (Alice paid 900, each consumed 300)
        {"id": "s1", "status": "finalized", "total_paise": 90000},
        # Session 2: multi-payer (Bob paid 600, Cara paid 300; Alice consumed 300, Bob 300, Cara 300)
        {"id": "s2", "status": "finalized", "total_paise": 90000},
        # Draft session must be excluded from ledger
        {"id": "s3", "status": "draft", "total_paise": 50000},
    ]
    parts_by_sess = {
        "s1": [
            {
                "id": "p1a",
                "user_id": "u1",
                "role": "host",
                "display_name": "Alice",
                "phone_number_bidx": None,
            },
            {
                "id": "p1b",
                "user_id": "u2",
                "role": "participant",
                "display_name": "Bob",
                "phone_number_bidx": None,
            },
            {
                "id": "p1c",
                "user_id": "u3",
                "role": "participant",
                "display_name": "Cara",
                "phone_number_bidx": None,
            },
        ],
        "s2": [
            {
                "id": "p2a",
                "user_id": "u1",
                "role": "host",
                "display_name": "Alice",
                "phone_number_bidx": None,
            },
            {
                "id": "p2b",
                "user_id": "u2",
                "role": "participant",
                "display_name": "Bob",
                "phone_number_bidx": None,
            },
            {
                "id": "p2c",
                "user_id": "u3",
                "role": "participant",
                "display_name": "Cara",
                "phone_number_bidx": None,
            },
        ],
    }
    settlements_by_sess = {
        "s1": [
            {"participant_id": "p1a", "final_amount_paise": 30000},
            {"participant_id": "p1b", "final_amount_paise": 30000},
            {"participant_id": "p1c", "final_amount_paise": 30000},
        ],
        "s2": [
            {"participant_id": "p2a", "final_amount_paise": 30000},
            {"participant_id": "p2b", "final_amount_paise": 30000},
            {"participant_id": "p2c", "final_amount_paise": 30000},
        ],
    }
    payers_by_sess = {
        "s1": [],
        "s2": [
            {"participant_id": "p2b", "paid_paise": 60000},
            {"participant_id": "p2c", "paid_paise": 30000},
        ],
    }
    paid, consumed, net, session_nets = _compute_ledger(
        members=members,
        sessions=sessions,
        participants_by_session=parts_by_sess,
        settlements_by_session=settlements_by_sess,
        payers_by_session=payers_by_sess,
    )
    assert paid == {"m1": 90000, "m2": 60000, "m3": 30000}
    assert consumed == {"m1": 60000, "m2": 60000, "m3": 60000}
    assert net == {"m1": 30000, "m2": 0, "m3": -30000}
    assert sum(net.values()) == 0
    assert len(session_nets) == 2


def test_event_schemas_reject_unknown_fields() -> None:
    with pytest.raises(ValidationError):
        CreateEventRequest(
            title="Munnar",
            icon_key="trip",
            unknown_field="nope",  # type: ignore[call-arg]
        )
    req = CreateEventRequest(
        title="Munnar Trip",
        icon_key="trip",
        members=[EventMemberInput(display_name="Bob", phone_number="9876543210")],
    )
    assert req.members[0].phone_number == "+919876543210"
    with pytest.raises(ValidationError):
        JoinEventRequest(token="short")
