"""FastAPI router proxying Photon place autocomplete and OSRM road distances."""

from typing import Annotated

from fastapi import APIRouter, Depends, Query, Request, status

from app.core.config import settings
from app.core.errors import SpliqoBaseError
from app.core.infra.limiter import limiter
from app.core.security.auth import get_current_user_id
from app.integrations import routing
from app.schemas.routing import (
    PlaceSearchResponse,
    PlaceSuggestionResponse,
    RouteDistancesRequest,
    RouteDistancesResponse,
)
from app.schemas.sessions import normalize_clean_text

router = APIRouter(prefix="/travel/routing", tags=["Travel Routing"])


@router.get(
    "/places",
    response_model=PlaceSearchResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_routing)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def search_routing_places(
    request: Request,
    _user_id: Annotated[str, Depends(get_current_user_id)],
    q: Annotated[str, Query(min_length=2, max_length=120)],
    lat: Annotated[float | None, Query(ge=-90.0, le=90.0)] = None,
    lon: Annotated[float | None, Query(ge=-180.0, le=180.0)] = None,
) -> PlaceSearchResponse:
    """Autocomplete stop names via backend-proxied Photon with graceful degradation."""
    _ = request
    try:
        cleaned_query = normalize_clean_text(q)
    except ValueError as exc:
        raise SpliqoBaseError(
            code="invalid_query",
            message="Search query contains invalid characters.",
            status_code=422,
        ) from exc

    result = await routing.search_places(query=cleaned_query, lat=lat, lon=lon)
    return PlaceSearchResponse(
        suggestions=[
            PlaceSuggestionResponse(
                label=s.label,
                subtitle=s.subtitle,
                lat=s.lat,
                lon=s.lon,
            )
            for s in result.suggestions
        ],
        degraded=result.degraded,
    )


@router.post(
    "/distances",
    response_model=RouteDistancesResponse,
    status_code=status.HTTP_200_OK,
)
@limiter.limit(settings.rate_limit_routing)  # pyright: ignore[reportUntypedFunctionDecorator,reportUnknownMemberType]
async def compute_route_distances(
    request: Request,
    data: RouteDistancesRequest,
    _user_id: Annotated[str, Depends(get_current_user_id)],
) -> RouteDistancesResponse:
    """Fetch road driving leg distances in meters via backend-proxied OSRM."""
    _ = request
    coords = [(p.lat, p.lon) for p in data.stops]
    result = await routing.fetch_osrm_leg_distances(coords)
    return RouteDistancesResponse(
        leg_distances_meters=result.leg_distances_meters,
        total_distance_meters=result.total_distance_meters,
        degraded=result.degraded,
    )
