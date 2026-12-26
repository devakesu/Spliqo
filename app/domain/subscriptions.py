"""Pure subscription scheduling and allocation engine for Spliqo.

MONEY INVARIANTS:
- Integer paise and integer weights ONLY (zero floats, zero Decimal/NUMERIC).
- Reuses `split_exact` from `app.domain.allocation` so Largest Remainder
  rounding and lowercase UUID tie-break match Food/Travel identically.
- Month-end clamping always derives the target day from the stored
  `billing_day` (1..31), never from `anchor.day`, preventing permanent drift.
"""

import calendar
from datetime import date
from typing import Final

from app.domain.allocation import MAX_RECEIPT_TOTAL_PAISE, split_exact

CADENCE_MONTHS: Final[dict[str, int]] = {
    "monthly": 1,
    "bimonthly": 2,
    "quarterly": 3,
    "yearly": 12,
}


def compute_next_run_date(anchor: date, cadence: str, billing_day: int) -> date:
    """Compute next billing date clamped to the target month's last day."""
    months_step = CADENCE_MONTHS.get(cadence)
    if months_step is None:
        raise ValueError("invalid_cadence")
    if not 1 <= billing_day <= 31:
        raise ValueError("invalid_billing_day")

    total_months = (anchor.year * 12 + (anchor.month - 1)) + months_step
    target_year = total_months // 12
    target_month = (total_months % 12) + 1
    last_day = calendar.monthrange(target_year, target_month)[1]
    return date(target_year, target_month, min(billing_day, last_day))


def format_cycle_key(run_date: date, cadence: str) -> str:
    """Return canonical cycle key string unique per template and billing cycle."""
    if cadence not in CADENCE_MONTHS:
        raise ValueError("invalid_cadence")
    if cadence == "quarterly":
        quarter = ((run_date.month - 1) // 3) + 1
        return f"{run_date.year}-Q{quarter}"
    if cadence == "yearly":
        return f"{run_date.year}"
    return f"{run_date.year}-{run_date.month:02d}"


def _split_fixed_paise(
    total_paise: int,
    member_shares: list[tuple[str, str, int]],
) -> dict[str, int]:
    result: dict[str, int] = {}
    for pid, _rule, share_value in member_shares:
        if share_value < 0:
            raise ValueError("negative_fixed_share")
        result[pid] = int(share_value)
    if sum(result.values()) != total_paise:
        raise ValueError("fixed_shares_do_not_match_total")
    return result


def _dispatch_subscription_split(
    total_paise: int,
    split_rule: str,
    member_shares: list[tuple[str, str, int]],
) -> dict[str, int]:
    if split_rule == "equal":
        return split_exact(total_paise, {pid: 1 for pid, _, _ in member_shares})
    if split_rule == "weight":
        weights = {pid: int(val) for pid, _, val in member_shares}
        if any(w < 0 for w in weights.values()) or sum(weights.values()) <= 0:
            raise ValueError("invalid_weights")
        return split_exact(total_paise, weights)
    if split_rule == "fixed_paise":
        return _split_fixed_paise(total_paise, member_shares)
    raise ValueError("invalid_split_rule")


def calculate_subscription_split(
    total_paise: int,
    split_rule: str,
    member_shares: list[tuple[str, str, int]],
) -> dict[str, int]:
    """Compute exact integer-paise shares across subscription cycle members.

    Args:
        total_paise: Positive integer total in paise (1..MAX_RECEIPT_TOTAL_PAISE).
        split_rule: 'equal', 'weight', or 'fixed_paise'.
        member_shares: List of (participant_id, rule, share_value) tuples.

    Returns:
        Mapping of participant_id to exact integer share in paise.
    """
    if not 1 <= total_paise <= MAX_RECEIPT_TOTAL_PAISE:
        raise ValueError("total_out_of_range")
    if not member_shares:
        raise ValueError("no_active_members")

    result = _dispatch_subscription_split(total_paise, split_rule, member_shares)

    if sum(result.values()) != total_paise:
        raise RuntimeError("sum_invariant_failed")
    if any(v < 0 for v in result.values()):
        raise RuntimeError("negative_share")
    return result
