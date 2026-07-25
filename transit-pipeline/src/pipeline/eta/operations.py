"""Privacy-safe ETA monitoring and atomic model release operations."""

from __future__ import annotations

import json
import math
import os
import statistics
import tempfile
from collections import Counter
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from threading import Lock
from typing import Iterable

from .contracts import ETARequest, ETAResult, ETASource, PredictionCandidate
from .predictor import PredictionUnavailable
from .serving import ArtifactModelProvider, CohortEligibility, load_artifact
from .training import verify_registry_artifact


@dataclass(frozen=True)
class MonitoringSample:
    """A deliberately low-cardinality, de-identified analytics row."""

    prediction_key: str
    occurred_at: datetime
    model_version: str
    mode: str
    source: str
    fallback_reason: str | None
    observation_age_seconds: float | None
    prediction_seconds: int | None
    interval_lower_seconds: int | None = None
    interval_upper_seconds: int | None = None
    actual_seconds: int | None = None
    label_quality: str | None = None
    feature_drift_score: float = 0.0

    @property
    def labelled(self) -> bool:
        return self.actual_seconds is not None and self.prediction_seconds is not None


@dataclass(frozen=True)
class AlertPolicy:
    min_labelled_samples: int = 30
    min_system_samples: int = 30
    max_mae_seconds: float = 300.0
    max_calibration_error: float = 0.10
    max_drift_score: float = 0.20
    max_stale_rate: float = 0.10
    max_fallback_rate: float = 0.20


@dataclass(frozen=True)
class Alert:
    code: str
    value: float
    threshold: float
    sample_count: int


def quality_report(samples: Iterable[MonitoringSample]) -> dict:
    rows = list(samples)
    labelled = [row for row in rows if row.labelled]
    errors = [
        abs(row.prediction_seconds - row.actual_seconds) for row in labelled
    ]
    covered = [
        row
        for row in labelled
        if row.interval_lower_seconds is not None
        and row.interval_upper_seconds is not None
    ]
    coverage = (
        sum(
            row.interval_lower_seconds
            <= row.actual_seconds
            <= row.interval_upper_seconds
            for row in covered
        )
        / len(covered)
        if covered
        else None
    )
    fallbacks = [row for row in rows if row.source != ETASource.model.value]
    stale = [
        row
        for row in rows
        if row.fallback_reason
        and any(
            reason in row.fallback_reason
            for reason in ("stale_gps", "operator_stale", "model_stale")
        )
    ]
    quality = Counter(row.label_quality or "pending" for row in rows)
    return {
        "accuracy": {
            "mae_seconds": statistics.fmean(errors) if errors else None,
            "median_absolute_error_seconds": statistics.median(errors)
            if errors
            else None,
        },
        "calibration": {
            "interval_coverage": coverage,
            "target_coverage": 0.8,
        },
        "coverage": {
            "labelled_rate": len(labelled) / len(rows) if rows else 0.0,
            "interval_sample_count": len(covered),
        },
        "label_quality": dict(sorted(quality.items())),
        "drift": {
            "mean_score": statistics.fmean(
                row.feature_drift_score for row in rows
            )
            if rows
            else 0.0
        },
        "fallbacks": {
            "count": len(fallbacks),
            "rate": len(fallbacks) / len(rows) if rows else 0.0,
            "stale_count": len(stale),
            "stale_rate": len(stale) / len(rows) if rows else 0.0,
        },
        "samples": {"total": len(rows), "labelled": len(labelled)},
    }


def evaluate_alerts(
    report: dict, policy: AlertPolicy = AlertPolicy()
) -> list[Alert]:
    alerts: list[Alert] = []
    labelled = report["samples"]["labelled"]
    total = report["samples"]["total"]
    mae = report["accuracy"]["mae_seconds"]
    coverage = report["calibration"]["interval_coverage"]
    drift = report["drift"]["mean_score"]
    fallback_rate = report["fallbacks"]["rate"]
    stale_rate = report["fallbacks"]["stale_rate"]

    if labelled >= policy.min_labelled_samples:
        if mae is not None and mae > policy.max_mae_seconds:
            alerts.append(Alert("eta_accuracy_degraded", mae, policy.max_mae_seconds, labelled))
        if (
            coverage is not None
            and abs(coverage - 0.8) > policy.max_calibration_error
        ):
            alerts.append(
                Alert(
                    "eta_calibration_degraded",
                    abs(coverage - 0.8),
                    policy.max_calibration_error,
                    labelled,
                )
            )
    if total >= policy.min_system_samples:
        for code, value, threshold in (
            ("eta_feature_drift", drift, policy.max_drift_score),
            ("eta_freshness_failure", stale_rate, policy.max_stale_rate),
            ("eta_fallback_spike", fallback_rate, policy.max_fallback_rate),
        ):
            if value > threshold:
                alerts.append(Alert(code, value, threshold, total))
    return alerts


def reconcile_shadow(online: dict, offline: dict, tolerance_seconds: float = 1.0) -> bool:
    """Require shadow and offline aggregate accuracy/calibration to agree."""

    aggregate = next(
        row for row in offline["cohorts"] if row["dimension"] == "aggregate"
    )["candidate"]
    online_mae = online["accuracy"]["mae_seconds"]
    online_coverage = online["calibration"]["interval_coverage"]
    return (
        online_mae is not None
        and online_coverage is not None
        and math.isclose(
            online_mae,
            aggregate["mae_seconds"],
            abs_tol=tolerance_seconds,
        )
        and math.isclose(
            online_coverage,
            aggregate["interval_coverage"],
            abs_tol=0.01,
        )
    )


