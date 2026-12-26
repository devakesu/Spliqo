"""Shared vector and deterministic property tests for debt simplification & casual splits."""

import json
import random
from pathlib import Path

import pytest

from app.domain.debt_simplifier import (
    PERCENTAGE_BASIS_POINTS_TOTAL,
    compute_casual_shares,
    compute_pairwise_transfers,
    simplify_debts,
)

_VECTORS_PATH = (
    Path(__file__).resolve().parent.parent
    / "shared"
    / "debt_simplification_vectors.json"
)


def _load_vectors() -> list[dict[str, object]]:
    raw = json.loads(_VECTORS_PATH.read_text(encoding="utf-8"))
    return list(raw["vectors"])


@pytest.mark.parametrize("vector", _load_vectors(), ids=lambda v: str(v["name"]))
def test_shared_debt_simplification_vectors(vector: dict[str, object]) -> None:
    net_balances = {
        str(k): int(v)
        for k, v in dict(vector["net_balances_paise"]).items()  # type: ignore[arg-type]
    }
    expected = list(vector["expected_transfers"])  # type: ignore[arg-type]
    actual = simplify_debts(net_balances)
    assert [
        {
            "from_id": t.from_id,
            "to_id": t.to_id,
            "amount_paise": t.amount_paise,
        }
        for t in actual
    ] == expected


def test_simplify_debts_rejects_unbalanced_and_bool() -> None:
    with pytest.raises(ValueError, match="unbalanced_ledger"):
        simplify_debts({"a": 100, "b": -99})
    with pytest.raises(ValueError, match="non_integer_balance"):
        simplify_debts({"a": True, "b": -1})


def test_simplify_debts_property_invariants() -> None:
    rng = random.Random(42)
    for _ in range(120):
        count = rng.randint(2, 30)
        ids = [f"00000000-0000-0000-0000-{i:012x}" for i in range(count)]
        raw_paid = [rng.randint(0, 2_000_000) for _ in range(count)]
        total = sum(raw_paid)
        if total == 0:
            assert simplify_debts({uid: 0 for uid in ids}) == []
            continue
        base, rem = divmod(total, count)
        consumed = [base + (1 if i < rem else 0) for i in range(count)]
        net = {ids[i]: raw_paid[i] - consumed[i] for i in range(count)}
        assert sum(net.values()) == 0

        transfers = simplify_debts(net)
        non_zero = sum(1 for v in net.values() if v != 0)
        assert len(transfers) <= max(0, non_zero - 1)

        delta = {uid: 0 for uid in ids}
        for t in transfers:
            assert t.amount_paise > 0
            assert t.from_id != t.to_id
            delta[t.from_id] -= t.amount_paise
            delta[t.to_id] += t.amount_paise
        assert delta == net


def test_pairwise_transfers_preserve_net_and_net_opposites() -> None:
    s1 = {"a": 1000, "b": -1000}
    s2 = {"a": -400, "b": 400}
    transfers = compute_pairwise_transfers([s1, s2])
    assert len(transfers) == 1
    assert transfers[0].from_id == "b"
    assert transfers[0].to_id == "a"
    assert transfers[0].amount_paise == 600


def test_compute_casual_shares_all_four_modes() -> None:
    assert compute_casual_shares(1000, "equal", {"a": 0, "b": 0, "c": 0}) == {
        "a": 334,
        "b": 333,
        "c": 333,
    }
    assert compute_casual_shares(1000, "ratio", {"a": 2, "b": 1, "c": 1}) == {
        "a": 500,
        "b": 250,
        "c": 250,
    }
    assert compute_casual_shares(
        10000,
        "percentage",
        {"a": 5000, "b": 3000, "c": 2000},
    ) == {"a": 5000, "b": 3000, "c": 2000}
    assert compute_casual_shares(
        1500,
        "exact_paise",
        {"a": 1000, "b": 500, "c": 0},
    ) == {"a": 1000, "b": 500, "c": 0}

    with pytest.raises(ValueError, match="percentages_must_sum_to_10000_bps"):
        compute_casual_shares(
            1000,
            "percentage",
            {"a": PERCENTAGE_BASIS_POINTS_TOTAL - 1, "b": 0},
        )
    with pytest.raises(ValueError, match="exact_shares_do_not_match_total"):
        compute_casual_shares(1000, "exact_paise", {"a": 600, "b": 300})
