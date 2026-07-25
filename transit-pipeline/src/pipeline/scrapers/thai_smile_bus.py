import httpx
from datetime import datetime, timezone

from .base import BaseScraper, ScrapeResult
from ..models.vehicle_position import VehiclePosition, VehiclePositionPayload

SMILE_BUS_API_URL = "https://api.smilebus.co.th/api/v1/vehicles"


class ThaiSmileBusScraper(BaseScraper):
    def __init__(self):
        super().__init__("thai_smile_bus")

    async def fetch(self) -> ScrapeResult:
        async with httpx.AsyncClient(timeout=30) as client:
            resp = await client.get(SMILE_BUS_API_URL, headers={
                "User-Agent": "RotDuam/0.1",
                "Accept": "application/json",
            })
            if resp.status_code == 404:
                return ScrapeResult(self.source_name, success=False,
                                    error="Thai Smile Bus API endpoint not found (may need reverse-engineering)")

            if resp.status_code != 200:
                return ScrapeResult(self.source_name, success=False,
                                    error=f"HTTP {resp.status_code}")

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
                operator="thai_smile_bus",
                vehicle_id=str(raw.get("vehicle_id", raw.get("id", ""))),
                route_id=str(raw.get("route_id", raw.get("route", ""))),
                lat=float(raw.get("lat", raw.get("latitude", 0))),
                lng=float(raw.get("lng", raw.get("longitude", raw.get("lon", 0)))),
                bearing=float(raw["bearing"]) if raw.get("bearing") is not None else None,
                speed=float(raw["speed"]) if raw.get("speed") is not None else None,
                occupancy=raw.get("occupancy"),
                timestamp=now,
            ))

        payload = VehiclePositionPayload(
            vehicles=vehicles,
            source="smilebus.co.th",
            fetched_at=now,
        )
        return ScrapeResult(self.source_name, success=True, data=payload)
