"""Pure integer-paise Shared Segment calculator for Travel Rides.

Models shared-vehicle rides (Auto, Taxi/Cab, Self-Drive Fuel) as consecutive
legs between ordered stops. Each leg's price is allocated using the Largest
Remainder Method (`split_exact`) with zero floats, zero I/O, and zero side
effects. Mirrors `spliqo_client/lib/domain/travel/ride_segment_calculator.dart`.
"""

from dataclasses import dataclass
from typing import Final

from app.domain.allocation import MAX_RECEIPT_TOTAL_PAISE, split_exact

MIN_RIDE_STOPS: Final[int] = 2
MAX_RIDE_STOPS: Final[int] = 15
MAX_LEG_NAME_LEN: Final[int] = 80
MAX_LEG_DISTANCE_METERS: Final[int] = 50_000_000
_ARROW: Final[str] = " → "


@dataclass(frozen=True)
class RideStopInput:
    """Single ordered stop input for shared-segment calculation."""

    stop_order: int
    label: str
    distance_from_prev_meters: int | None = None
    distance_source: str | None = None


@dataclass(frozen=True)
class ComputedRideLeg:
    """Computed consecutive route leg corresponding 1:1 to a bill_items row."""

    position: int
    name: str
    price_paise: int
    weight: int
    distance_meters: int | None


@dataclass(frozen=True)
class RideCalculationResult:
    """Exact integer-paise calculation output for a travel_ride session."""

    legs: tuple[ComputedRideLeg, ...]
    subtotal_paise: int
    service_charge_paise: int
    tax_paise: int
    discount_paise: int
    round_off_paise: int
    total_paise: int


def format_leg_name(start_label: str, end_label: str) -> str:
    """Format '<start> → <end>' with balanced truncation to <= 80 chars."""
    start = start_label.strip() or "Start"
    end = end_label.strip() or "End"
    combined = f"{start}{_ARROW}{end}"
    if len(combined) <= MAX_LEG_NAME_LEN:
        return combined

    budget = MAX_LEG_NAME_LEN - len(_ARROW)
    half = budget // 2
    if len(start) <= half:
        left = start
        right_max = budget - len(left)
        right = f"{end[: max(1, right_max - 1)].rstrip()}…"
    elif len(end) <= half:
        right = end
        left_max = budget - len(right)
        left = f"{start[: max(1, left_max - 1)].rstrip()}…"
    else:
        left = f"{start[: max(1, half - 1)].rstrip()}…"
        right_max = budget - len(left)
        right = f"{end[: max(1, right_max - 1)].rstrip()}…"
    return f"{left}{_ARROW}{right}"[:MAX_LEG_NAME_LEN]


def _validate_single_stop(
    idx: int,
    stop: RideStopInput,
    distance_mode: str,
) -> None:
    if stop.stop_order != idx:
        raise ValueError("Ride stops must be ordered consecutively from 0.")
    if not stop.label.strip():
        raise ValueError("Stop labels must not be empty.")
    if idx == 0:
        if stop.distance_from_prev_meters is not None:
            raise ValueError("First stop cannot have distance_from_prev_meters.")
        return
    if distance_mode == "equal_legs":
        return
    dist = stop.distance_from_prev_meters
    if dist is None or dist < 1 or dist > MAX_LEG_DISTANCE_METERS:
        raise ValueError(
            "Each leg requires a positive integer distance in meters.",
        )


def _validate_ride_stops(stops: list[RideStopInput], distance_mode: str) -> None:
    if len(stops) < MIN_RIDE_STOPS or len(stops) > MAX_RIDE_STOPS:
        raise ValueError(
            f"Ride must have between {MIN_RIDE_STOPS} and {MAX_RIDE_STOPS} stops.",
        )
    for idx, stop in enumerate(stops):
        _validate_single_stop(idx, stop, distance_mode)


