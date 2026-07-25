from datetime import datetime, timedelta, timezone

import pytest
from pydantic import ValidationError

from pipeline.eta import (
    DataStatus,
    DeterministicETAPredictor,
    ETARequest,
    ETASource,
    HistoricalCandidate,
    Mode,
    PredictionCandidate,
    ScheduledCandidate,
    SourceHealth,
)

NOW = datetime(2026, 7, 25, 6, 20, tzinfo=timezone.utc)


class Provider:
    def __init__(self, value=None, error=None):
        self.value = value
        self.error = error

    async def predict(self, request):
        if self.error:
            raise self.error
        return self.value


def request(mode=Mode.bus, scheduled=None):
    return ETARequest(
        operator="operator",
        mode=mode,
        route_id="route",
        trip_id="trip",
        target_stop_id="stop",
        requested_at=NOW,
        scheduled=scheduled,
    )


@pytest.mark.asyncio
async def test_fresh_operator_prediction_wins_and_preserves_metadata():
    candidate = PredictionCandidate(
        predicted_at=NOW + timedelta(minutes=4),
        observed_at=NOW - timedelta(seconds=100),
        confidence=0.82,
    )
    result = await DeterministicETAPredictor(
        operator=Provider(candidate),
        model=Provider(error=RuntimeError("must not run")),
    ).predict(request())

    assert result.source == ETASource.operator
    assert result.data_status == DataStatus.live
    assert result.confidence == 0.82
    assert result.stale_after == candidate.observed_at + timedelta(seconds=120)
    assert result.fallback_reason is None


@pytest.mark.asyncio
async def test_rail_operator_older_than_90_seconds_falls_back_to_historical():
    operator = PredictionCandidate(
        predicted_at=NOW + timedelta(minutes=3),
        observed_at=NOW - timedelta(seconds=91),
    )
    historical = HistoricalCandidate(
        travel_seconds=240,
        computed_at=NOW - timedelta(days=1),
        sample_count=30,
    )
    result = await DeterministicETAPredictor(
        operator=Provider(operator), historical=Provider(historical)
    ).predict(request(mode=Mode.rail))

    assert result.source == ETASource.historical
    assert result.data_status == DataStatus.estimated
    assert result.predicted_at == NOW + timedelta(seconds=240)
    assert "operator_stale" in result.fallback_reason


@pytest.mark.asyncio
async def test_unhealthy_operator_source_is_not_presented_as_live():
    operator = PredictionCandidate(
        predicted_at=NOW + timedelta(minutes=3),
        observed_at=NOW - timedelta(seconds=10),
    )
    eta_request = request(
        scheduled=ScheduledCandidate(scheduled_at=NOW + timedelta(minutes=10))
    ).model_copy(update={"source_health": SourceHealth.unavailable})
    result = await DeterministicETAPredictor(
        operator=Provider(operator)
    ).predict(eta_request)

    assert result.source == ETASource.scheduled
    assert result.data_status == DataStatus.scheduled
    assert "operator_source_unhealthy" in result.fallback_reason


@pytest.mark.asyncio
async def test_dependency_failures_return_valid_schedule_without_model():
    scheduled = ScheduledCandidate(scheduled_at=NOW + timedelta(minutes=10))
    result = await DeterministicETAPredictor(
        operator=Provider(error=ConnectionError("operator unavailable")),
        model=Provider(error=ValueError("corrupt model")),
        historical=Provider(error=TimeoutError("history unavailable")),
    ).predict(request(scheduled=scheduled))

    assert result.source == ETASource.scheduled
    assert result.data_status == DataStatus.scheduled
    assert result.predicted_at is None
    assert result.scheduled_at == scheduled.scheduled_at
    assert result.confidence is None
    assert result.model_version is None
    assert result.fallback_reason == "operator_error,model_error,historical_error"


@pytest.mark.asyncio
async def test_dependency_logs_exclude_vehicle_and_coordinates(caplog):
    eta_request = request()
    eta_request = eta_request.model_copy(update={
        "vehicle_id": "private-vehicle-123",
    })
    await DeterministicETAPredictor(
        operator=Provider(error=RuntimeError("dependency detail"))
    ).predict(eta_request)

    assert "private-vehicle-123" not in caplog.text
    assert "dependency detail" not in caplog.text


@pytest.mark.asyncio
async def test_no_candidates_is_explicitly_unavailable():
    result = await DeterministicETAPredictor().predict(request())
    assert result.source == ETASource.unavailable
    assert result.data_status == DataStatus.unavailable
    assert result.stale_after == NOW


def test_contract_rejects_naive_timestamp_and_accepts_unknown_mode():
    with pytest.raises(ValidationError):
        ETARequest(
            operator="operator",
            mode="bus",
            target_stop_id="stop",
            requested_at=datetime(2026, 7, 25),
        )
    assert ETARequest(
        operator="operator",
        mode="future_mode",
        target_stop_id="stop",
        requested_at=NOW,
    ).mode == Mode.unknown
