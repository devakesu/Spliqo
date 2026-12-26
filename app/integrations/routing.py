"""SSRF-safe, timeout-bounded, circuit-broken Photon & OSRM routing proxy.

SECURITY & RELIABILITY (STANDARDS.md §13.6):
- Base URLs come exclusively from server-side `settings` (never user input).
- Strict connect/read timeouts, bounded response byte caps, and per-upstream
  circuit breakers degrade gracefully so rides always work offline / manually.
- Never logs user search queries or raw coordinates.
"""

import math
import time
from dataclasses import dataclass, field
from typing import Any, Final, cast

import httpx

from app.core.config import settings
from app.core.infra.logging import get_logger

logger = get_logger("spliqo.integrations.routing")

_CONNECT_TIMEOUT_SECONDS: Final[float] = 3.0
_READ_TIMEOUT_SECONDS: Final[float] = 5.0
_PHOTON_MAX_BYTES: Final[int] = 256_000
_OSRM_MAX_BYTES: Final[int] = 512_000
_CIRCUIT_FAILURE_THRESHOLD: Final[int] = 5
_CIRCUIT_COOLDOWN_SECONDS: Final[float] = 30.0
_USER_AGENT: Final[str] = "Spliqo/0.1 (routing-proxy)"
_MAX_DISTANCE_METERS: Final[int] = 50_000_000


@dataclass
class _CircuitBreaker:
    failures: int = 0
    opened_until: float = 0.0

    def is_open(self) -> bool:
        return time.monotonic() < self.opened_until

    def record_success(self) -> None:
        self.failures = 0
        self.opened_until = 0.0

    def record_failure(self) -> None:
        self.failures += 1
        if self.failures >= _CIRCUIT_FAILURE_THRESHOLD:
            self.opened_until = time.monotonic() + _CIRCUIT_COOLDOWN_SECONDS


_photon_breaker = _CircuitBreaker()
_osrm_breaker = _CircuitBreaker()


def reset_circuit_breakers() -> None:
    """Reset in-process breakers (primarily for unit tests)."""
    _photon_breaker.record_success()
    _osrm_breaker.record_success()


@dataclass(frozen=True)
class PlaceSuggestion:
    """Normalized place suggestion from Photon."""

    label: str
    subtitle: str | None
    lat: float
    lon: float


@dataclass(frozen=True)
class PlaceSearchResult:
    """Result envelope for Photon autocomplete lookup."""

    suggestions: list[PlaceSuggestion] = field(
        default_factory=list[PlaceSuggestion],
    )
    degraded: bool = False


@dataclass(frozen=True)
class RouteDistancesResult:
    """Result envelope for OSRM consecutive leg distance lookup."""

    leg_distances_meters: list[int] | None = None
    total_distance_meters: int | None = None
    degraded: bool = False


async def _fetch_json_bounded(
    *,
    url: str,
    params: dict[str, str | int | float] | None,
    max_bytes: int,
) -> Any:
    """Perform a bounded-timeout, size-capped async GET request returning JSON."""
    timeout = httpx.Timeout(
        timeout=_READ_TIMEOUT_SECONDS,
        connect=_CONNECT_TIMEOUT_SECONDS,
    )
    async with (
        httpx.AsyncClient(
            timeout=timeout,
            headers={"User-Agent": _USER_AGENT},
            follow_redirects=False,
        ) as client,
        client.stream("GET", url, params=params) as response,
    ):
        response.raise_for_status()
        chunks: list[bytes] = []
        total = 0
        async for chunk in response.aiter_bytes():
            total += len(chunk)
            if total > max_bytes:
                raise ValueError("Upstream response exceeded maximum size.")
            chunks.append(chunk)
    raw = b"".join(chunks)
    return httpx.Response(status_code=response.status_code, content=raw).json()


def _extract_feature_coords(geom_raw: Any) -> tuple[float, float] | None:
    if not isinstance(geom_raw, dict):
        return None
    coords_raw = cast(dict[str, Any], geom_raw).get("coordinates")
    if not isinstance(coords_raw, list):
        return None
    coords = cast(list[Any], coords_raw)
    if len(coords) < 2:
        return None
    lon_raw: Any = coords[0]
    lat_raw: Any = coords[1]
    if not isinstance(lon_raw, (int, float)) or not isinstance(lat_raw, (int, float)):
        return None
    lat_val, lon_val = float(lat_raw), float(lon_raw)
    if not (math.isfinite(lat_val) and math.isfinite(lon_val)):
        return None
    if not (-90.0 <= lat_val <= 90.0 and -180.0 <= lon_val <= 180.0):
        return None
    return lat_val, lon_val


def _format_photon_subtitle(props: dict[str, Any], name: str) -> str | None:
    sub_parts: list[str] = []
    lower_name = name.lower()
    for key in ("district", "city", "state"):
        part_raw: Any = props.get(key)
        if not part_raw:
            continue
        part = str(part_raw).strip()
        if part and part.lower() != lower_name:
            sub_parts.append(part)
    subtitle = ", ".join(dict.fromkeys(sub_parts))
    return subtitle[:120] if subtitle else None