class ShadowEvaluator:
    """Scores a candidate without changing the user-visible fallback result."""

    def __init__(self, candidate_provider):
        self.candidate_provider = candidate_provider
        self._pending: dict[str, MonitoringSample] = {}

    async def observe(self, prediction_key: str, request: ETARequest) -> None:
        try:
            candidate = await self.candidate_provider.predict(request)
            source = ETASource.model.value
            reason = None
        except PredictionUnavailable as exc:
            candidate = None
            source = ETASource.scheduled.value
            reason = exc.reason
        observation = request.latest_observation
        self._pending[prediction_key] = MonitoringSample(
            prediction_key=prediction_key,
            occurred_at=request.requested_at,
            model_version=(
                candidate.model_version if candidate is not None else "candidate"
            )
            or "candidate",
            mode=request.mode.value,
            source=source,
            fallback_reason=reason,
            observation_age_seconds=(
                (request.requested_at - observation.observed_at).total_seconds()
                if observation
                else None
            ),
            prediction_seconds=(
                round((candidate.predicted_at - request.requested_at).total_seconds())
                if candidate
                else None
            ),
            interval_lower_seconds=(
                candidate.interval_lower_seconds if candidate else None
            ),
            interval_upper_seconds=(
                candidate.interval_upper_seconds if candidate else None
            ),
        )

    def label(
        self,
        prediction_key: str,
        actual_seconds: int,
        label_quality: str,
    ) -> MonitoringSample:
        pending = self._pending[prediction_key]
        scored = MonitoringSample(
            **{
                **asdict(pending),
                "actual_seconds": actual_seconds,
                "label_quality": label_quality,
            }
        )
        self._pending[prediction_key] = scored
        return scored

    def report(self) -> dict:
        return quality_report(self._pending.values())

    def analytics_export(self) -> dict:
        """Exports aggregates only; raw coordinates and vehicle IDs never enter."""

        return self.report()


@dataclass(frozen=True)
class ReleaseAudit:
    action: str
    actor: str
    occurred_at: str
    model_version: str
    previous_version: str | None
    reason: str


class ReleaseController:
    """Atomic in-process model switching with a durable, append-only audit."""

    def __init__(self, state_path: Path):
        self.state_path = state_path
        self._lock = Lock()
        self._active: ArtifactModelProvider | None = None
        self._previous: ArtifactModelProvider | None = None

    async def predict(self, request: ETARequest) -> PredictionCandidate | None:
        provider = self._active
        if provider is None:
            raise PredictionUnavailable("model_unavailable")
        return await provider.predict(request)

    @property
    def active_version(self) -> str | None:
        return self._active.artifact.model_version if self._active else None

    def promote(
        self,
        artifact_path: Path,
        *,
        actor: str,
        reason: str,
        shadow_report: dict,
        eligibility: CohortEligibility = CohortEligibility(),
    ) -> None:
        manifest = verify_registry_artifact(artifact_path)
        evaluation = json.loads((artifact_path / "evaluation.json").read_text())
        if manifest["status"] != "candidate" or not evaluation.get("promotion_eligible"):
            raise ValueError("candidate is not promotion eligible")
        if not reconcile_shadow(shadow_report, evaluation):
            raise ValueError("shadow evaluation does not reconcile with offline evaluation")
        provider = ArtifactModelProvider(
            load_artifact(artifact_path, accepted_statuses=("candidate",)),
            eligibility=eligibility,
        )
        with self._lock:
            previous = self._active
            self._previous = previous
            self._active = provider
            self._record(
                ReleaseAudit(
                    "promote",
                    actor,
                    datetime.now(timezone.utc).isoformat(),
                    provider.artifact.model_version,
                    previous.artifact.model_version if previous else None,
                    reason,
                )
            )

    def set_eligibility(self, eligibility: CohortEligibility, *, actor: str, reason: str):
        with self._lock:
            if self._active is None:
                raise ValueError("no active model")
            self._active = ArtifactModelProvider(
                self._active.artifact, eligibility=eligibility
            )
            self._record(
                ReleaseAudit(
                    "cohort_update",
                    actor,
                    datetime.now(timezone.utc).isoformat(),
                    self._active.artifact.model_version,
                    self._previous.artifact.model_version if self._previous else None,
                    reason,
                )
            )

    def rollback(self, *, actor: str, reason: str) -> None:
        with self._lock:
            if self._previous is None:
                raise ValueError("no previous model available")
            old = self._active
            self._active, self._previous = self._previous, old
            self._record(
                ReleaseAudit(
                    "rollback",
                    actor,
                    datetime.now(timezone.utc).isoformat(),
                    self._active.artifact.model_version,
                    old.artifact.model_version if old else None,
                    reason,
                )
            )

    def _record(self, event: ReleaseAudit) -> None:
        state = {"audit": []}
        if self.state_path.exists():
            state = json.loads(self.state_path.read_text())
        state["active_version"] = event.model_version
        state["previous_version"] = event.previous_version
        state.setdefault("audit", []).append(asdict(event))
        self.state_path.parent.mkdir(parents=True, exist_ok=True)
        fd, temporary = tempfile.mkstemp(
            dir=self.state_path.parent, prefix=".release-", text=True
        )
        try:
            with os.fdopen(fd, "w") as stream:
                json.dump(state, stream, sort_keys=True, separators=(",", ":"))
                stream.write("\n")
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(temporary, self.state_path)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)
