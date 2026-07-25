import logging
from datetime import timedelta
from typing import Protocol

from .contracts import (
    DataStatus,
    ETARequest,
    ETAResult,
    ETASource,
    HistoricalCandidate,
    Mode,
    PredictionCandidate,
    SourceHealth,
)

logger = logging.getLogger(__name__)

FRESHNESS_SECONDS = {
    Mode.rail: 90,
    Mode.metro: 90,
    Mode.monorail: 90,
    Mode.bus: 120,
    Mode.ferry: 120,
    Mode.boat: 120,
    Mode.van: 120,
    Mode.unknown: 120,
}


class PredictionProvider(Protocol):
    async def predict(self, request: ETARequest) -> PredictionCandidate | None: ...


class HistoricalProvider(Protocol):
    async def predict(self, request: ETARequest) -> HistoricalCandidate | None: ...


class PredictionUnavailable(RuntimeError):
    """Expected, privacy-safe reason for selecting the next fallback."""

    def __init__(self, reason: str):
        self.reason = reason
        super().__init__(reason)


class DeterministicETAPredictor:
    """Select the first valid operator/model/historical/scheduled ETA.

    Dependency failures are converted to stable reason codes. Log fields are
    deliberately limited to source and mode; request IDs, vehicle IDs and
    coordinates must not become metric dimensions or log attributes here.
    """

    def __init__(
        self,
        operator: PredictionProvider | None = None,
        model: PredictionProvider | None = None,
        historical: HistoricalProvider | None = None,
    ):
        self.operator = operator
        self.model = model
        self.historical = historical

    async def predict(self, request: ETARequest) -> ETAResult:
        reasons: list[str] = []
        operator = None
        if request.source_health in (SourceHealth.degraded, SourceHealth.unavailable):
            reasons.append("operator_source_unhealthy")
        else:
            operator = await self._candidate(
                "operator", self.operator, request, reasons
            )
        if operator is not None:
            age = (request.requested_at - operator.observed_at).total_seconds()
            freshness = FRESHNESS_SECONDS[request.mode]
            if 0 <= age <= freshness:
                return self._prediction_result(
                    request, operator, ETASource.operator, DataStatus.live, reasons
                )
            reasons.append("operator_stale" if age > freshness else "operator_future")

        model = await self._candidate("model", self.model, request, reasons)
        if model is not None:
            age = (request.requested_at - model.observed_at).total_seconds()
            freshness = FRESHNESS_SECONDS[request.mode]
            if 0 <= age <= freshness:
                return self._prediction_result(
                    request, model, ETASource.model, DataStatus.estimated, reasons
                )
            reasons.append("model_stale" if age > freshness else "model_future")

        historical = await self._historical(request, reasons)
        if historical is not None:
            predicted_at = request.requested_at + timedelta(
                seconds=historical.travel_seconds
            )
            stale_after = request.requested_at + timedelta(
                seconds=FRESHNESS_SECONDS[request.mode]
            )
            return ETAResult(
                predicted_at=predicted_at,
                scheduled_at=(
                    request.scheduled.scheduled_at if request.scheduled else None
                ),
                prediction_seconds=historical.travel_seconds,
                source=ETASource.historical,
                data_status=DataStatus.estimated,
                observed_at=historical.computed_at,
                generated_at=request.requested_at,
                stale_after=stale_after,
                fallback_reason=self._reason(reasons),
            )

        if request.scheduled is not None:
            schedule = request.scheduled
            generated_at = schedule.feed_generated_at or request.requested_at
            stale_after = schedule.stale_after or (
                schedule.scheduled_at + timedelta(days=1)
            )
            seconds = max(
                0, int((schedule.scheduled_at - request.requested_at).total_seconds())
            )
            return ETAResult(
                predicted_at=None,
                scheduled_at=schedule.scheduled_at,
                prediction_seconds=seconds,
                source=ETASource.scheduled,
                data_status=(
                    DataStatus.scheduled
                    if request.requested_at < stale_after
                    else DataStatus.stale
                ),
                observed_at=None,
                generated_at=generated_at,
                stale_after=stale_after,
                fallback_reason=self._reason(reasons),
            )

        return ETAResult(
            predicted_at=None,
            scheduled_at=None,
            prediction_seconds=None,
            source=ETASource.unavailable,
            data_status=DataStatus.unavailable,
            observed_at=None,
            generated_at=request.requested_at,
            stale_after=request.requested_at,
            fallback_reason=self._reason(reasons + ["schedule_unavailable"]),
        )

    async def _candidate(self, name, provider, request, reasons):
        if provider is None:
            reasons.append(f"{name}_unavailable")
            return None
        try:
            candidate = await provider.predict(request)
        except PredictionUnavailable as exc:
            reasons.append(exc.reason)
            return None
        except Exception:
            logger.warning(
                "ETA dependency failed",
                extra={"eta_source": name, "mode": request.mode.value},
            )
            reasons.append(f"{name}_error")
            return None
        if candidate is None:
            reasons.append(f"{name}_unavailable")
        return candidate

    async def _historical(self, request, reasons):
        if self.historical is None:
            reasons.append("historical_unavailable")
            return None
        try:
            candidate = await self.historical.predict(request)
        except Exception:
            logger.warning(
                "ETA dependency failed",
                extra={"eta_source": "historical", "mode": request.mode.value},
            )
            reasons.append("historical_error")
            return None
        if candidate is None:
            reasons.append("historical_unavailable")
        return candidate

    @staticmethod
    def _prediction_result(request, candidate, source, status, reasons):
        freshness = FRESHNESS_SECONDS[request.mode]
        return ETAResult(
            predicted_at=candidate.predicted_at,
            scheduled_at=request.scheduled.scheduled_at if request.scheduled else None,
            prediction_seconds=max(
                0, int((candidate.predicted_at - request.requested_at).total_seconds())
            ),
            interval_lower_seconds=candidate.interval_lower_seconds,
            interval_upper_seconds=candidate.interval_upper_seconds,
            source=source,
            data_status=status,
            observed_at=candidate.observed_at,
            generated_at=request.requested_at,
            stale_after=candidate.observed_at + timedelta(seconds=freshness),
            confidence=candidate.confidence,
            model_version=candidate.model_version,
            fallback_reason=DeterministicETAPredictor._reason(reasons),
        )

    @staticmethod
    def _reason(reasons):
        return ",".join(reasons) if reasons else None
