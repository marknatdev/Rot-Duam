import json
import time
from dataclasses import asdict
from datetime import datetime, timedelta, timezone

import httpx
import pytest
from pydantic import ValidationError

from pipeline import api_server
from pipeline.eta import (
    ArtifactModelProvider,
    CohortEligibility,
    DataStatus,
    DeterministicETAPredictor,
    ETARequest,
    ETASource,
    LoadedArtifact,
    Mode,
    OnlineFeatures,
    PredictionUnavailable,
    ScheduledCandidate,
    VehicleObservation,
    load_artifact,
    map_trip_plan,
)
from pipeline.eta.serving import ArtifactLoadError
from pipeline.eta.training import (
    BoostedTreeModel,
    CandidateArtifact,
    CATEGORICAL_FEATURES,
    FeatureEncoder,
    NUMERIC_FEATURES,
    _checksum,
)

NOW = datetime(2026, 7, 26, 3, 0, tzinfo=timezone.utc)


def loaded_artifact(version="eta-test-v1"):
    encoder = FeatureEncoder(
        names=(),
        medians={name: 0.0 for name in NUMERIC_FEATURES},
        categories={name: () for name in CATEGORICAL_FEATURES},
    )
    return LoadedArtifact(
        model_version=version,
        feature_schema_version="eta-features-v1",
        candidate=CandidateArtifact(
            encoder=encoder,
            point=BoostedTreeModel(0.5, 300.0, 0.1, ()),
            lower=BoostedTreeModel(0.1, 240.0, 0.1, ()),
            upper=BoostedTreeModel(0.9, 360.0, 0.1, ()),
            interval_adjustment=10.0,
        ),
    )


def request(*, route_id="route-1", observation_age=10, features=True):
    observation = VehicleObservation(
        observed_at=NOW - timedelta(seconds=observation_age),
        latitude=13.75,
        longitude=100.5,
        speed_mps=8,
    )
    online = OnlineFeatures(
        feature_available_at=NOW - timedelta(seconds=2),
        scheduled_seconds=420,
        remaining_distance_m=2400,
        remaining_stops=4,
        elapsed_trip_seconds=600,
        stop_sequence=8,
        local_hour=10,
        service_day_type="weekday",
        source_health_score=1,
        match_confidence=0.95,
        recent_speed_mps=8,
        direction_id="outbound",
    )
    return ETARequest(
        operator="operator-1",
        mode=Mode.bus,
        route_id=route_id,
        trip_id="trip-1",
        vehicle_id="vehicle-private",
        direction="outbound",
        target_stop_id="stop-1",
        requested_at=NOW,
        latest_observation=observation,
        online_features=online if features else None,
        scheduled=ScheduledCandidate(scheduled_at=NOW + timedelta(minutes=8)),
    )


class Cache:
    def __init__(self, fail=False):
        self.fail = fail
        self.value = None
        self.ttl = None

    async def get_eta_prediction(self, key):
        if self.fail:
            raise ConnectionError("redis down")
        return self.value

    async def set_eta_prediction(self, key, value, ttl):
        if self.fail:
            raise ConnectionError("redis down")
        self.value = value
        self.ttl = ttl


@pytest.mark.asyncio
async def test_online_inference_preserves_version_interval_and_cache_expiry():
    cache = Cache()
    model = ArtifactModelProvider(loaded_artifact(), cache=cache)
    result = await DeterministicETAPredictor(model=model).predict(request())

    assert result.source == ETASource.model
    assert result.data_status == DataStatus.estimated
    assert result.predicted_at == NOW + timedelta(seconds=300)
    assert result.interval_lower_seconds == 230
    assert result.interval_upper_seconds == 370
    assert result.model_version == "eta-test-v1"
    assert result.confidence is None
    assert cache.ttl == 110
    assert cache.ttl <= int((result.stale_after - NOW).total_seconds())


@pytest.mark.asyncio
async def test_redis_failure_bypasses_cache_and_still_serves_model():
    result = await DeterministicETAPredictor(
        model=ArtifactModelProvider(loaded_artifact(), cache=Cache(fail=True))
    ).predict(request())
    assert result.source == ETASource.model


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("eta_request", "eligibility", "reason"),
    [
        (request(observation_age=121), CohortEligibility(), "stale_gps"),
        (request(route_id=None), CohortEligibility(), "unknown_route"),
        (
            request(),
            CohortEligibility(routes=frozenset({"different-route"})),
            "ineligible_cohort",
        ),
        (request(features=False), CohortEligibility(), "feature_unavailable"),
    ],
)
async def test_expected_model_failures_use_schedule_without_500(
    eta_request, eligibility, reason
):
    predictor = DeterministicETAPredictor(
        model=ArtifactModelProvider(
            loaded_artifact(), eligibility=eligibility
        )
    )
    result = await predictor.predict(eta_request)
    assert result.source == ETASource.scheduled
    assert result.data_status == DataStatus.scheduled
    assert reason in result.fallback_reason


