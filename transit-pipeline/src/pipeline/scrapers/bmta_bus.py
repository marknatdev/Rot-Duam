import asyncio
import httpx
from datetime import datetime, timezone
from typing import Any

from .base import BaseScraper, ScrapeResult
from ..models.vehicle_position import VehiclePosition, VehiclePositionPayload
from ..models.transit_route import TransitRoute, TransitStop, BMTARoutePayload, BMTABusStopsPayload

BMTA_BASE = "https://bmta-gps.com/api/v1"
BMTA_VEHICLES_URL = f"{BMTA_BASE}/vehicles"
BMTA_ROUTES_URL = f"{BMTA_BASE}/routes"

MAX_RETRIES = 3
RETRY_BASE_S = 2


async def _request_with_retry(client: httpx.AsyncClient, url: str, **kwargs) -> httpx.Response:
    for attempt in range(MAX_RETRIES):
        resp = await client.get(url, **kwargs)
        if resp.status_code < 500:
            return resp
        if attempt < MAX_RETRIES - 1:
            await asyncio.sleep(RETRY_BASE_S ** attempt)
    return resp


class BMTABusScraper(BaseScraper):
    def __init__(self):
        super().__init__("bmta_bus")

    async def fetch(self) -> ScrapeResult:
        async with httpx.AsyncClient(timeout=30) as client:
            resp = await _request_with_retry(client, BMTA_VEHICLES_URL, headers={
                "User-Agent": "RotDuam/0.2",
                "Accept": "application/json",
            })

            if resp.status_code == 404:
                return ScrapeResult(self.source_name, success=False,
                                    error="BMTA vehicles endpoint not found")

            if resp.status_code != 200:
                return ScrapeResult(self.source_name, success=False,
                                    error=f"HTTP {resp.status_code} (attempts={MAX_RETRIES})")

            try:
                data = resp.json()
            except Exception as e:
                return ScrapeResult(self.source_name, success=False,
                                    error=f"JSON parse error: {e}")

        now = datetime.now(timezone.utc)
        vehicles = []
        raw_list = data if isinstance(data, list) else data.get("data", data.get("vehicles", []))

        for raw in raw_list:
            try:
                vehicle_id = str(raw.get("vehicle_id", raw.get("id", raw.get("bus_id", ""))))
                if not vehicle_id:
                    continue

                lat = float(raw.get("lat", raw.get("latitude", 0)))
                lng = float(raw.get("lng", raw.get("longitude", raw.get("lon", 0))))
                if lat == 0 and lng == 0:
                    continue

                vehicles.append(VehiclePosition(
                    operator="bmta",
                    vehicle_id=vehicle_id,
                    route_id=str(raw.get("route_id", raw.get("route", raw.get("line", "")))),
                    lat=lat,
                    lng=lng,
                    bearing=_safe_float(raw, "bearing"),
                    speed=_safe_float(raw, "speed"),
                    occupancy=raw.get("occupancy"),
                    timestamp=now,
                ))
            except (ValueError, TypeError):
                continue

        payload = VehiclePositionPayload(
            vehicles=vehicles,
            source="bmta-gps.com/api/v1/vehicles",
            fetched_at=now,
        )
        return ScrapeResult(self.source_name, success=True, data=payload)


class BMTARouteScraper(BaseScraper):
    def __init__(self):
        super().__init__("bmta_routes")

    async def fetch(self) -> ScrapeResult:
        async with httpx.AsyncClient(timeout=30) as client:
            resp = await _request_with_retry(client, BMTA_ROUTES_URL, headers={
                "User-Agent": "RotDuam/0.2",
                "Accept": "application/json",
            })

            if resp.status_code != 200:
                return ScrapeResult(self.source_name, success=False,
                                    error=f"HTTP {resp.status_code}")

            try:
                data = resp.json()
            except Exception as e:
                return ScrapeResult(self.source_name, success=False,
                                    error=f"JSON parse error: {e}")

        now = datetime.now(timezone.utc)
        routes = []
        raw_list = data if isinstance(data, list) else data.get("data", data.get("routes", []))

        for raw in raw_list:
            route_id = str(raw.get("route_id", raw.get("id", raw.get("line_id", ""))))
            if not route_id:
                continue

            routes.append(TransitRoute(
                route_id=route_id,
                operator="bmta",
                short_name=str(raw.get("short_name", raw.get("name", raw.get("line_number", "")))),
                long_name=str(raw.get("long_name", raw.get("full_name", raw.get("description", "")))),
                route_type=3,
                color=raw.get("color"),
                text_color=raw.get("text_color"),
            ))

        payload = BMTARoutePayload(routes=routes, fetched_at=now)
        return ScrapeResult(self.source_name, success=True, data=payload)


class BMTABusStopScraper(BaseScraper):
    def __init__(self, route_id: str):
        super().__init__(f"bmta_stops_{route_id}")
        self.route_id = route_id

    async def fetch(self) -> ScrapeResult:
        url = f"{BMTA_BASE}/routes/{self.route_id}/stops"
        async with httpx.AsyncClient(timeout=30) as client:
            resp = await _request_with_retry(client, url, headers={
                "User-Agent": "RotDuam/0.2",
                "Accept": "application/json",
            })

            if resp.status_code != 200:
                return ScrapeResult(self.source_name, success=False,
                                    error=f"HTTP {resp.status_code} for route {self.route_id}")

            try:
                data = resp.json()
            except Exception as e:
                return ScrapeResult(self.source_name, success=False,
                                    error=f"JSON parse error: {e}")

        now = datetime.now(timezone.utc)
        stops = []
        raw_list = data if isinstance(data, list) else data.get("data", data.get("stops", data.get("bus_stops", [])))

        for raw in raw_list:
            stop_id = str(raw.get("stop_id", raw.get("id", raw.get("bus_stop_id", ""))))
            if not stop_id:
                continue

            stop = TransitStop(
                stop_id=stop_id,
                operator="bmta",
                name_th=str(raw.get("name_th", raw.get("name", raw.get("stop_name", "")))),
                name_en=str(raw.get("name_en", raw.get("name_eng", ""))) or None,
                lat=float(raw.get("lat", raw.get("latitude", 0))),
                lng=float(raw.get("lng", raw.get("longitude", raw.get("lon", 0)))),
                stop_type=raw.get("type", raw.get("stop_type")),
            )
            stops.append(stop)

        payload = BMTABusStopsPayload(route_id=self.route_id, stops=stops, fetched_at=now)
        return ScrapeResult(self.source_name, success=True, data=payload)


def _safe_float(obj: dict[str, Any], key: str) -> float | None:
    val = obj.get(key)
    if val is None:
        return None
    try:
        return float(val)
    except (ValueError, TypeError):
        return None
