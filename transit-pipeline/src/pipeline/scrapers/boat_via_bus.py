import httpx
from datetime import datetime, timezone

from .base import BaseScraper, ScrapeResult
from ..models.vehicle_position import VehiclePosition, VehiclePositionPayload


class ViaBusBoatScraper(BaseScraper):
    def __init__(self):
        super().__init__("via_bus_boat")

    async def fetch(self) -> ScrapeResult:
        async with httpx.AsyncClient(timeout=30) as client:
            resp = await client.get(
                "https://api.viabus.app/v1/agencies/chaophraya/vehicles",
                headers={
                    "User-Agent": "RotDuam/0.1",
                    "Accept": "application/json",
                },
            )
            if resp.status_code != 200:
                return ScrapeResult(self.source_name, success=False,
                                    error=f"ViaBus boat endpoint HTTP {resp.status_code}")

            try:
                data = resp.json()
            except Exception as e:
                return ScrapeResult(self.source_name, success=False,
                                    error=f"JSON parse error: {e}")

        now = datetime.now(timezone.utc)
        vehicles = []

        raw_list = data if isinstance(data, list) else data.get("data", data.get("vehicles", []))

        for raw in raw_list:
            vehicles.append(VehiclePosition(
                operator="chaophraya_boat",
                vehicle_id=str(raw.get("vehicle_id", raw.get("id", ""))),
                route_id=str(raw.get("route_id", raw.get("route", ""))),
                lat=float(raw.get("lat", raw.get("latitude", 0))),
                lng=float(raw.get("lng", raw.get("longitude", raw.get("lon", 0)))),
                bearing=float(raw["bearing"]) if raw.get("bearing") is not None else None,
                speed=float(raw["speed"]) if raw.get("speed") is not None else None,
                timestamp=now,
            ))

        payload = VehiclePositionPayload(
            vehicles=vehicles,
            source="viabus.app",
            fetched_at=now,
        )
        return ScrapeResult(self.source_name, success=True, data=payload)
