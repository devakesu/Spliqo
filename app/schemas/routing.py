"""Pydantic schemas for backend-proxied Photon & OSRM routing endpoints."""

from pydantic import BaseModel, ConfigDict, Field


class PlaceSuggestionResponse(BaseModel):
    """Single geocoded place suggestion returned by Photon autocomplete."""

    label: str
    subtitle: str | None = None
    lat: float
    lon: float


class PlaceSearchResponse(BaseModel):
    """Response payload for GET /v1/travel/routing/places."""

    suggestions: list[PlaceSuggestionResponse] = Field(
        default_factory=list[PlaceSuggestionResponse],
    )
    degraded: bool = False


class GeoPointSchema(BaseModel):
    """Validated WGS84 coordinate pair for OSRM leg distance lookup."""

    model_config = ConfigDict(extra="forbid")

    lat: float = Field(..., ge=-90.0, le=90.0)
    lon: float = Field(..., ge=-180.0, le=180.0)


class RouteDistancesRequest(BaseModel):
    """Ordered stop coordinates for computing consecutive driving leg distances."""

    model_config = ConfigDict(extra="forbid")

    stops: list[GeoPointSchema] = Field(..., min_length=2, max_length=15)


class RouteDistancesResponse(BaseModel):
    """Response payload for POST /v1/travel/routing/distances."""

    leg_distances_meters: list[int] | None = None
    total_distance_meters: int | None = None
    degraded: bool = False
