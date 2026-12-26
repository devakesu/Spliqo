"""Pure integer-paise debt simplification & casual split engine for Spliqo.

Zero I/O, zero floats, zero datetime, zero randomness.
Authoritative implementation validated against shared/debt_simplification_vectors.json.
"""

from collections import defaultdict
from dataclasses import dataclass
from typing import Final, Literal

from app.domain.allocation import MAX_RECEIPT_TOTAL_PAISE, split_exact

MAX_EVENT_TOTAL_PAISE: Final[int] = 500_000_000
MAX_CASUAL_WEIGHT: Final[int] = 100_000
PERCENTAGE_BASIS_POINTS_TOTAL: Final[int] = 10_000

CasualSplitMode = Literal["equal", "ratio", "percentage", "exact_paise"]


@dataclass(frozen=True)
class Transfer:
    """Directed integer-paise settlement obligation from one member to another."""

    from_id: str
    to_id: str
    amount_paise: int


def _validate_net_balances(net_balances_paise: dict[str, int]) -> None:
    """Ensure every balance is a strict integer (not bool) and the ledger sums to zero."""
    for uid, amt in net_balances_paise.items():
        if isinstance(amt, bool):
            raise ValueError(f"non_integer_balance:{uid}")
    if sum(net_balances_paise.values()) != 0:
        raise ValueError("unbalanced_ledger")


def _exact_one_to_one_pass(
    debtors: dict[str, int],
    creditors: dict[str, int],
) -> list[Transfer]:
    """Cancel exact 1-to-1 opposite balances deterministically in ascending UUID order."""
    transfers: list[Transfer] = []
    # Match smallest debtor key with smallest creditor key having equal magnitude.
    for d_id in sorted(debtors):
        d_amt = debtors[d_id]
        if d_amt == 0:
            continue
        match_c = next(
            (c_id for c_id in sorted(creditors) if creditors[c_id] == d_amt),
            None,
        )
        if match_c is None:
            continue
        transfers.append(Transfer(from_id=d_id, to_id=match_c, amount_paise=d_amt))
        debtors[d_id] = 0
        creditors[match_c] = 0
    return transfers


def _greedy_settle_pass(
    debtors: dict[str, int],
    creditors: dict[str, int],
) -> list[Transfer]:
    """Greedily match largest debtor to largest creditor with ascending-key tie-break."""
    rem_debtors = [[amt, uid] for uid, amt in debtors.items() if amt > 0]
    rem_creditors = [[amt, uid] for uid, amt in creditors.items() if amt > 0]
    transfers: list[Transfer] = []

    while rem_debtors and rem_creditors:
        rem_debtors.sort(key=lambda pair: (-int(pair[0]), str(pair[1])))
        rem_creditors.sort(key=lambda pair: (-int(pair[0]), str(pair[1])))

        d_amt = int(rem_debtors[0][0])
        d_id = str(rem_debtors[0][1])
        c_amt = int(rem_creditors[0][0])
        c_id = str(rem_creditors[0][1])
        settled = min(d_amt, c_amt)

        transfers.append(Transfer(from_id=d_id, to_id=c_id, amount_paise=settled))

        if d_amt == settled:
            rem_debtors.pop(0)
        else:
            rem_debtors[0][0] = d_amt - settled

        if c_amt == settled:
            rem_creditors.pop(0)
        else:
            rem_creditors[0][0] = c_amt - settled

    return transfers


def _assert_transfer_invariants(
    net_balances_paise: dict[str, int],
    transfers: list[Transfer],
    *,
    check_min_edges: bool,
) -> None:
    """Assert exact per-member conservation, positivity, and transfer bound invariants."""
    delta: dict[str, int] = {uid: 0 for uid in net_balances_paise}
    for t in transfers:
        if t.amount_paise <= 0:
            raise RuntimeError("non_positive_transfer")
        if t.from_id == t.to_id:
            raise RuntimeError("self_transfer")
        delta[t.from_id] -= t.amount_paise
        delta[t.to_id] += t.amount_paise

    for uid, net in net_balances_paise.items():
        if delta[uid] != net:
            raise RuntimeError("net_conservation_failed")

    if check_min_edges:
        non_zero_count = sum(1 for amt in net_balances_paise.values() if amt != 0)
        if len(transfers) > max(0, non_zero_count - 1):
            raise RuntimeError("transfer_count_exceeds_bound")