def _parse_photon_feature(feature: Any) -> PlaceSuggestion | None:
    if not isinstance(feature, dict):
        return None
    feature_map = cast(dict[str, Any], feature)
    parsed_coords = _extract_feature_coords(feature_map.get("geometry"))
    props_raw = feature_map.get("properties")
    if parsed_coords is None or not isinstance(props_raw, dict):
        return None
    props = cast(dict[str, Any], props_raw)
    name = str(props.get("name") or props.get("street") or "").strip()
    if not name:
        return None
    lat_val, lon_val = parsed_coords
    return PlaceSuggestion(
        label=name[:80],
        subtitle=_format_photon_subtitle(props, name),
        lat=lat_val,
        lon=lon_val,
    )


async def search_places(
    *,
    query: str,
    lat: float | None = None,
    lon: float | None = None,
    limit: int = 6,
) -> PlaceSearchResult:
    """Query Photon autocomplete with graceful degradation on upstream failure."""
    if _photon_breaker.is_open():
        return PlaceSearchResult(suggestions=[], degraded=True)

    params: dict[str, str | int | float] = {"q": query, "limit": max(1, min(limit, 8))}
    if (
        lat is not None
        and lon is not None
        and math.isfinite(lat)
        and math.isfinite(lon)
    ):
        params["lat"] = lat
        params["lon"] = lon

    url = f"{settings.photon_base_url.rstrip('/')}/api"
    try:
        payload = await _fetch_json_bounded(
            url=url,
            params=params,
            max_bytes=_PHOTON_MAX_BYTES,
        )
    except (httpx.HTTPError, ValueError, RuntimeError):
        _photon_breaker.record_failure()
        logger.warning("Photon place lookup degraded")
        return PlaceSearchResult(suggestions=[], degraded=True)

    _photon_breaker.record_success()
    if not isinstance(payload, dict):
        return PlaceSearchResult(suggestions=[], degraded=True)
    payload_map = cast(dict[str, Any], payload)
    features_raw = payload_map.get("features")
    if not isinstance(features_raw, list):
        return PlaceSearchResult(suggestions=[], degraded=True)

    suggestions: list[PlaceSuggestion] = []
    for feature in cast(list[Any], features_raw):
        parsed = _parse_photon_feature(feature)
        if parsed is not None:
            suggestions.append(parsed)
    return PlaceSearchResult(suggestions=suggestions, degraded=False)


def _parse_osrm_leg_distance(leg: Any) -> int | None:
    if not isinstance(leg, dict):
        return None
    raw_dist: Any = cast(dict[str, Any], leg).get("distance")
    if not isinstance(raw_dist, (int, float)) or not math.isfinite(float(raw_dist)):
        return None
    return max(1, min(round(float(raw_dist)), _MAX_DISTANCE_METERS))


def _extract_osrm_legs(payload: Any, expected_leg_count: int) -> list[int] | None:
    if not isinstance(payload, dict):
        return None
    payload_map = cast(dict[str, Any], payload)
    routes_raw = payload_map.get("routes")
    if payload_map.get("code") != "Ok" or not isinstance(routes_raw, list):
        return None
    routes = cast(list[Any], routes_raw)
    if not routes or not isinstance(routes[0], dict):
        return None
    legs_raw = cast(dict[str, Any], routes[0]).get("legs")
    if not isinstance(legs_raw, list):
        return None
    legs = cast(list[Any], legs_raw)
    if len(legs) != expected_leg_count:
        return None

    distances: list[int] = []
    for leg in legs:
        meters = _parse_osrm_leg_distance(leg)
        if meters is None:
            return None
        distances.append(meters)
    return distances


async def fetch_osrm_leg_distances(
    coords: list[tuple[float, float]],
) -> RouteDistancesResult:
    """Fetch road driving distances in integer meters between consecutive stops."""
    if len(coords) < 2 or len(coords) > 15:
        raise ValueError("Between 2 and 15 coordinates are required.")
    for lat_v, lon_v in coords:
        if (
            not math.isfinite(lat_v)
            or not math.isfinite(lon_v)
            or not (-90.0 <= lat_v <= 90.0)
            or not (-180.0 <= lon_v <= 180.0)
        ):
            raise ValueError("Invalid coordinate value.")

    if _osrm_breaker.is_open():
        return RouteDistancesResult(degraded=True)

    coord_str = ";".join(f"{lon_v:.6f},{lat_v:.6f}" for lat_v, lon_v in coords)
    url = f"{settings.osrm_base_url.rstrip('/')}/route/v1/driving/{coord_str}"
    try:
        payload = await _fetch_json_bounded(
            url=url,
            params={"overview": "false", "steps": "false"},
            max_bytes=_OSRM_MAX_BYTES,
        )
    except (httpx.HTTPError, ValueError, RuntimeError):
        _osrm_breaker.record_failure()
        logger.warning("OSRM distance lookup degraded")
        return RouteDistancesResult(degraded=True)

    _osrm_breaker.record_success()
    distances = _extract_osrm_legs(payload, expected_leg_count=len(coords) - 1)
    if distances is None:
        return RouteDistancesResult(degraded=True)
    return RouteDistancesResult(
        leg_distances_meters=distances,
        total_distance_meters=sum(distances),
        degraded=False,
    )
