"""Parsed travel-ticket metadata normalization helpers for sessions_service."""

from app.integrations.gemini_travel import ParsedTravelTicketData
from app.schemas.sessions import (
    ParsedTravelPassengerResponse,
    ParsedTravelTicketResponse,
)


def _normalize_ticket_metadata(ticket: ParsedTravelTicketData) -> dict[str, str]:
    """Deduplicate bill metadata keys case-insensitively and cap at 30 entries."""
    meta: dict[str, str] = {}
    seen: set[str] = set()
    for entry in ticket.bill_metadata:
        lk = entry.key.lower()
        if lk in seen or len(meta) >= 30:
            continue
        seen.add(lk)
        meta[entry.key] = entry.value
    return meta


def map_parsed_travel_ticket(
    ticket: ParsedTravelTicketData,
) -> ParsedTravelTicketResponse:
    """Map a parsed Gemini Vision travel ticket payload into the API DTO."""
    return ParsedTravelTicketResponse(
        operator_name=ticket.operator_name,
        transit_mode=ticket.transit_mode,
        boarding=ticket.boarding,
        destination=ticket.destination,
        route_summary=ticket.route_summary,
        ticket_type=ticket.ticket_type,
        pnr_or_ref=ticket.pnr_or_ref,
        journey_date=ticket.journey_date,
        passengers=[
            ParsedTravelPassengerResponse(
                name=p.name,
                fare_paise=p.fare_paise,
                boarding=p.boarding or ticket.boarding,
                destination=p.destination or ticket.destination,
                seat_or_class=p.seat_or_class,
                booking_status=p.booking_status,
                ticket_ref=p.ticket_ref,
            )
            for p in ticket.passengers
        ],
        flat_fees_paise=ticket.flat_fees_paise,
        pg_charges_paise=ticket.pg_charges_paise,
        gst_paise=ticket.gst_paise,
        discount_paise=ticket.discount_paise,
        round_off_paise=ticket.round_off_paise,
        total_paise=ticket.total_paise,
        bill_metadata=_normalize_ticket_metadata(ticket),
    )
