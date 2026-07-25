import httpx
from datetime import datetime, timezone
from bs4 import BeautifulSoup

from .base import BaseScraper, ScrapeResult
from ..models.arrival_estimate import ArrivalEstimate, ArrivalEstimatePayload

BTS_BASE_URL = "https://bangkoktransit.com/station"

BTS_STATIONS = [
    "chit-lom",
    "siam",
    "asok",
    "phloen-chit",
    "nana",
    "ari",
    "saphan-kwai",
    "mo-chit",
    "victory-monument",
    "phaya-thai",
    "ratchathewi",
    "thong-lo",
    "ekkamai",
    "phra-khanong",
    "on-nut",
    "bang-chak",
    "udom-suk",
    "bang-na",
    "bearing",
    "samrong",
    "kheha",
    "wongwian-yai",
    "suriwong",
    "krung-thon-buri",
    "bang-wa",
    "taksin-bridge",
    "chong-nonsi",
    "saint-louis",
    "sala-daeng",
    "rajdamri",
]

BTS_LINES = {
    "sukhumvit": {"stations": {"mo-chit", "saphan-kwai", "ari", "victory-monument",
                                "phaya-thai", "ratchathewi", "siam", "chit-lom",
                                "phloen-chit", "nana", "asok", "thong-lo",
                                "ekkamai", "phra-khanong", "on-nut", "bang-chak",
                                "udom-suk", "bang-na", "bearing", "samrong", "kheha"},
                   "color": "light-green"},
    "silom": {"stations": {"sala-daeng", "chong-nonsi", "saint-louis", "suriwong",
                            "krung-thon-buri", "wongwian-yai", "bang-wa", "taksin-bridge",
                            "rajdamri"},
               "color": "dark-green"},
}

class BTSBangkokTransitScraper(BaseScraper):
    def __init__(self, stations: list[str] | None = None):
        super().__init__("bts_bangkoktransit")
        self.stations = stations or BTS_STATIONS

    async def fetch(self) -> ScrapeResult:
        all_estimates: list[ArrivalEstimate] = []
        now = datetime.now(timezone.utc)

        async with httpx.AsyncClient(timeout=15) as client:
            for station_slug in self.stations:
                estimates = await self._scrape_station(client, station_slug, now)
                all_estimates.extend(estimates)

        if not all_estimates:
            return ScrapeResult(self.source_name, success=True, data=ArrivalEstimatePayload(
                estimates=[], source="bangkoktransit.com", fetched_at=now,
            ))

        payload = ArrivalEstimatePayload(
            estimates=all_estimates,
            source="bangkoktransit.com",
            fetched_at=now,
        )
        return ScrapeResult(self.source_name, success=True, data=payload)

    async def _scrape_station(
        self, client: httpx.AsyncClient, station_slug: str, now: datetime
    ) -> list[ArrivalEstimate]:
        url = f"{BTS_BASE_URL}/{station_slug}"
        try:
            resp = await client.get(url)
            resp.raise_for_status()
        except Exception:
            return []

        soup = BeautifulSoup(resp.text, "html.parser")
        estimates: list[ArrivalEstimate] = []

        line = self._detect_line(station_slug)
        route_id = f"bts-{line}" if line else "bts-unknown"

        for direction_div in soup.select("div.mb-4"):
            heading = direction_div.select_one("h3")
            if not heading:
                continue
            direction_text = heading.get_text(strip=True)

            for item in direction_div.select("div.flex.items-center.justify-between"):
                cells = item.find_all("span")
                if len(cells) >= 2:
                    dest = cells[0].get_text(strip=True)
                    minutes_text = cells[1].get_text(strip=True)
                    minutes = self._parse_minutes(minutes_text)
                    if minutes is not None:
                        estimates.append(ArrivalEstimate(
                            operator="bts",
                            stop_id=station_slug,
                            route_id=route_id,
                            arrival_seconds=minutes * 60,
                            direction=direction_text,
                            timestamp=now,
                        ))

        return estimates

    def _detect_line(self, station_slug: str) -> str | None:
        for line_id, info in BTS_LINES.items():
            if station_slug in info["stations"]:
                return line_id
        return None

    def _parse_minutes(self, text: str) -> int | None:
        text = text.strip().lower().replace("\u0e19", "")
        try:
            return int(text)
        except ValueError:
            return None