def _validate_cost_pools(
    base_fare_paise: int,
    fuel_paise: int,
    tolls_paise: int,
    other_charges_paise: int,
    tax_paise: int,
    discount_paise: int,
) -> tuple[int, int]:
    """Validate non-negative integer pools and return (subtotal_paise, service_charge_paise)."""
    amounts = (
        base_fare_paise,
        fuel_paise,
        tolls_paise,
        other_charges_paise,
        tax_paise,
        discount_paise,
    )
    if any(a < 0 for a in amounts):
        raise ValueError("Ride amounts cannot be negative.")
    # MONEY: pure integer paise arithmetic only.
    primary_pool = base_fare_paise + fuel_paise
    extra_pool = tolls_paise + other_charges_paise
    if primary_pool > 0:
        return primary_pool, extra_pool
    if extra_pool > 0:
        return extra_pool, 0
    raise ValueError("Ride must have at least one positive charge.")


def _apply_zero_paisa_guard(
    allocated: dict[str, int],
    keys: list[str],
) -> dict[str, int]:
    """Ensure every leg holds >= 1 paisa without changing the exact subtotal sum."""
    adjusted = dict(allocated)
    zero_keys = [k for k in keys if adjusted[k] == 0]
    for zkey in zero_keys:
        donor = max(
            (k for k in keys if adjusted[k] > 1),
            key=lambda k: (adjusted[k], -keys.index(k)),
            default=None,
        )
        if donor is None:
            raise ValueError(
                "Insufficient subtotal to allocate at least 1 paisa per leg.",
            )
        adjusted[donor] -= 1
        adjusted[zkey] += 1
    return adjusted


def calculate_ride_legs(
    *,
    stops: list[RideStopInput],
    distance_mode: str,
    base_fare_paise: int,
    fuel_paise: int,
    tolls_paise: int,
    other_charges_paise: int,
    tax_paise: int = 0,
    discount_paise: int = 0,
    round_off_paise: int = 0,
) -> RideCalculationResult:
    """Compute exact integer-paise leg allocations for a shared-vehicle ride."""
    if distance_mode not in ("auto_route", "manual", "equal_legs"):
        raise ValueError("Unsupported distance_mode.")

    _validate_ride_stops(stops, distance_mode)
    subtotal_paise, service_charge_paise = _validate_cost_pools(
        base_fare_paise=base_fare_paise,
        fuel_paise=fuel_paise,
        tolls_paise=tolls_paise,
        other_charges_paise=other_charges_paise,
        tax_paise=tax_paise,
        discount_paise=discount_paise,
    )

    leg_count = len(stops) - 1
    if subtotal_paise < leg_count:
        raise ValueError(
            "Ride subtotal must be at least 1 paisa per leg.",
        )

    total_paise = (
        subtotal_paise
        + tax_paise
        + service_charge_paise
        - discount_paise
        + round_off_paise
    )
    if total_paise < 1 or total_paise > MAX_RECEIPT_TOTAL_PAISE:
        raise ValueError("Ride total_paise is out of allowed bounds.")

    keys: list[str] = []
    weights: dict[str, int] = {}
    for idx in range(leg_count):
        key = f"{idx:02d}"
        keys.append(key)
        weights[key] = (
            1
            if distance_mode == "equal_legs"
            else int(stops[idx + 1].distance_from_prev_meters or 0)
        )

    allocated = split_exact(subtotal_paise, weights)
    guarded = _apply_zero_paisa_guard(allocated, keys)

    legs = tuple(
        ComputedRideLeg(
            position=idx,
            name=format_leg_name(stops[idx].label, stops[idx + 1].label),
            price_paise=guarded[keys[idx]],
            weight=weights[keys[idx]],
            distance_meters=(
                None
                if distance_mode == "equal_legs"
                else stops[idx + 1].distance_from_prev_meters
            ),
        )
        for idx in range(leg_count)
    )

    return RideCalculationResult(
        legs=legs,
        subtotal_paise=subtotal_paise,
        service_charge_paise=service_charge_paise,
        tax_paise=tax_paise,
        discount_paise=discount_paise,
        round_off_paise=round_off_paise,
        total_paise=total_paise,
    )
