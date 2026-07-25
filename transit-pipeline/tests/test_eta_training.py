import json
from dataclasses import replace
from datetime import datetime, timedelta, timezone

import pytest

from pipeline.eta.training import (
    SnapshotConfig,
    TrainingRecord,
    build_snapshot,
    chronological_group_split,
    train_evaluate_register,
    verify_registry_artifact,
)


START = datetime(2026, 1, 1, tzinfo=timezone.utc)


def record(index: int, row_in_trip: int = 0) -> TrainingRecord:
    prediction = START + timedelta(days=index, minutes=row_in_trip)
    # A stable nonlinear relationship that schedule and coarse historical groups
    # do not capture as well as the shared prediction-time features.
    remaining = 1000 + (index % 7) * 350 + row_in_trip * 80
    target = 80 + remaining / 5 + (index % 3) * 12
    return TrainingRecord(
        record_id=f"r-{index}-{row_in_trip}",
        trip_group=f"trip-{index}",
        prediction_at=prediction,
        feature_available_at=prediction - timedelta(seconds=2),
        label_available_at=prediction + timedelta(hours=2),
        actual_arrival_at=prediction + timedelta(seconds=target),
        operator=f"operator-{index % 2}",
        mode=("bus", "rail", "boat")[index % 3],
        route_id=f"route-{index % 4}",
        direction_id=str(index % 2),
        target_stop_id=f"stop-{index % 5}",
        scheduled_seconds=target + 180 + (index % 2) * 50,
        remaining_distance_m=remaining,
        remaining_stops=1 + index % 8,
        recent_speed_mps=4 + index % 5,
        elapsed_trip_seconds=200 + index * 10,
        schedule_deviation_seconds=(-30 + index % 6 * 10),
        stop_sequence=1 + index % 12,
        is_transfer_terminal=index % 5 == 0,
        local_hour=6 + index % 16,
        service_day_type="weekday" if index % 7 < 5 else "weekend",
        recent_segment_seconds=100 + index % 6 * 20,
        recent_headway_seconds=300 + index % 4 * 30,
        observation_age_seconds=5 + index % 10,
        source_health=0.95,
        match_confidence=0.9,
        disruption_active=index % 13 == 0,
    )


def snapshot():
    rows = [record(index, row) for index in range(30) for row in range(2)]
    return build_snapshot(
        rows,
        SnapshotConfig(
            cutoff=START + timedelta(days=40),
            query_version="ground-truth-query-v1",
            source_version="bar-25-v1",
        ),
    )


def test_snapshot_rejects_prediction_time_and_cutoff_leakage():
    base = record(1)
    with pytest.raises(ValueError, match="feature leakage"):
        build_snapshot(
            [replace(base, feature_available_at=base.prediction_at + timedelta(seconds=1))],
            SnapshotConfig(START + timedelta(days=3), "q1", "source1"),
        )
    with pytest.raises(ValueError, match="label unavailable"):
        build_snapshot(
            [replace(base, label_available_at=START + timedelta(days=4))],
            SnapshotConfig(START + timedelta(days=3), "q1", "source1"),
        )


def test_split_is_chronological_and_keeps_trip_groups_together():
    split = chronological_group_split(snapshot())
    groups = [
        {row.trip_group for row in split.train},
        {row.trip_group for row in split.calibration},
        {row.trip_group for row in split.test},
    ]
    assert not groups[0] & groups[1]
    assert not groups[1] & groups[2]
    assert not groups[0] & groups[2]
    assert max(row.prediction_at for row in split.train) <= min(
        row.prediction_at for row in split.calibration
    )
    assert max(row.prediction_at for row in split.calibration) <= min(
        row.prediction_at for row in split.test
    )


def test_seeded_run_is_reproducible_and_registry_is_immutable(tmp_path):
    first = train_evaluate_register(snapshot(), tmp_path / "one", seed=17)
    second = train_evaluate_register(snapshot(), tmp_path / "two", seed=17)
    first_manifest = verify_registry_artifact(first)
    second_manifest = verify_registry_artifact(second)

    assert first.name == second.name
    assert first_manifest["created_from"] == second_manifest["created_from"]
    assert (first / "model.json").read_bytes() == (second / "model.json").read_bytes()
    with pytest.raises(FileExistsError, match="immutable"):
        train_evaluate_register(snapshot(), tmp_path / "one", seed=17)


def test_report_has_accuracy_calibration_lift_and_required_cohorts(tmp_path):
    artifact = train_evaluate_register(snapshot(), tmp_path)
    report = json.loads((artifact / "evaluation.json").read_text())
    dimensions = {row["dimension"] for row in report["cohorts"]}
    aggregate = next(row for row in report["cohorts"] if row["dimension"] == "aggregate")

    assert dimensions == {"aggregate", "horizon", "mode", "operator", "route"}
    assert {
        "mae_seconds",
        "median_absolute_error_seconds",
        "rmse_seconds",
        "bias_seconds",
        "p90_error_seconds",
        "interval_coverage",
        "sample_count",
    } <= aggregate["candidate"].keys()
    assert "lift_vs_schedule" in aggregate
    assert "lift_vs_historical" in aggregate
    assert "lift_vs_strongest_non_ml" in aggregate
    assert "distance_speed" in aggregate
    assert {
        "schema_serialization_features_replay",
        "schedule_lift_at_least_10_percent",
        "strongest_non_ml_lift_at_least_5_percent",
        "no_mode_regression_over_5_percent",
        "accuracy_up_to_15m_at_most_3m",
        "accuracy_over_15m_at_most_5m",
        "interval_coverage_75_to_85_percent",
        "data_quality_and_privacy_checks",
    } == report["promotion_gates"].keys()
    assert report["promotion_performed"] is False
    assert json.loads((artifact / "manifest.json").read_text())["status"] == "candidate"


def test_checksum_detects_tampering(tmp_path):
    artifact = train_evaluate_register(snapshot(), tmp_path)
    report = json.loads((artifact / "evaluation.json").read_text())
    report["promotion_performed"] = True
    (artifact / "evaluation.json").write_text(json.dumps(report))
    with pytest.raises(ValueError, match="checksum mismatch"):
        verify_registry_artifact(artifact)
