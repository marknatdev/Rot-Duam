"""Credential-free Bangkok pilot search and journey contract.

The pilot intentionally exposes a very small curated slice while the full BAR-7
router is not present in this repository. Durations are public timetable
estimates and are never labelled as live.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any


@dataclass(frozen=True)
class Place:
    id: str
    name_th: str
    name_en: str
    latitude: float
    longitude: float
    kind: str
    aliases: tuple[str, ...] = ()

    def public(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "name_th": self.name_th,
            "name_en": self.name_en,
            "latitude": self.latitude,
            "longitude": self.longitude,
            "kind": self.kind,
        }


PLACES = (
    Place(
        "siam",
        "สยาม",
        "Siam",
        13.7456,
        100.5341,
        "station",
        ("bts", "สยามสแควร์", "siam square"),
    ),
    Place(
        "asok",
        "อโศก",
        "Asok",
        13.7368,
        100.5601,
        "station",
        ("bts asok", "สุขุมวิท", "sukhumvit"),
    ),
    Place(
        "sanam-pao",
        "สนามเป้า",
        "Sanam Pao",
        13.7726,
        100.5420,
        "station",
        ("bts sanam pao",),
    ),
    Place(
        "victory-monument",
        "อนุสาวรีย์ชัยสมรภูมิ",
        "Victory Monument",
        13.7649,
        100.5383,
        "landmark",
        ("victory", "อนุสาวรีย์", "bmta"),
    ),
    Place(
        "saphan-taksin",
        "สะพานตากสิน",
        "Saphan Taksin",
        13.7188,
        100.5142,
        "station",
        ("bts saphan taksin", "sathorn"),
    ),
    Place(
        "icon-siam",
        "ไอคอนสยาม",
        "ICONSIAM",
        13.7263,
        100.5102,
        "landmark",
        ("icon siam", "เจริญนคร", "charoen nakhon"),
    ),
)

PLACE_BY_ID = {place.id: place for place in PLACES}


def search_places(query: str) -> list[dict[str, Any]]:
    normalized = query.strip().casefold()
    if len(normalized) < 2:
        return []

    def matches(place: Place) -> bool:
        values = (place.name_th, place.name_en, *place.aliases)
        return any(normalized in value.casefold() for value in values)

    return [place.public() for place in PLACES if matches(place)][:10]


def _freshness() -> dict[str, Any]:
    return {
        "status": "scheduled",
        "source": "curated_public_timetable",
        "observed_at": None,
        "stale_after": None,
        "message_th": "เวลาโดยประมาณจากตารางเดินรถ ไม่ใช่ข้อมูลสด",
        "message_en": "Timetable estimate — live feed is unavailable.",
    }


def _leg(
    mode: str,
    operator: str,
    service: str,
    origin: Place,
    destination: Place,
    duration_minutes: int,
    instruction_th: str,
    instruction_en: str,
) -> dict[str, Any]:
    return {
        "mode": mode,
        "operator": operator,
        "service": service,
        "from": origin.public(),
        "to": destination.public(),
        "duration_minutes": duration_minutes,
        "eta": {
            "minutes": duration_minutes,
            "status": "scheduled",
            "confidence": None,
        },
        "freshness": _freshness(),
        "instruction_th": instruction_th,
        "instruction_en": instruction_en,
    }


def plan_journey(origin_id: str, destination_id: str) -> dict[str, Any] | None:
    origin = PLACE_BY_ID.get(origin_id)
    destination = PLACE_BY_ID.get(destination_id)
    if origin is None or destination is None or origin == destination:
        return None

    # Two intentionally small, verifiable Bangkok pilot corridors. Reverse
    # journeys preserve the same scheduled estimate and reverse the leg order.
    corridor: tuple[tuple[str, str, str, Place, Place, int, str, str], ...] | None
    canonical_origin_id: str
    if {origin_id, destination_id} == {"siam", "victory-monument"}:
        siam = PLACE_BY_ID["siam"]
        sanam = PLACE_BY_ID["sanam-pao"]
        victory = PLACE_BY_ID["victory-monument"]
        canonical_origin_id = "siam"
        corridor = (
            (
                "rail",
                "BTS",
                "Sukhumvit Line",
                siam,
                sanam,
                9,
                "ขึ้น BTS สายสุขุมวิทจากสยามไปสนามเป้า",
                "Take the BTS Sukhumvit Line from Siam to Sanam Pao.",
            ),
            (
                "bus",
                "BMTA",
                "Selected public bus connection",
                sanam,
                victory,
                8,
                "ต่อรถโดยสารสาธารณะตามป้ายที่กำหนด",
                "Continue on the selected public bus connection.",
            ),
        )
    elif {origin_id, destination_id} == {"siam", "icon-siam"}:
        siam = PLACE_BY_ID["siam"]
        taksin = PLACE_BY_ID["saphan-taksin"]
        iconsiam = PLACE_BY_ID["icon-siam"]
        canonical_origin_id = "siam"
        corridor = (
            (
                "rail",
                "BTS",
                "Silom Line",
                siam,
                taksin,
                16,
                "เดินทางด้วย BTS สายสีลมไปสะพานตากสิน",
                "Take the BTS Silom Line to Saphan Taksin.",
            ),
            (
                "boat",
                "Chao Phraya public boat",
                "Selected public boat connection",
                taksin,
                iconsiam,
                12,
                "ต่อเรือสาธารณะจากท่าสาทร",
                "Transfer to the selected public boat at Sathorn Pier.",
            ),
        )
    else:
        return {"origin": origin.public(), "destination": destination.public(), "journeys": []}

    legs = [_leg(*values) for values in corridor]
    if origin_id != canonical_origin_id:
        legs.reverse()
        for leg in legs:
            leg["from"], leg["to"] = leg["to"], leg["from"]

    total = sum(leg["duration_minutes"] for leg in legs)
    return {
        "origin": origin.public(),
        "destination": destination.public(),
        "journeys": [
            {
                "id": f"pilot-{origin_id}-{destination_id}",
                "duration_minutes": total,
                "transfers": max(0, len(legs) - 1),
                "eta": {
                    "minutes": total,
                    "status": "scheduled",
                    "confidence": None,
                },
                "freshness": _freshness(),
                "legs": legs,
            }
        ],
    }
