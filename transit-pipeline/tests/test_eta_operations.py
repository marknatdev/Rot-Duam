import json
from dataclasses import replace
from datetime import datetime, timedelta, timezone

import pytest

from pipeline.eta.operations import (
    AlertPolicy,
    MonitoringSample,
    ReleaseController,
    ShadowEvaluator,
    evaluate_alerts,
    quality_report,
)
from pipeline.eta.predictor import DeterministicETAPredictor
from pipeline.eta.retention import RetentionPolicy, run_retention
from pipeline.eta.serving import CohortEligibility
from tests.test_eta_serving import loaded_artifact, request


NOW = datetime(2026, 7, 20, tzinfo=timezone.utc)


def sample(index: int, *, degraded: bool = False) -> MonitoringSample:
    return MonitoringSample(
        prediction_key=f"safe-{index}",
        occurred_at=NOW,
        model_version="eta-v2",
        mode="bus",
        source="scheduled" if degraded else "model",
        fallback_reason="stale_gps" if degraded else None,
        observation_age_seconds=180 if degraded else 5,
        prediction_seconds=600 if degraded else 120,
        interval_lower_seconds=100,
        interval_upper_seconds=140,
        actual_seconds=1200 if degraded else 120,
        label_quality="high",
        feature_drift_score=0.8 if degraded else 0.01,
    )


def test_dashboard_and_alerts_cover_quality_system_and_minimum_samples():
    below_minimum = quality_report(sample(i, degraded=True) for i in range(29))
    assert evaluate_alerts(below_minimum) == []

    report = quality_report(sample(i, degraded=True) for i in range(30))
    assert set(report) == {
        "accuracy",
        "calibration",
        "coverage",
        "label_quality",
        "drift",
        "fallbacks",
        "samples",
    }
    assert {alert.code for alert in evaluate_alerts(report)} == {
        "eta_accuracy_degraded",
        "eta_calibration_degraded",
        "eta_feature_drift",
        "eta_freshness_failure",
        "eta_fallback_spike",
    }


@pytest.mark.asyncio
async def test_shadow_evaluation_scores_delayed_labels_and_exports_no_sensitive_data():
    class FixedCandidate:
        async def predict(self, eta_request):
            from pipeline.eta import PredictionCandidate

            return PredictionCandidate(
                predicted_at=eta_request.requested_at + timedelta(seconds=300),
                observed_at=eta_request.latest_observation.observed_at,
                interval_lower_seconds=250,
                interval_upper_seconds=350,
                model_version="eta-shadow-v1",
            )

    evaluator = ShadowEvaluator(FixedCandidate())
    await evaluator.observe("anonymous-prediction", request())
    evaluator.label("anonymous-prediction", 320, "high")
    exported = evaluator.analytics_export()

    assert exported["samples"] == {"total": 1, "labelled": 1}
    assert exported["accuracy"]["mae_seconds"] == 20
    serialized = json.dumps(exported)
    for forbidden in (
        "vehicle_id",
        "vehicle-private",
        "latitude",
        "longitude",
        "13.75",
        "100.5",
    ):
        assert forbidden not in serialized


def test_atomic_promotion_cohort_disable_and_rollback_are_audited(
    tmp_path, monkeypatch
):
    import pipeline.eta.operations as operations

    artifacts = {
        "v1": replace(loaded_artifact(), model_version="eta-v1"),
        "v2": replace(loaded_artifact(), model_version="eta-v2"),
    }
    offline = {
        "promotion_eligible": True,
        "cohorts": [
            {
                "dimension": "aggregate",
                "candidate": {
                    "mae_seconds": 20.0,
                    "interval_coverage": 0.8,
                },
            }
        ],
    }
    shadow = {
        "accuracy": {"mae_seconds": 20.0},
        "calibration": {"interval_coverage": 0.8},
    }
    for version in artifacts:
        path = tmp_path / version
        path.mkdir()
        (path / "evaluation.json").write_text(json.dumps(offline))

    monkeypatch.setattr(
        operations,
        "verify_registry_artifact",
        lambda path: {"status": "candidate"},
    )
    monkeypatch.setattr(
        operations,
        "load_artifact",
        lambda path, accepted_statuses: artifacts[path.name],
    )

    controller = ReleaseController(tmp_path / "release-state.json")
    controller.promote(tmp_path / "v1", actor="release-bot", reason="approved", shadow_report=shadow)
    controller.promote(tmp_path / "v2", actor="release-bot", reason="approved", shadow_report=shadow)
    assert controller.active_version == "eta-v2"

    controller.set_eligibility(
        CohortEligibility(enabled=False),
        actor="on-call",
        reason="disable affected cohort",
    )
    fallback = __import__("asyncio").run(
        DeterministicETAPredictor(model=controller).predict(request())
    )
    assert fallback.source.value == "scheduled"
    assert "model_disabled" in fallback.fallback_reason

    controller.rollback(actor="on-call", reason="synthetic degradation")
    assert controller.active_version == "eta-v1"
    state = json.loads((tmp_path / "release-state.json").read_text())
    assert [event["action"] for event in state["audit"]] == [
        "promote",
        "promote",
        "cohort_update",
        "rollback",
    ]


class FakeCursor:
    def __init__(self):
        self.calls = []
        self.rowcount = 1

    async def __aenter__(self):
        return self

    async def __aexit__(self, *args):
        return None

    async def execute(self, statement, params):
        self.calls.append((statement, params))


class FakeConnection:
    def __init__(self):
        self.db_cursor = FakeCursor()
        self.committed = False

    def cursor(self):
        return self.db_cursor

    async def commit(self):
        self.committed = True


@pytest.mark.asyncio
async def test_configurable_retention_deletes_each_bounded_target():
    connection = FakeConnection()
    result = await run_retention(
        connection,
        now=NOW,
        policy=RetentionPolicy(
            raw_observations_days=7,
            predictions_days=30,
            labels_days=90,
            quarantine_days=3,
        ),
    )

    assert connection.committed
    assert set(result) == {
        "eta_observation_matches",
        "eta_predictions",
        "eta_prediction_scores",
        "eta_observed_arrivals",
        "eta_observation_quarantine",
    }
    assert connection.db_cursor.calls[0][1] == (NOW - timedelta(days=7),)
    assert connection.db_cursor.calls[-1][1] == (NOW - timedelta(days=3),)


def test_retention_rejects_unbounded_zero_day_policy():
    with pytest.raises(ValueError, match="at least one day"):
        RetentionPolicy(raw_observations_days=0)
