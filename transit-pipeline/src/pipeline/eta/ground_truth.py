"""Deterministic vehicle-observation matching and arrival ground truth.

This module consumes operational vehicle GPS only.  Operator ETA estimates and
rider data are deliberately absent from its input contracts, so neither can be
accidentally promoted to arrival ground truth.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date, datetime, time, timedelta
from enum import Enum
from hashlib import sha256
from math import cos, hypot, radians
from zoneinfo import ZoneInfo


class QuarantineReason(str, Enum):
    invalid_timestamp = "invalid_timestamp"
    invalid_coordinates = "invalid_coordinates"
    duplicate_observation = "duplicate_observation"
    no_route_candidate = "no_route_candidate"
    ambiguous_route_branch = "ambiguous_route_branch"
    off_route = "off_route"
    non_monotonic_progress = "non_monotonic_progress"
    teleporting_gps = "teleporting_gps"
    sparse_gap = "sparse_gap"


class ArrivalQuality(str, Enum):
    high = "high"
    medium = "medium"
    low = "low"


@dataclass(frozen=True)
class GeoPoint:
    latitude: float
    longitude: float


@dataclass(frozen=True)
class RouteStop:
    stop_id: str
    sequence: int
    point: GeoPoint


@dataclass(frozen=True)
class RoutePattern:
    operator: str
    route_id: str
    trip_id: str
    direction_id: str
    service_date: date
    shape: tuple[GeoPoint, ...]
    stops: tuple[RouteStop, ...]


@dataclass(frozen=True)
class PositionObservation:
    observation_id: str
    operator: str
    vehicle_id: str
    observed_at: datetime
    ingested_at: datetime
    point: GeoPoint
    route_id: str | None = None
    trip_id: str | None = None


@dataclass(frozen=True)
class MatchingConfig:
    timezone: str = "Asia/Bangkok"
    service_day_cutoff: time = time(3)
    max_shape_distance_m: float = 100.0
    branch_ambiguity_m: float = 12.0
    monotonic_tolerance_m: float = 35.0
    max_speed_mps: float = 55.0
    stop_geofence_m: float = 35.0
    dwell_seconds: float = 15.0
    max_sparse_gap_seconds: float = 180.0
    prediction_tolerance_seconds: float = 900.0
    minimum_scoring_quality: ArrivalQuality = ArrivalQuality.medium


@dataclass(frozen=True)
class MatchedObservation:
    observation_key: str
    observation_id: str
    operator: str
    vehicle_id: str
    route_id: str
    trip_id: str
    direction_id: str
    service_date: date
    observed_at: datetime
    ingested_at: datetime
    point: GeoPoint
    shape_distance_m: float
    progress_m: float
    next_stop_id: str | None
    next_stop_sequence: int | None
    match_confidence: float


@dataclass(frozen=True)
class QuarantinedObservation:
    observation_id: str
    reason: QuarantineReason
    detail: str | None = None


@dataclass(frozen=True)
class ObservedArrival:
    arrival_key: str
    operator: str
    vehicle_id: str
    route_id: str
    trip_id: str
    service_date: date
    stop_id: str
    stop_sequence: int
    arrived_at: datetime
    method: str
    quality: ArrivalQuality
    source_observation_start: str
    source_observation_end: str


@dataclass(frozen=True)
class StoredPrediction:
    prediction_key: str
    operator: str
    route_id: str
    trip_id: str
    stop_id: str
    generated_at: datetime
    predicted_at: datetime
    source: str


@dataclass(frozen=True)
class PredictionScore:
    score_key: str
    prediction_key: str
    arrival_key: str
    actual_arrival_at: datetime
    signed_error_seconds: int
    absolute_error_seconds: int
    horizon_seconds: int
    label_quality: ArrivalQuality


@dataclass
class GroundTruthResult:
    matched: list[MatchedObservation] = field(default_factory=list)
    quarantined: list[QuarantinedObservation] = field(default_factory=list)
    arrivals: list[ObservedArrival] = field(default_factory=list)
    scores: list[PredictionScore] = field(default_factory=list)


def service_date_for(timestamp: datetime, config: MatchingConfig) -> date:
    if timestamp.tzinfo is None:
        raise ValueError("timestamp must be timezone-aware")
    local = timestamp.astimezone(ZoneInfo(config.timezone))
    day = local.date()
    if local.timetz().replace(tzinfo=None) < config.service_day_cutoff:
        day -= timedelta(days=1)
    return day


class GroundTruthMatcher:
    def __init__(
        self,
        patterns: list[RoutePattern],
        config: MatchingConfig | None = None,
    ):
        self.patterns = patterns
        self.config = config or MatchingConfig()
        self._geometry = {
            (
                pattern.operator,
                pattern.trip_id,
                pattern.service_date,
            ): _PatternGeometry(pattern)
            for pattern in patterns
        }

    def replay(
        self,
        observations: list[PositionObservation],
        predictions: list[StoredPrediction] | None = None,
    ) -> GroundTruthResult:
        result = GroundTruthResult()
        seen: set[str] = set()
        valid: list[PositionObservation] = []
        for observation in observations:
            if observation.observation_id in seen:
                result.quarantined.append(
                    QuarantinedObservation(
                        observation.observation_id,
                        QuarantineReason.duplicate_observation,
                    )
                )
                continue
            seen.add(observation.observation_id)
            reason = self._validate(observation)
            if reason:
                result.quarantined.append(
                    QuarantinedObservation(observation.observation_id, reason)
                )
            else:
                valid.append(observation)

        # Event delivery order cannot affect labels.
        valid.sort(key=lambda item: (item.observed_at, item.observation_id))
        previous: dict[tuple[str, str, str, date], MatchedObservation] = {}
        for observation in valid:
            matched, quarantine = self._match_one(observation)
            if quarantine:
                result.quarantined.append(quarantine)
                continue
            assert matched is not None
            group = (
                matched.operator,
                matched.vehicle_id,
                matched.trip_id,
                matched.service_date,
            )
            prior = previous.get(group)
            if prior is not None:
                elapsed = (matched.observed_at - prior.observed_at).total_seconds()
                delta = matched.progress_m - prior.progress_m
                if delta < -self.config.monotonic_tolerance_m:
                    result.quarantined.append(
                        QuarantinedObservation(
                            matched.observation_id,
                            QuarantineReason.non_monotonic_progress,
                        )
                    )
                    continue
                if elapsed > 0 and abs(delta) / elapsed > self.config.max_speed_mps:
                    result.quarantined.append(
                        QuarantinedObservation(
                            matched.observation_id, QuarantineReason.teleporting_gps
                        )
                    )
                    continue
            previous[group] = matched
            result.matched.append(matched)

        result.arrivals = self._infer_arrivals(result.matched, result.quarantined)
        result.scores = self._score(predictions or [], result.arrivals)
        return result

    @staticmethod
    def _validate(observation: PositionObservation) -> QuarantineReason | None:
        if (
            observation.observed_at.tzinfo is None
            or observation.ingested_at.tzinfo is None
        ):
            return QuarantineReason.invalid_timestamp
        if not (
            -90 <= observation.point.latitude <= 90
            and -180 <= observation.point.longitude <= 180
        ):
            return QuarantineReason.invalid_coordinates
        return None

    def _match_one(
        self, observation: PositionObservation
    ) -> tuple[MatchedObservation | None, QuarantinedObservation | None]:
        service_date = service_date_for(observation.observed_at, self.config)
        candidates = [
            pattern
            for pattern in self.patterns
            if pattern.operator == observation.operator
            and pattern.service_date == service_date
            and (observation.route_id is None or pattern.route_id == observation.route_id)
            and (observation.trip_id is None or pattern.trip_id == observation.trip_id)
        ]
        if not candidates:
            return None, QuarantinedObservation(
                observation.observation_id, QuarantineReason.no_route_candidate
            )
        projected = sorted(
            [
                (
                    self._geometry[
                        (pattern.operator, pattern.trip_id, pattern.service_date)
                    ].project(observation.point),
                    pattern,
                )
                for pattern in candidates
            ],
            key=lambda candidate: (
                candidate[0][0],
                candidate[1].route_id,
                candidate[1].trip_id,
            ),
        )
        (distance_m, progress_m), pattern = projected[0]
        if distance_m > self.config.max_shape_distance_m:
            return None, QuarantinedObservation(
                observation.observation_id, QuarantineReason.off_route
            )
        if len(projected) > 1:
            second_distance = projected[1][0][0]
            if second_distance - distance_m <= self.config.branch_ambiguity_m:
                return None, QuarantinedObservation(
                    observation.observation_id,
                    QuarantineReason.ambiguous_route_branch,
                )
        geometry = self._geometry[
            (pattern.operator, pattern.trip_id, pattern.service_date)
        ]
        next_stop = next(
            (
                stop
                for stop, stop_progress in geometry.stop_progress
                if stop_progress >= progress_m - self.config.stop_geofence_m
            ),
            None,
        )
        confidence = max(0.0, 1.0 - distance_m / self.config.max_shape_distance_m)
        key = _key(
            observation.operator,
            observation.observation_id,
            pattern.trip_id,
            service_date.isoformat(),
        )
        return (
            MatchedObservation(
                key,
                observation.observation_id,
                observation.operator,
                observation.vehicle_id,
                pattern.route_id,
                pattern.trip_id,
                pattern.direction_id,
                service_date,
                observation.observed_at,
                observation.ingested_at,
                observation.point,
                distance_m,
                progress_m,
                next_stop.stop_id if next_stop else None,
                next_stop.sequence if next_stop else None,
                confidence,
            ),
            None,
        )

    def _infer_arrivals(
        self,
        matched: list[MatchedObservation],
        quarantined: list[QuarantinedObservation],
    ) -> list[ObservedArrival]:
        groups: dict[tuple[str, str, str, date], list[MatchedObservation]] = {}
        for item in matched:
            groups.setdefault(
                (item.operator, item.vehicle_id, item.trip_id, item.service_date), []
            ).append(item)
        arrivals: list[ObservedArrival] = []
        for (operator, _, trip_id, service_date), items in groups.items():
            items.sort(key=lambda item: item.observed_at)
            geometry = self._geometry[(operator, trip_id, service_date)]
            for stop, stop_progress in geometry.stop_progress:
                inside = [
                    item
                    for item in items
                    if _distance_m(item.point, stop.point)
                    <= self.config.stop_geofence_m
                ]
                if inside:
                    first, last = inside[0], inside[-1]
                    dwell = (last.observed_at - first.observed_at).total_seconds()
                    quality = (
                        ArrivalQuality.high
                        if len(inside) > 1 and dwell >= self.config.dwell_seconds
                        else ArrivalQuality.medium
                    )
                    arrivals.append(
                        self._arrival(
                            first,
                            stop,
                            first.observed_at,
                            (
                                "geofence_dwell"
                                if quality == ArrivalQuality.high
                                else "geofence"
                            ),
                            quality,
                            last,
                        )
                    )
                    continue
                crossing = next(
                    (
                        (before, after)
                        for before, after in zip(items, items[1:])
                        if before.progress_m < stop_progress < after.progress_m
                    ),
                    None,
                )
                if crossing is None:
                    continue
                before, after = crossing
                gap = (after.observed_at - before.observed_at).total_seconds()
                if gap > self.config.max_sparse_gap_seconds:
                    quarantined.append(
                        QuarantinedObservation(
                            after.observation_id,
                            QuarantineReason.sparse_gap,
                            f"stop_id={stop.stop_id}",
                        )
                    )
                    continue
                fraction = (stop_progress - before.progress_m) / (
                    after.progress_m - before.progress_m
                )
                arrived_at = before.observed_at + timedelta(seconds=gap * fraction)
                arrivals.append(
                    self._arrival(
                        before,
                        stop,
                        arrived_at,
                        "shape_crossing",
                        ArrivalQuality.low,
                        after,
                    )
                )
        return sorted(arrivals, key=lambda item: (item.arrived_at, item.arrival_key))

    @staticmethod
    def _arrival(first, stop, arrived_at, method, quality, last):
        key = _key(
            first.operator,
            first.vehicle_id,
            first.trip_id,
            first.service_date.isoformat(),
            stop.stop_id,
        )
        return ObservedArrival(
            key,
            first.operator,
            first.vehicle_id,
            first.route_id,
            first.trip_id,
            first.service_date,
            stop.stop_id,
            stop.sequence,
            arrived_at,
            method,
            quality,
            first.observation_id,
            last.observation_id,
        )

    def _score(
        self, predictions: list[StoredPrediction], arrivals: list[ObservedArrival]
    ) -> list[PredictionScore]:
        quality_rank = {
            ArrivalQuality.low: 0,
            ArrivalQuality.medium: 1,
            ArrivalQuality.high: 2,
        }
        minimum = quality_rank[self.config.minimum_scoring_quality]
        scores: list[PredictionScore] = []
        for prediction in predictions:
            candidates = [
                arrival
                for arrival in arrivals
                if arrival.operator == prediction.operator
                and arrival.route_id == prediction.route_id
                and arrival.trip_id == prediction.trip_id
                and arrival.stop_id == prediction.stop_id
                and quality_rank[arrival.quality] >= minimum
                and prediction.generated_at <= arrival.arrived_at
                and abs(
                    (prediction.predicted_at - arrival.arrived_at).total_seconds()
                )
                <= self.config.prediction_tolerance_seconds
            ]
            if not candidates:
                continue
            arrival = min(
                candidates,
                key=lambda item: abs(
                    (prediction.predicted_at - item.arrived_at).total_seconds()
                ),
            )
            error = int((prediction.predicted_at - arrival.arrived_at).total_seconds())
            horizon = int(
                (arrival.arrived_at - prediction.generated_at).total_seconds()
            )
            scores.append(
                PredictionScore(
                    _key(prediction.prediction_key, arrival.arrival_key),
                    prediction.prediction_key,
                    arrival.arrival_key,
                    arrival.arrived_at,
                    error,
                    abs(error),
                    horizon,
                    arrival.quality,
                )
            )
        return scores


class _PatternGeometry:
    def __init__(self, pattern: RoutePattern):
        if len(pattern.shape) < 2:
            raise ValueError("route pattern shape requires at least two points")
        self.pattern = pattern
        self.segment_lengths = [
            _distance_m(start, end)
            for start, end in zip(pattern.shape, pattern.shape[1:])
        ]
        self.cumulative = [0.0]
        for length in self.segment_lengths:
            self.cumulative.append(self.cumulative[-1] + length)
        self.stop_progress = tuple(
            (stop, self.project(stop.point)[1])
            for stop in sorted(pattern.stops, key=lambda item: item.sequence)
        )

    def project(self, point: GeoPoint) -> tuple[float, float]:
        best = (float("inf"), 0.0)
        for index, (start, end) in enumerate(
            zip(self.pattern.shape, self.pattern.shape[1:])
        ):
            ax, ay = _local_xy(start, point)
            bx, by = _local_xy(end, point)
            dx, dy = bx - ax, by - ay
            length_sq = dx * dx + dy * dy
            fraction = 0.0 if length_sq == 0 else -(ax * dx + ay * dy) / length_sq
            fraction = min(1.0, max(0.0, fraction))
            distance = hypot(ax + fraction * dx, ay + fraction * dy)
            progress = self.cumulative[index] + fraction * self.segment_lengths[index]
            if distance < best[0]:
                best = (distance, progress)
        return best


def _local_xy(point: GeoPoint, origin: GeoPoint) -> tuple[float, float]:
    latitude_scale = 111_320.0
    longitude_scale = latitude_scale * cos(radians(origin.latitude))
    return (
        (point.longitude - origin.longitude) * longitude_scale,
        (point.latitude - origin.latitude) * latitude_scale,
    )


def _distance_m(first: GeoPoint, second: GeoPoint) -> float:
    x, y = _local_xy(first, second)
    return hypot(x, y)


def _key(*parts: object) -> str:
    return sha256("|".join(str(part) for part in parts).encode()).hexdigest()