def test_replay_contract_rejects_features_not_available_at_prediction_time():
    with pytest.raises(
        ValidationError, match="unavailable at prediction time"
    ):
        request().model_copy(
            update={
                "online_features": request().online_features.model_copy(
                    update={"feature_available_at": NOW + timedelta(seconds=1)}
                )
            }
        ).model_validate(
            request().model_copy(
                update={
                    "online_features": request().online_features.model_copy(
                        update={
                            "feature_available_at": NOW + timedelta(seconds=1)
                        }
                    )
                }
            ).model_dump()
        )


def _write_artifact(path, *, status="candidate"):
    artifact = loaded_artifact()
    model = {
        "encoder": asdict(artifact.candidate.encoder),
        "point": asdict(artifact.candidate.point),
        "lower": asdict(artifact.candidate.lower),
        "upper": asdict(artifact.candidate.upper),
        "interval_adjustment": artifact.candidate.interval_adjustment,
        "historical_baseline": {"values": {}, "global_value": 0},
    }
    snapshot = {
        "dataset_id": "test",
        "config": {
            "cutoff": NOW.isoformat(),
            "query_version": "q1",
            "source_version": "s1",
            "feature_schema_version": "eta-features-v1",
        },
        "records": [],
    }
    snapshot["checksum"] = _checksum(
        {"config": snapshot["config"], "records": snapshot["records"]}
    )
    evaluation = {"promotion_performed": status == "promoted"}
    manifest = {
        "model_version": "eta-test-v1",
        "status": status,
        "feature_schema_version": "eta-features-v1",
        "files": {
            "snapshot.json": _checksum(snapshot),
            "model.json": _checksum(model),
            "evaluation.json": _checksum(evaluation),
        },
    }
    path.mkdir()
    for name, value in (
        ("snapshot.json", snapshot),
        ("model.json", model),
        ("evaluation.json", evaluation),
        ("manifest.json", manifest),
    ):
        (path / name).write_text(
            json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n"
        )


def test_artifact_loader_validates_checksums_schema_and_status(tmp_path):
    artifact_path = tmp_path / "artifact"
    _write_artifact(artifact_path)
    loaded = load_artifact(artifact_path, accepted_statuses=("candidate",))
    assert loaded.model_version == "eta-test-v1"

    with pytest.raises(ArtifactLoadError, match="not serveable"):
        load_artifact(artifact_path)
    model = json.loads((artifact_path / "model.json").read_text())
    model["point"]["base"] = 999
    (artifact_path / "model.json").write_text(json.dumps(model))
    with pytest.raises(ArtifactLoadError, match="validation failed"):
        load_artifact(artifact_path, accepted_statuses=("candidate",))


@pytest.mark.asyncio
async def test_corrupt_model_provider_returns_fallback_through_http_contract():
    original = api_server.eta_predictor

    class Corrupt:
        async def predict(self, request):
            raise PredictionUnavailable("model_error")

    api_server.eta_predictor = DeterministicETAPredictor(model=Corrupt())
    try:
        transport = httpx.ASGITransport(app=api_server.app)
        async with httpx.AsyncClient(
            transport=transport, base_url="http://test"
        ) as client:
            response = await client.post(
                "/internal/v1/eta/predict",
                json=request().model_dump(mode="json"),
            )
        assert response.status_code == 200
        assert response.json()["source"] == "scheduled"
        assert "model_error" in response.json()["fallback_reason"]
    finally:
        api_server.eta_predictor = original


@pytest.mark.asyncio
async def test_documented_internal_latency_profile():
    provider = ArtifactModelProvider(loaded_artifact())
    samples = []
    for _ in range(500):
        started = time.perf_counter()
        await provider.predict(request())
        samples.append((time.perf_counter() - started) * 1000)
    ordered = sorted(samples)
    p95 = ordered[int(len(ordered) * 0.95) - 1]
    p99 = ordered[int(len(ordered) * 0.99) - 1]
    print(f"warm in-process n=500 p95={p95:.3f}ms p99={p99:.3f}ms")
    assert p95 <= 100
    assert p99 <= 200


def test_bar7_trip_plan_mapping_preserves_full_eta_envelope():
    result = __import__("asyncio").run(
        DeterministicETAPredictor(
            model=ArtifactModelProvider(loaded_artifact())
        ).predict(request())
    )
    plan = {
        "id": "plan-1",
        "departures": [{"id": "departure-1", "route": "route-1"}],
    }
    mapped = map_trip_plan(plan, {"departure-1": result})
    eta = mapped["departures"][0]["eta"]

    assert mapped["id"] == "plan-1"
    assert mapped["departures"][0]["route"] == "route-1"
    assert eta["data_status"] == "estimated"
    assert eta["source"] == "model"
    assert datetime.fromisoformat(eta["predicted_at"]) == result.predicted_at
    assert datetime.fromisoformat(eta["generated_at"]) == result.generated_at
    assert datetime.fromisoformat(eta["stale_after"]) == result.stale_after
    assert eta["confidence"] is None
    assert eta["model_version"] == "eta-test-v1"
    assert eta["fallback_reason"] == result.fallback_reason
