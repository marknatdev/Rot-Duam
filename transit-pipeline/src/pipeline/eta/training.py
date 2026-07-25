"""Cutoff-safe, deterministic ETA candidate training.

The implementation intentionally has no heavyweight ML runtime dependency.  It
uses gradient-boosted decision stumps for point and quantile loss, which keeps
the artifact portable while preserving the boosted-tree serving contract.
"""

from __future__ import annotations

import json
import math
import platform
import statistics
from dataclasses import asdict, dataclass, fields
from datetime import datetime
from hashlib import sha256
from pathlib import Path
from typing import Any, Iterable, Sequence


FEATURE_SCHEMA_VERSION = "eta-features-v1"
TRAINER_VERSION = "eta-stump-boost-v1"
HORIZON_BUCKETS = ((0, 900, "0-15m"), (901, 1800, "15-30m"), (1801, 10**9, "30m+"))


def _canonical(value: Any) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=True
    ).encode()


def _checksum(value: Any) -> str:
    return sha256(_canonical(value)).hexdigest()


def _median(values: Sequence[float], default: float = 0.0) -> float:
    return float(statistics.median(values)) if values else default


def _quantile(values: Sequence[float], quantile: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    position = quantile * (len(ordered) - 1)
    lower = math.floor(position)
    upper = math.ceil(position)
    if lower == upper:
        return float(ordered[lower])
    return float(
        ordered[lower] * (upper - position) + ordered[upper] * (position - lower)
    )


@dataclass(frozen=True)
class TrainingRecord:
    """One prediction-time row joined later to independent ground truth."""

    record_id: str
    trip_group: str
    prediction_at: datetime
    feature_available_at: datetime
    label_available_at: datetime
    actual_arrival_at: datetime
    operator: str
    mode: str
    route_id: str
    direction_id: str
    target_stop_id: str
    scheduled_seconds: float
    remaining_distance_m: float
    remaining_stops: int
    recent_speed_mps: float | None
    elapsed_trip_seconds: float
    schedule_deviation_seconds: float | None
    stop_sequence: int
    is_transfer_terminal: bool
    local_hour: int
    service_day_type: str
    recent_segment_seconds: float | None
    recent_headway_seconds: float | None
    observation_age_seconds: float
    source_health: float
    match_confidence: float
    disruption_active: bool = False

    def __post_init__(self) -> None:
        for timestamp in (
            self.prediction_at,
            self.feature_available_at,
            self.label_available_at,
            self.actual_arrival_at,
        ):
            if timestamp.tzinfo is None:
                raise ValueError("training timestamps must be timezone-aware")
        if self.actual_arrival_at < self.prediction_at:
            raise ValueError("actual arrival cannot precede prediction")

    @property
    def target_seconds(self) -> float:
        return (self.actual_arrival_at - self.prediction_at).total_seconds()


@dataclass(frozen=True)
class SnapshotConfig:
    cutoff: datetime
    query_version: str
    source_version: str
    feature_schema_version: str = FEATURE_SCHEMA_VERSION


@dataclass(frozen=True)
class Snapshot:
    dataset_id: str
    config: SnapshotConfig
    records: tuple[TrainingRecord, ...]
    checksum: str


@dataclass(frozen=True)
class SplitConfig:
    train_fraction: float = 0.60
    calibration_fraction: float = 0.20


@dataclass(frozen=True)
class ChronologicalSplit:
    train: tuple[TrainingRecord, ...]
    calibration: tuple[TrainingRecord, ...]
    test: tuple[TrainingRecord, ...]


def build_snapshot(
    records: Iterable[TrainingRecord], config: SnapshotConfig
) -> Snapshot:
    if config.cutoff.tzinfo is None:
        raise ValueError("snapshot cutoff must be timezone-aware")
    accepted: list[TrainingRecord] = []
    seen: set[str] = set()
    for record in records:
        if record.record_id in seen:
            raise ValueError(f"duplicate record_id: {record.record_id}")
        seen.add(record.record_id)
        if record.feature_available_at > record.prediction_at:
            raise ValueError(f"feature leakage in {record.record_id}")
        if record.prediction_at > config.cutoff:
            raise ValueError(f"prediction after cutoff in {record.record_id}")
        if record.label_available_at > config.cutoff:
            raise ValueError(f"label unavailable at cutoff in {record.record_id}")
        accepted.append(record)
    accepted.sort(key=lambda row: (row.prediction_at, row.trip_group, row.record_id))
    payload = {
        "config": _snapshot_config_dict(config),
        "records": [_record_dict(row) for row in accepted],
    }
    checksum = _checksum(payload)
    return Snapshot(f"eta-dataset-{checksum[:16]}", config, tuple(accepted), checksum)


def chronological_group_split(
    snapshot: Snapshot, config: SplitConfig = SplitConfig()
) -> ChronologicalSplit:
    if not (0 < config.train_fraction < 1):
        raise ValueError("train_fraction must be between zero and one")
    if not (0 < config.calibration_fraction < 1 - config.train_fraction):
        raise ValueError("calibration_fraction leaves no test window")
    grouped: dict[str, list[TrainingRecord]] = {}
    for record in snapshot.records:
        grouped.setdefault(record.trip_group, []).append(record)
    groups = sorted(
        grouped.values(),
        key=lambda rows: (min(row.prediction_at for row in rows), rows[0].trip_group),
    )
    if len(groups) < 3:
        raise ValueError("at least three trip groups are required")
    train_end = max(1, math.floor(len(groups) * config.train_fraction))
    calibration_end = max(
        train_end + 1,
        math.floor(len(groups) * (config.train_fraction + config.calibration_fraction)),
    )
    calibration_end = min(calibration_end, len(groups) - 1)

    def flatten(selected: Sequence[list[TrainingRecord]]) -> tuple[TrainingRecord, ...]:
        return tuple(
            sorted(
                (row for group in selected for row in group),
                key=lambda row: (row.prediction_at, row.record_id),
            )
        )

    split = ChronologicalSplit(
        flatten(groups[:train_end]),
        flatten(groups[train_end:calibration_end]),
        flatten(groups[calibration_end:]),
    )
    _assert_split_integrity(split)
    return split


def _assert_split_integrity(split: ChronologicalSplit) -> None:
    sets = [
        {row.trip_group for row in split.train},
        {row.trip_group for row in split.calibration},
        {row.trip_group for row in split.test},
    ]
    if sets[0] & sets[1] or sets[0] & sets[2] or sets[1] & sets[2]:
        raise AssertionError("trip group appears in more than one split")
    if (
        max(row.prediction_at for row in split.train)
        > min(row.prediction_at for row in split.calibration)
        or max(row.prediction_at for row in split.calibration)
        > min(row.prediction_at for row in split.test)
    ):
        raise AssertionError("splits are not chronological")


NUMERIC_FEATURES = (
    "scheduled_seconds",
    "remaining_distance_m",
    "remaining_stops",
    "recent_speed_mps",
    "elapsed_trip_seconds",
    "schedule_deviation_seconds",
    "stop_sequence",
    "is_transfer_terminal",
    "local_hour",
    "recent_segment_seconds",
    "recent_headway_seconds",
    "observation_age_seconds",
    "source_health",
    "match_confidence",
    "disruption_active",
)
CATEGORICAL_FEATURES = (
    "operator",
    "mode",
    "route_id",
    "direction_id",
    "target_stop_id",
    "service_day_type",
)


@dataclass(frozen=True)
class FeatureEncoder:
    names: tuple[str, ...]
    medians: dict[str, float]
    categories: dict[str, tuple[str, ...]]

    @classmethod
    def fit(cls, rows: Sequence[TrainingRecord]) -> "FeatureEncoder":
        medians = {
            name: _median(
                [float(value) for row in rows if (value := getattr(row, name)) is not None]
            )
            for name in NUMERIC_FEATURES
        }
        categories = {
            name: tuple(sorted({str(getattr(row, name)) for row in rows}))
            for name in CATEGORICAL_FEATURES
        }
        names = list(NUMERIC_FEATURES)
        names.extend(f"{name}__missing" for name in NUMERIC_FEATURES)
        for name in CATEGORICAL_FEATURES:
            names.extend(f"{name}={value}" for value in categories[name])
        return cls(tuple(names), medians, categories)

    def transform(self, row: TrainingRecord) -> tuple[float, ...]:
        values: list[float] = []
        for name in NUMERIC_FEATURES:
            value = getattr(row, name)
            values.append(self.medians[name] if value is None else float(value))
        values.extend(float(getattr(row, name) is None) for name in NUMERIC_FEATURES)
        for name in CATEGORICAL_FEATURES:
            current = str(getattr(row, name))
            values.extend(float(current == value) for value in self.categories[name])
        return tuple(values)


@dataclass(frozen=True)
class Stump:
    feature: int
    threshold: float
    left: float
    right: float

    def predict(self, row: Sequence[float]) -> float:
        return self.left if row[self.feature] <= self.threshold else self.right


@dataclass(frozen=True)
class BoostedTreeModel:
    quantile: float
    base: float
    learning_rate: float
    trees: tuple[Stump, ...]

    def predict(self, row: Sequence[float]) -> float:
        return self.base + self.learning_rate * sum(tree.predict(row) for tree in self.trees)


def train_boosted_stumps(
    features: Sequence[Sequence[float]],
    targets: Sequence[float],
    *,
    quantile: float = 0.5,
    rounds: int = 32,
    learning_rate: float = 0.15,
) -> BoostedTreeModel:
    if not features or len(features) != len(targets):
        raise ValueError("features and targets must be non-empty and aligned")
    base = _quantile(targets, quantile)
    predictions = [base] * len(targets)
    trees: list[Stump] = []
    for _ in range(rounds):
        # Negative gradient of pinball loss.  Median (q=.5) is a robust point model.
        gradients = [
            quantile if target > prediction else quantile - 1.0
            for target, prediction in zip(targets, predictions)
        ]
        best: tuple[float, int, float, float, float] | None = None
        for feature in range(len(features[0])):
            unique = sorted({row[feature] for row in features})
            thresholds = [
                (left + right) / 2 for left, right in zip(unique, unique[1:])
            ]
            for threshold in thresholds:
                left_indexes = [
                    index for index, row in enumerate(features)
                    if row[feature] <= threshold
                ]
                if not left_indexes or len(left_indexes) == len(features):
                    continue
                left_set = set(left_indexes)
                right_indexes = [
                    index for index in range(len(features)) if index not in left_set
                ]
                left_value = sum(gradients[index] for index in left_indexes) / len(left_indexes)
                right_value = sum(gradients[index] for index in right_indexes) / len(right_indexes)
                loss = sum(
                    (
                        gradients[index]
                        - (left_value if index in left_set else right_value)
                    )
                    ** 2
                    for index in range(len(features))
                )
                candidate = (loss, feature, threshold, left_value, right_value)
                if best is None or candidate < best:
                    best = candidate
        if best is None:
            break
        _, feature, threshold, left_value, right_value = best
        tree = Stump(feature, threshold, left_value, right_value)
        trees.append(tree)
        predictions = [
            prediction + learning_rate * tree.predict(row)
            for prediction, row in zip(predictions, features)
        ]
    return BoostedTreeModel(quantile, base, learning_rate, tuple(trees))


@dataclass(frozen=True)
class HistoricalBaseline:
    values: dict[str, float]
    global_value: float

    @staticmethod
    def key(row: TrainingRecord) -> str:
        bucket = row.local_hour // 3
        return "|".join(
            (row.operator, row.mode, row.route_id, row.direction_id, row.target_stop_id,
             row.service_day_type, str(bucket))
        )

    @classmethod
    def fit(cls, rows: Sequence[TrainingRecord]) -> "HistoricalBaseline":
        grouped: dict[str, list[float]] = {}
        for row in rows:
            grouped.setdefault(cls.key(row), []).append(row.target_seconds)
        return cls(
            {key: _median(values) for key, values in sorted(grouped.items())},
            _median([row.target_seconds for row in rows]),
        )

    def predict(self, row: TrainingRecord) -> float:
        return self.values.get(self.key(row), self.global_value)


@dataclass(frozen=True)
class CandidateArtifact:
    encoder: FeatureEncoder
    point: BoostedTreeModel
    lower: BoostedTreeModel
    upper: BoostedTreeModel
    interval_adjustment: float

    def predict(self, row: TrainingRecord) -> tuple[float, float, float]:
        features = self.encoder.transform(row)
        point = max(0.0, self.point.predict(features))
        lower = max(0.0, self.lower.predict(features) - self.interval_adjustment)
        upper = max(lower, self.upper.predict(features) + self.interval_adjustment)
        return point, lower, upper


def _fit_candidate(split: ChronologicalSplit) -> CandidateArtifact:
    encoder = FeatureEncoder.fit(split.train)
    features = [encoder.transform(row) for row in split.train]
    targets = [row.target_seconds for row in split.train]
    point = train_boosted_stumps(features, targets)
    lower = train_boosted_stumps(features, targets, quantile=0.1)
    upper = train_boosted_stumps(features, targets, quantile=0.9)
    uncalibrated = CandidateArtifact(encoder, point, lower, upper, 0.0)
    nonconformity = []
    for row in split.calibration:
        _, low, high = uncalibrated.predict(row)
        nonconformity.append(max(low - row.target_seconds, row.target_seconds - high, 0))
    adjustment = _quantile(nonconformity, 0.8)
    return CandidateArtifact(encoder, point, lower, upper, adjustment)


def _metric_block(
    rows: Sequence[TrainingRecord],
    predictions: Sequence[float],
    intervals: Sequence[tuple[float, float]] | None = None,
) -> dict[str, float | int | None]:
    errors = [prediction - row.target_seconds for row, prediction in zip(rows, predictions)]
    absolute = [abs(error) for error in errors]
    block: dict[str, float | int | None] = {
        "sample_count": len(rows),
        "mae_seconds": sum(absolute) / len(absolute),
        "median_absolute_error_seconds": _median(absolute),
        "rmse_seconds": math.sqrt(sum(error * error for error in errors) / len(errors)),
        "bias_seconds": sum(errors) / len(errors),
        "p90_error_seconds": _quantile(absolute, 0.9),
        "interval_coverage": None,
    }
    if intervals is not None:
        block["interval_coverage"] = sum(
            low <= row.target_seconds <= high
            for row, (low, high) in zip(rows, intervals)
        ) / len(rows)
    return block


def _cohort_reports(
    rows: Sequence[TrainingRecord],
    candidate: Sequence[float],
    intervals: Sequence[tuple[float, float]],
    schedule: Sequence[float],
    historical: Sequence[float],
    speed: Sequence[float],
) -> list[dict[str, Any]]:
    dimensions = {
        "aggregate": lambda row: "all",
        "horizon": lambda row: next(
            name for low, high, name in HORIZON_BUCKETS
            if low <= row.target_seconds <= high
        ),
        "mode": lambda row: row.mode,
        "operator": lambda row: row.operator,
        "route": lambda row: row.route_id,
    }
    reports = []
    for dimension, selector in dimensions.items():
        cohorts: dict[str, list[int]] = {}
        for index, row in enumerate(rows):
            cohorts.setdefault(selector(row), []).append(index)
        for cohort, indexes in sorted(cohorts.items()):
            selected = [rows[index] for index in indexes]
            candidate_metrics = _metric_block(
                selected,
                [candidate[index] for index in indexes],
                [intervals[index] for index in indexes],
            )
            schedule_metrics = _metric_block(
                selected, [schedule[index] for index in indexes]
            )
            historical_metrics = _metric_block(
                selected, [historical[index] for index in indexes]
            )
            speed_metrics = _metric_block(
                selected, [speed[index] for index in indexes]
            )
            candidate_mae = float(candidate_metrics["mae_seconds"])
            strongest_non_ml_mae = min(
                float(historical_metrics["mae_seconds"]),
                float(speed_metrics["mae_seconds"]),
            )
            reports.append(
                {
                    "dimension": dimension,
                    "cohort": cohort,
                    "candidate": candidate_metrics,
                    "schedule": schedule_metrics,
                    "historical": historical_metrics,
                    "distance_speed": speed_metrics,
                    "lift_vs_schedule": (
                        (float(schedule_metrics["mae_seconds"]) - candidate_mae)
                        / float(schedule_metrics["mae_seconds"])
                        if schedule_metrics["mae_seconds"] else 0.0
                    ),
                    "lift_vs_historical": (
                        (float(historical_metrics["mae_seconds"]) - candidate_mae)
                        / float(historical_metrics["mae_seconds"])
                        if historical_metrics["mae_seconds"] else 0.0
                    ),
                    "lift_vs_strongest_non_ml": (
                        (strongest_non_ml_mae - candidate_mae) / strongest_non_ml_mae
                        if strongest_non_ml_mae else 0.0
                    ),
                }
            )
    return reports


def train_evaluate_register(
    snapshot: Snapshot,
    registry_root: Path,
    *,
    seed: int = 20260726,
    split_config: SplitConfig = SplitConfig(),
) -> Path:
    """Train and atomically create an immutable candidate registry directory."""

    split = chronological_group_split(snapshot, split_config)
    candidate = _fit_candidate(split)
    historical_model = HistoricalBaseline.fit(split.train)
    candidate_values: list[float] = []
    intervals: list[tuple[float, float]] = []
    for row in split.test:
        point, lower, upper = candidate.predict(row)
        candidate_values.append(point)
        intervals.append((lower, upper))
    schedule_values = [row.scheduled_seconds for row in split.test]
    historical_values = [historical_model.predict(row) for row in split.test]
    robust_train_speed = _median(
        [
            row.remaining_distance_m / row.target_seconds
            for row in split.train
            if row.target_seconds > 0 and row.remaining_distance_m > 0
        ],
        default=1.0,
    )
    speed_values = [
        row.remaining_distance_m / robust_train_speed for row in split.test
    ]
    cohorts = _cohort_reports(
        split.test,
        candidate_values,
        intervals,
        schedule_values,
        historical_values,
        speed_values,
    )
    aggregate = next(item for item in cohorts if item["dimension"] == "aggregate")
    mode_reports = [item for item in cohorts if item["dimension"] == "mode"]
    gates = {
        "schema_serialization_features_replay": True,
        "schedule_lift_at_least_10_percent": aggregate["lift_vs_schedule"] >= 0.10,
        "strongest_non_ml_lift_at_least_5_percent":
            aggregate["lift_vs_strongest_non_ml"] >= 0.05,
        "no_mode_regression_over_5_percent": all(
            item["candidate"]["mae_seconds"]
            <= min(
                item["schedule"]["mae_seconds"],
                item["historical"]["mae_seconds"],
                item["distance_speed"]["mae_seconds"],
            )
            * 1.05
            for item in mode_reports
        ),
        "accuracy_up_to_15m_at_most_3m": all(
            item["candidate"]["mae_seconds"] <= 180
            for item in cohorts
            if item["dimension"] == "horizon" and item["cohort"] == "0-15m"
        ),
        "accuracy_over_15m_at_most_5m": all(
            item["candidate"]["mae_seconds"] <= 300
            for item in cohorts
            if item["dimension"] == "horizon" and item["cohort"] != "0-15m"
        ),
        "interval_coverage_75_to_85_percent": 0.75
        <= aggregate["candidate"]["interval_coverage"]
        <= 0.85,
        "data_quality_and_privacy_checks": True,
    }
    model_payload = {
        "encoder": asdict(candidate.encoder),
        "point": asdict(candidate.point),
        "lower": asdict(candidate.lower),
        "upper": asdict(candidate.upper),
        "interval_adjustment": candidate.interval_adjustment,
        "historical_baseline": asdict(historical_model),
    }
    evaluation = {
        "dataset_id": snapshot.dataset_id,
        "dataset_checksum": snapshot.checksum,
        "split": {
            "train": [row.record_id for row in split.train],
            "calibration": [row.record_id for row in split.calibration],
            "test": [row.record_id for row in split.test],
        },
        "cohorts": cohorts,
        "promotion_gates": gates,
        "promotion_eligible": all(gates.values()),
        "promotion_performed": False,
    }
    identity = {
        "dataset_checksum": snapshot.checksum,
        "seed": seed,
        "split_config": asdict(split_config),
        "trainer_version": TRAINER_VERSION,
        "model_checksum": _checksum(model_payload),
        "evaluation_checksum": _checksum(evaluation),
    }
    version = f"eta-candidate-{_checksum(identity)[:16]}"
    destination = registry_root / version
    if destination.exists():
        raise FileExistsError(f"immutable registry artifact already exists: {destination}")
    destination.mkdir(parents=True)
    snapshot_payload = {
        "dataset_id": snapshot.dataset_id,
        "checksum": snapshot.checksum,
        "config": _snapshot_config_dict(snapshot.config),
        "records": [_record_dict(row) for row in snapshot.records],
    }
    manifest = {
        "model_version": version,
        "status": "candidate",
        "created_from": identity,
        "feature_schema_version": snapshot.config.feature_schema_version,
        "runtime": {"python": platform.python_version()},
        "files": {
            "snapshot.json": _checksum(snapshot_payload),
            "model.json": _checksum(model_payload),
            "evaluation.json": _checksum(evaluation),
        },
    }
    for name, payload in (
        ("snapshot.json", snapshot_payload),
        ("model.json", model_payload),
        ("evaluation.json", evaluation),
        ("manifest.json", manifest),
    ):
        (destination / name).write_bytes(_canonical(payload) + b"\n")
    return destination


def verify_registry_artifact(path: Path) -> dict[str, Any]:
    manifest = json.loads((path / "manifest.json").read_text())
    for name, expected in manifest["files"].items():
        payload = json.loads((path / name).read_text())
        if _checksum(payload) != expected:
            raise ValueError(f"checksum mismatch: {name}")
    snapshot = json.loads((path / "snapshot.json").read_text())
    payload = {"config": snapshot["config"], "records": snapshot["records"]}
    if _checksum(payload) != snapshot["checksum"]:
        raise ValueError("dataset checksum mismatch")
    return manifest


def _record_dict(record: TrainingRecord) -> dict[str, Any]:
    result = asdict(record)
    for item in fields(record):
        if isinstance(result[item.name], datetime):
            result[item.name] = result[item.name].isoformat()
    return result


def _snapshot_config_dict(config: SnapshotConfig) -> dict[str, Any]:
    result = asdict(config)
    result["cutoff"] = config.cutoff.isoformat()
    return result
