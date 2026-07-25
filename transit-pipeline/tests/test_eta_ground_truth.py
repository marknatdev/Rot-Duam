import json
from datetime import date, datetime, timedelta
from pathlib import Path

from pipeline.eta import (
    ArrivalQuality,
    GeoPoint,
    GroundTruthMatcher,
    MatchingConfig,
    PositionObservation,
    QuarantineReason,
    RoutePattern,
    RouteStop,
    StoredPrediction,
)

FIXTURES = json.loads(
    (Path(__file__).parent / "fixtures" / "eta_ground_truth_replays.json").read_text()
)


def point(longitude, latitude=13.75):
    return GeoPoint(latitude, longitude)


def pattern(
    trip_id="trip-main",
    route_id="R1",
    service_date=date(2026, 7, 25),
    shape=None,
    stops=None,
):
    return RoutePattern(
        operator="test",
        route_id=route_id,
        trip_id=trip_id,
        direction_id="outbound",
        service_date=service_date,
        shape=tuple(shape or [point(100.0), point(100.006)]),
        stops=tuple(
            stops
            or [
                RouteStop("S1", 1, point(100.002)),
                RouteStop("TERM", 2, point(100.006)),
            ]
        ),
    )


def observations(case, trip_id="trip-main", route_id="R1"):
    return [
        PositionObservation(
            observation_id=row[0],
            operator="test",
            vehicle_id="vehicle-operational-id",
            observed_at=datetime.fromisoformat(row[1]),
            ingested_at=datetime.fromisoformat(row[1]) + timedelta(seconds=3),
            point=GeoPoint(row[2], row[3]),
            route_id=route_id,
            trip_id=trip_id,
        )
        for row in FIXTURES[case]["observations"]
    ]


def test_labelled_replay_handles_out_of_order_terminal_dwell_and_duplicate():
    case = FIXTURES["out_of_order_terminal_and_duplicate"]
    matcher = GroundTruthMatcher([pattern()])
    result = matcher.replay(observations("out_of_order_terminal_and_duplicate"))
    arrivals = {arrival.stop_id: arrival for arrival in result.arrivals}

    for stop_id, (expected_time, expected_quality) in case[
        "expected_arrivals"
    ].items():
        assert abs(
            (
                arrivals[stop_id].arrived_at - datetime.fromisoformat(expected_time)
            ).total_seconds()
        ) <= 1
        assert arrivals[stop_id].quality.value == expected_quality
    assert QuarantineReason.duplicate_observation in {
        item.reason for item in result.quarantined
    }
    assert matcher.replay(
        observations("out_of_order_terminal_and_duplicate")
    ) == result


def test_sparse_gps_crossing_is_a_low_quality_arrival():
    sparse_pattern = pattern(
        trip_id="trip-sparse",
        stops=[RouteStop("MID", 1, point(100.003))],
    )
    result = GroundTruthMatcher([sparse_pattern]).replay(
        observations("sparse_crossing", trip_id="trip-sparse")
    )
    expected_time, expected_quality = FIXTURES["sparse_crossing"][
        "expected_arrivals"
    ]["MID"]

    assert len(result.arrivals) == 1
    assert abs(
        (
            result.arrivals[0].arrived_at - datetime.fromisoformat(expected_time)
        ).total_seconds()
    ) <= 1
    assert result.arrivals[0].quality.value == expected_quality


def test_shared_branch_is_explicitly_ambiguous_without_trip_hint():
    branch_a = pattern(
        trip_id="branch-a",
        shape=[point(100.0), point(100.002), point(100.004, 13.752)],
        stops=[RouteStop("A", 1, point(100.004, 13.752))],
    )
    branch_b = pattern(
        trip_id="branch-b",
        shape=[point(100.0), point(100.002), point(100.004, 13.748)],
        stops=[RouteStop("B", 1, point(100.004, 13.748))],
    )
    timestamp = datetime.fromisoformat("2026-07-25T10:00:00+07:00")
    observation = PositionObservation(
        "branch-observation",
        "test",
        "vehicle",
        timestamp,
        timestamp + timedelta(seconds=2),
        point(100.001),
        route_id="R1",
    )

    result = GroundTruthMatcher([branch_a, branch_b]).replay([observation])

    assert result.matched == []
    assert result.quarantined[0].reason == QuarantineReason.ambiguous_route_branch
    assert result.arrivals == []


def test_bangkok_early_morning_maps_to_previous_service_date():
    boundary_pattern = pattern(service_date=date(2026, 7, 25))
    result = GroundTruthMatcher([boundary_pattern]).replay(
        observations("bangkok_service_boundary")
    )

    assert result.matched[0].service_date.isoformat() == FIXTURES[
        "bangkok_service_boundary"
    ]["expected_service_date"]


def test_prediction_matches_only_independent_quality_ground_truth():
    matcher = GroundTruthMatcher([pattern()])
    generated_at = datetime.fromisoformat("2026-07-25T11:55:00+07:00")
    predictions = [
        StoredPrediction(
            "model-prediction", "test", "R1", "trip-main", "S1", generated_at,
            datetime.fromisoformat("2026-07-25T12:01:30+07:00"), "model",
        ),
        StoredPrediction(
            "operator-baseline", "test", "R1", "trip-main", "S1", generated_at,
            datetime.fromisoformat("2026-07-25T12:02:00+07:00"), "operator",
        ),
    ]

    result = matcher.replay(
        observations("out_of_order_terminal_and_duplicate"), predictions
    )

    assert {score.prediction_key for score in result.scores} == {
        "model-prediction",
        "operator-baseline",
    }
    model_score = next(
        score for score in result.scores if score.prediction_key == "model-prediction"
    )
    assert model_score.actual_arrival_at == datetime.fromisoformat(
        "2026-07-25T12:01:00+07:00"
    )
    assert model_score.label_quality == ArrivalQuality.high
    assert model_score.signed_error_seconds == 30


def test_teleport_and_large_sparse_gap_are_quarantined():
    long_pattern = pattern(
        trip_id="long",
        shape=[point(100.0), point(100.02)],
        stops=[RouteStop("MID", 1, point(100.01))],
    )
    start = datetime.fromisoformat("2026-07-25T14:00:00+07:00")
    first = PositionObservation(
        "t1", "test", "vehicle", start, start, point(100.0), "R1", "long"
    )
    teleport = PositionObservation(
        "t2", "test", "vehicle", start + timedelta(seconds=5),
        start + timedelta(seconds=5), point(100.02), "R1", "long",
    )
    result = GroundTruthMatcher([long_pattern]).replay([first, teleport])
    assert QuarantineReason.teleporting_gps in {
        item.reason for item in result.quarantined
    }

    gap = PositionObservation(
        "g2", "test", "vehicle", start + timedelta(minutes=5),
        start + timedelta(minutes=5), point(100.02), "R1", "long",
    )
    gap_result = GroundTruthMatcher(
        [long_pattern],
        MatchingConfig(max_speed_mps=100, max_sparse_gap_seconds=30),
    ).replay([first, gap])
    assert QuarantineReason.sparse_gap in {
        item.reason for item in gap_result.quarantined
    }
    assert gap_result.arrivals == []