def simplify_debts(net_balances_paise: dict[str, int]) -> list[Transfer]:
    """MONEY: Collapse net integer-paise balances into at most N-1 transfers.

    Convention: net_i = total_paid_i - total_consumed_i.
    - net_i > 0: creditor (owed money)
    - net_i < 0: debtor (owes money)

    Uses exact 1-to-1 cancellation followed by deterministic greedy largest-match
    with ascending lexicographical key tie-breaking.
    """
    _validate_net_balances(net_balances_paise)
    debtors = {uid: -amt for uid, amt in net_balances_paise.items() if amt < 0}
    creditors = {uid: amt for uid, amt in net_balances_paise.items() if amt > 0}
    if not debtors and not creditors:
        return []

    transfers = _exact_one_to_one_pass(debtors, creditors)
    transfers.extend(_greedy_settle_pass(debtors, creditors))
    _assert_transfer_invariants(net_balances_paise, transfers, check_min_edges=True)
    return transfers


def compute_pairwise_transfers(
    session_nets: list[dict[str, int]],
) -> list[Transfer]:
    """MONEY: Compute direct netted pairwise transfers without cross-person simplification.

    For each session, resolves direct obligations via simplify_debts, aggregates
    directed (u, v) totals across all sessions, then nets opposite (u, v) vs (v, u)
    pairs while preserving every member's exact net balance.
    """
    directed: dict[tuple[str, str], int] = defaultdict(int)
    combined_net: dict[str, int] = defaultdict(int)

    for net in session_nets:
        _validate_net_balances(net)
        for uid, amt in net.items():
            combined_net[uid] += amt
        for t in simplify_debts(net):
            directed[(t.from_id, t.to_id)] += t.amount_paise

    pairs_seen: set[tuple[str, str]] = set()
    transfers: list[Transfer] = []
    for u, v in sorted(directed):
        canon = (u, v) if u < v else (v, u)
        if canon in pairs_seen:
            continue
        pairs_seen.add(canon)
        forward = directed.get((canon[0], canon[1]), 0)
        backward = directed.get((canon[1], canon[0]), 0)
        net_amt = forward - backward
        if net_amt > 0:
            transfers.append(
                Transfer(from_id=canon[0], to_id=canon[1], amount_paise=net_amt),
            )
        elif net_amt < 0:
            transfers.append(
                Transfer(from_id=canon[1], to_id=canon[0], amount_paise=-net_amt),
            )

    transfers.sort(key=lambda t: (-t.amount_paise, t.from_id, t.to_id))
    _assert_transfer_invariants(dict(combined_net), transfers, check_min_edges=False)
    return transfers


def _validate_casual_values(total_paise: int, values: dict[str, int]) -> None:
    if isinstance(total_paise, bool) or not 1 <= total_paise <= MAX_RECEIPT_TOTAL_PAISE:
        raise ValueError("invalid_total_paise")
    if not values:
        raise ValueError("no_split_members")
    for key, val in values.items():
        if isinstance(val, bool) or val < 0:
            raise ValueError(f"invalid_share_value:{key}")


def _split_ratio(total_paise: int, values: dict[str, int]) -> dict[str, int]:
    if any(v > MAX_CASUAL_WEIGHT for v in values.values()):
        raise ValueError("weight_out_of_range")
    if sum(values.values()) <= 0:
        raise ValueError("weights_sum_must_be_positive")
    return split_exact(total_paise, dict(values))


def _split_for_mode(
    total_paise: int,
    mode: CasualSplitMode,
    values: dict[str, int],
) -> dict[str, int]:
    if mode == "equal":
        return split_exact(total_paise, {k: 1 for k in values})
    if mode == "ratio":
        return _split_ratio(total_paise, values)
    if mode == "percentage":
        if sum(values.values()) != PERCENTAGE_BASIS_POINTS_TOTAL:
            raise ValueError("percentages_must_sum_to_10000_bps")
        return split_exact(total_paise, dict(values))
    if mode == "exact_paise":
        if sum(values.values()) != total_paise:
            raise ValueError("exact_shares_do_not_match_total")
        return dict(values)
    raise ValueError("invalid_casual_split_mode")


def compute_casual_shares(
    total_paise: int,
    mode: CasualSplitMode,
    values: dict[str, int],
) -> dict[str, int]:
    """MONEY: Compute exact integer-paise shares for all 4 Casual Purchase split modes.

    - equal:       equal split among all keys in `values`
    - ratio:       non-negative integer weights (sum > 0, each <= MAX_CASUAL_WEIGHT)
    - percentage:  integer basis points (0..10000, summing strictly to 10000)
    - exact_paise: exact non-negative integer paise summing strictly to total_paise
    """
    _validate_casual_values(total_paise, values)
    shares = _split_for_mode(total_paise, mode, values)
    if sum(shares.values()) != total_paise:
        raise RuntimeError("casual_split_sum_invariant_failed")
    if any(v < 0 for v in shares.values()):
        raise RuntimeError("casual_split_negative_share")
    return shares
