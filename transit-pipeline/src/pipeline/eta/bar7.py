"""Additive BAR-7 departure and trip-plan ETA mapping."""

from __future__ import annotations

from copy import deepcopy
from typing import Any, Mapping

from .contracts import ETAResult


def departure_eta(result: ETAResult) -> dict[str, Any]:
    """Return the complete freshness envelope expected by BAR-7."""

    return result.model_dump(mode="json", exclude_none=False)


def map_departure(
    departure: Mapping[str, Any], result: ETAResult
) -> dict[str, Any]:
    mapped = deepcopy(dict(departure))
    mapped["eta"] = departure_eta(result)
    return mapped


def map_trip_plan(
    trip_plan: Mapping[str, Any],
    predictions: Mapping[str, ETAResult],
) -> dict[str, Any]:
    """Add ETA envelopes without rewriting unrelated BAR-7 plan fields."""

    def visit(value):
        if isinstance(value, list):
            return [visit(item) for item in value]
        if not isinstance(value, Mapping):
            return deepcopy(value)
        mapped = {key: visit(item) for key, item in value.items()}
        if isinstance(mapped.get("departures"), list):
            mapped["departures"] = [
                map_departure(
                    departure, predictions[str(departure.get("id", ""))]
                )
                if isinstance(departure, Mapping)
                and str(departure.get("id", "")) in predictions
                else departure
                for departure in mapped["departures"]
            ]
        return mapped

    return visit(trip_plan)
