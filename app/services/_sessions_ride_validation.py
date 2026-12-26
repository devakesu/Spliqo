"""Shared-ride validation and leg reconciliation helpers for sessions_service."""

from typing import Any

from app.core.errors import ReconciliationError, SpliqoBaseError
from app.domain.travel_ride import RideStopInput, calculate_ride_legs
from app.schemas.sessions import CreateDraftItemSchema, RideDetailsRequest

_RIDE_MONETARY_FIELDS = frozenset(
    {
        "items",
        "subtotal_paise",
        "service_charge_paise",
        "tax_paise",
        "discount_paise",
        "round_off_paise",
        "total_paise",
    },
)


_ALLOWED_ITEM_KINDS: dict[str, tuple[frozenset[str], str]] = {
    "food": (
        frozenset({"standard"}),
        "Food splits can only contain standard bill items.",
    ),
    "travel_transit": (
        frozenset({"ticket", "shared_fee"}),
        "Travel splits can only contain ticket and shared_fee items.",
    ),
    "travel_ride": (
        frozenset({"leg"}),
        "Ride splits can only contain leg items.",
    ),
    "other_purchase": (
        frozenset({"standard", "casual_share"}),
        "Casual purchases can only contain standard or casual_share items.",
    ),
    "other_ticket": (
        frozenset({"event_ticket", "addon", "shared_fee"}),
        "Event ticket splits can only contain event_ticket, addon, and shared_fee items.",
    ),
}


def validate_item_kinds_for_category(
    category: str,
    items: list[CreateDraftItemSchema],
) -> None:
    """Enforce strict separation of bill_items.item_kind across all session categories."""
    rule = _ALLOWED_ITEM_KINDS.get(category)
    if rule is None:
        return
    allowed_kinds, message = rule
    if any(item.item_kind not in allowed_kinds for item in items):
        raise SpliqoBaseError(
            code="invalid_item_kind_for_category",
            message=message,
            status_code=422,
        )


def _prepare_ride_details_for_persistence(
    ride_details: RideDetailsRequest,
) -> dict[str, Any]:
    """Normalize stop distance_source values to match distance_mode constraints."""
    stops_out: list[dict[str, Any]] = []
    for stop in ride_details.stops:
        if stop.stop_order == 0:
            stops_out.append(
                {
                    "stop_order": 0,
                    "label": stop.label,
                    "latitude_e6": stop.latitude_e6,
                    "longitude_e6": stop.longitude_e6,
                    "distance_from_prev_meters": None,
                    "distance_source": None,
                },
            )
            continue
        if ride_details.distance_mode == "equal_legs":
            source = "equal"
            dist = 1
        else:
            source = (
                stop.distance_source
                if stop.distance_source in ("osrm", "manual")
                else (
                    "osrm" if ride_details.distance_mode == "auto_route" else "manual"
                )
            )
            dist = stop.distance_from_prev_meters
        stops_out.append(
            {
                "stop_order": stop.stop_order,
                "label": stop.label,
                "latitude_e6": stop.latitude_e6,
                "longitude_e6": stop.longitude_e6,
                "distance_from_prev_meters": dist,
                "distance_source": source,
            },
        )
    return {
        "vehicle_type": ride_details.vehicle_type,
        "distance_mode": ride_details.distance_mode,
        "base_fare_paise": ride_details.base_fare_paise,
        "fuel_paise": ride_details.fuel_paise,
        "tolls_paise": ride_details.tolls_paise,
        "other_charges_paise": ride_details.other_charges_paise,
        "stops": stops_out,
    }


def _reconcile_ride_legs(
    *,
    ride_details: RideDetailsRequest,
    items: list[CreateDraftItemSchema],
    subtotal_paise: int,
    service_charge_paise: int,
    tax_paise: int,
    discount_paise: int,
    round_off_paise: int,
    total_paise: int,
) -> dict[str, Any]:
    """Recompute shared-segment leg prices and assert exact parity with incoming items."""
    stop_inputs = [
        RideStopInput(
            stop_order=s.stop_order,
            label=s.label,
            distance_from_prev_meters=s.distance_from_prev_meters,
            distance_source=s.distance_source,
        )
        for s in ride_details.stops
    ]
    try:
        calc = calculate_ride_legs(
            stops=stop_inputs,
            distance_mode=ride_details.distance_mode,
            base_fare_paise=ride_details.base_fare_paise,
            fuel_paise=ride_details.fuel_paise,
            tolls_paise=ride_details.tolls_paise,
            other_charges_paise=ride_details.other_charges_paise,
            tax_paise=tax_paise,
            discount_paise=discount_paise,
            round_off_paise=round_off_paise,
        )
    except ValueError as exc:
        raise ReconciliationError(str(exc)) from exc

    sorted_items = sorted(
        items, key=lambda it: it.position if it.position is not None else 0,
    )
    if (
        calc.subtotal_paise != subtotal_paise
        or calc.service_charge_paise != service_charge_paise
        or calc.total_paise != total_paise
        or len(sorted_items) != len(calc.legs)
    ):
        raise ReconciliationError("Ride leg totals do not reconcile with ride_details.")

    for incoming_item, expected_leg in zip(sorted_items, calc.legs, strict=True):
        if (
            incoming_item.position != expected_leg.position
            or incoming_item.price_paise != expected_leg.price_paise
        ):
            raise ReconciliationError(
                "Ride leg prices do not match server Shared Segment calculation.",
            )

    return _prepare_ride_details_for_persistence(ride_details)


def validate_travel_ride_payload(
    *,
    category: str,
    ride_details: RideDetailsRequest | None,
    items: list[CreateDraftItemSchema] | None,
    subtotal_paise: int,
    service_charge_paise: int,
    tax_paise: int,
    discount_paise: int,
    round_off_paise: int,
    total_paise: int,
    require_ride_details: bool,
) -> dict[str, Any] | None:
    """Authoritatively recompute and verify shared-segment leg prices on the server."""
    if category != "travel_ride":
        if ride_details is not None:
            raise SpliqoBaseError(
                code="ride_details_not_allowed",
                message="ride_details is only allowed for travel_ride sessions.",
                status_code=422,
            )
        return None

    if ride_details is None:
        if require_ride_details:
            raise SpliqoBaseError(
                code="missing_ride_details",
                message="ride_details is required for travel_ride sessions.",
                status_code=422,
            )
        return None

    if items is None:
        raise SpliqoBaseError(
            code="missing_ride_legs",
            message="items (legs) must be supplied alongside ride_details.",
            status_code=422,
        )

    return _reconcile_ride_legs(
        ride_details=ride_details,
        items=items,
        subtotal_paise=subtotal_paise,
        service_charge_paise=service_charge_paise,
        tax_paise=tax_paise,
        discount_paise=discount_paise,
        round_off_paise=round_off_paise,
        total_paise=total_paise,
    )


def enforce_ride_patch_guard(
    category: str,
    changed_fields: set[str],
    ride_details: Any,
) -> None:
    """Require ride_details whenever a travel_ride PATCH mutates monetary fields."""
    if category != "travel_ride":
        return
    if changed_fields & _RIDE_MONETARY_FIELDS and ride_details is None:
        raise SpliqoBaseError(
            code="missing_ride_details",
            message="Ride details are required when modifying ride fares or stops.",
            status_code=422,
        )
