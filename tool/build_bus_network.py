#!/usr/bin/env python3
"""Build the compact offline Bangkok BMTA bus graph used by Rot Duam.

Source feed: OTP "Namtang" GTFS snapshot, feed version 20230422, mirrored at
https://github.com/asiripanich/bangkok-gtfs/tree/fa103ca24d78fe628469c4ead31f9dcd8e5f3319/data/gtfs

The output keeps one longest representative trip per BMTA route variant and
removes repeated stop occurrences so the compact state `(route, stop)` remains
unambiguous. This intentionally simplifies legitimate loop routes; see
DATA_ATTRIBUTION.md. OTP publishes Namtang open data under CC BY 4.0.
"""

from __future__ import annotations

import argparse
import csv
import json
import math
from pathlib import Path


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open(encoding="utf-8-sig", newline="") as handle:
        return list(csv.DictReader(handle))


def seconds(value: str) -> int:
    hour, minute, second = (int(part) for part in value.split(":"))
    return hour * 3600 + minute * 60 + second


def distance_m(a: dict[str, str], b: dict[str, str]) -> float:
    lat1, lon1 = math.radians(float(a["stop_lat"])), math.radians(float(a["stop_lon"]))
    lat2, lon2 = math.radians(float(b["stop_lat"])), math.radians(float(b["stop_lon"]))
    dlat, dlon = lat2 - lat1, lon2 - lon1
    value = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 6_371_000 * 2 * math.atan2(math.sqrt(value), math.sqrt(1 - value))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--gtfs-dir", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    routes = {
        row["route_id"]: row
        for row in read_csv(args.gtfs_dir / "routes.txt")
        if row["agency_id"] == "BMTA" and row["route_type"] == "3"
    }
    trips = {
        row["trip_id"]: row
        for row in read_csv(args.gtfs_dir / "trips.txt")
        if row["route_id"] in routes
    }
    stop_times: dict[str, list[dict[str, str]]] = {trip_id: [] for trip_id in trips}
    with (args.gtfs_dir / "stop_times.txt").open(encoding="utf-8-sig", newline="") as handle:
        for row in csv.DictReader(handle):
            if row["trip_id"] in stop_times:
                stop_times[row["trip_id"]].append(row)

    for values in stop_times.values():
        values.sort(key=lambda row: int(row["stop_sequence"]))

    selected: dict[str, tuple[dict[str, str], list[dict[str, str]]]] = {}
    for trip_id, trip in trips.items():
        times = stop_times[trip_id]
        current = selected.get(trip["route_id"])
        if len(times) >= 2 and (current is None or len(times) > len(current[1])):
            selected[trip["route_id"]] = (trip, times)

    all_stops = {row["stop_id"]: row for row in read_csv(args.gtfs_dir / "stops.txt")}
    used_stop_ids: set[str] = set()
    compact_routes: list[list[object]] = []
    for route_id in sorted(selected, key=lambda value: int(value)):
        _, times = selected[route_id]
        route = routes[route_id]
        seen_stops: set[str] = set()
        pattern = []
        for row in times:
            stop_id = row["stop_id"]
            if stop_id in all_stops and stop_id not in seen_stops:
                pattern.append(row)
                seen_stops.add(stop_id)
        ids = [row["stop_id"] for row in pattern]
        if len(ids) < 2:
            continue
        used_stop_ids.update(ids)
        minutes: list[int] = []
        for index in range(len(ids) - 1):
            delta = seconds(pattern[index + 1]["arrival_time"]) - seconds(pattern[index]["departure_time"])
            if delta < 30 or delta > 1200:
                delta_minutes = round(distance_m(all_stops[ids[index]], all_stops[ids[index + 1]]) / 280)
            else:
                delta_minutes = round(delta / 60)
            minutes.append(max(1, min(12, delta_minutes)))
        compact_routes.append(
            [
                route_id,
                route["route_short_name"],
                route["route_long_name"],
                15,
                10,
                ids,
                minutes,
            ]
        )

    compact_stops = [
        [
            stop_id,
            all_stops[stop_id]["stop_name"],
            round(float(all_stops[stop_id]["stop_lat"]), 6),
            round(float(all_stops[stop_id]["stop_lon"]), 6),
        ]
        for stop_id in sorted(used_stop_ids, key=lambda value: int(value))
    ]
    payload = {
        "metadata": {
            "publisher": "สำนักงานนโยบายและแผนการขนส่งและจราจร กระทรวงคมนาคม",
            "source": "https://namtang-api.otp.go.th/opendata",
            "snapshotMirror": "https://github.com/asiripanich/bangkok-gtfs/tree/fa103ca24d78fe628469c4ead31f9dcd8e5f3319/data/gtfs",
            "feedVersion": "20230422",
            "license": "CC-BY-4.0",
            "attribution": "Office of Transport and Traffic Policy and Planning (OTP), Thailand",
            "disclaimer": "Static planning snapshot; not live service data",
            "routePatternTransform": "one longest trip per variant; repeated stop occurrences removed",
        },
        "stops": compact_stops,
        "routes": compact_routes,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(payload, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"wrote {len(compact_stops)} stops and {len(compact_routes)} route variants to {args.output}")


if __name__ == "__main__":
    main()
