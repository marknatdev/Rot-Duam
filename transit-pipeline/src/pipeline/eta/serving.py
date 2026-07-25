"""Validated, cutoff-safe online inference for BAR-5 ETA artifacts."""

from __future__ import annotations

import hashlib
import json
import logging
from dataclasses import dataclass
from datetime import timedelta
from pathlib import Path
from types import SimpleNamespace
from typing import Iterable

from .contracts import (
    FEATURE_SCHEMA_VERSION,
    ETARequest,
    Mode,
    PredictionCandidate,
    SourceHealth,
)
from .predictor import FRESHNESS_SECONDS, PredictionUnavailable
from .training import (
    BoostedTreeModel,
    CandidateArtifact,
    FeatureEncoder,
    Stump,
    verify_registry_artifact,
)

logger = logging.getLogger(__name__)


class ArtifactLoadError(ValueError):
    pass


@dataclass(frozen=True)
class LoadedArtifact:
    model_version: str
    feature_schema_version: str
    candidate: CandidateArtifact


def _tree(payload: dict) -> BoostedTreeModel:
    return BoostedTreeModel(
        quantile=float(payload["quantile"]),
        base=float(payload["base"]),
        learning_rate=float(payload["learning_rate"]),
        trees=tuple(Stump(**tree) for tree in payload["trees"]),
    )


def load_artifact(
    path: Path,
    *,
    accepted_statuses: Iterable[str] = ("promoted",),
) -> LoadedArtifact:
    """Validate all checksums and serving compatibility before deserializing."""

    try:
        manifest = verify_registry_artifact(path)
        accepted = frozenset(accepted_statuses)
        if manifest.get("status") not in accepted:
            raise ArtifactLoadError(
                f"artifact status {manifest.get('status')!r} is not serveable"
            )
        if manifest.get("feature_schema_version") != FEATURE_SCHEMA_VERSION:
            raise ArtifactLoadError("unsupported feature schema version")
        payload = json.loads((path / "model.json").read_text())
        encoder_payload = payload["encoder"]
        encoder = FeatureEncoder(
            names=tuple(encoder_payload["names"]),
            medians={
                key: float(value)
                for key, value in encoder_payload["medians"].items()
            },
            categories={
                key: tuple(values)
                for key, values in encoder_payload["categories"].items()
            },
        )
        candidate = CandidateArtifact(
            encoder=encoder,
            point=_tree(payload["point"]),
            lower=_tree(payload["lower"]),
            upper=_tree(payload["upper"]),
            interval_adjustment=float(payload["interval_adjustment"]),
        )
        return LoadedArtifact(
            model_version=manifest["model_version"],
            feature_schema_version=manifest["feature_schema_version"],
            candidate=candidate,
        )
    except ArtifactLoadError:
        raise
    except Exception as exc:
        raise ArtifactLoadError("artifact validation failed") from exc


@dataclass(frozen=True)
class CohortEligibility:
    """Explicit opt-in gates; empty sets mean no restriction for that dimension."""

    enabled: bool = True
    routes: frozenset[str] = frozenset()
    operators: frozenset[str] = frozenset()
    modes: frozenset[str] = frozenset()

    def reason(self, request: ETARequest) -> str | None:
        if not self.enabled:
            return "model_disabled"
        if request.route_id is None:
            return "unknown_route"
        if self.routes and request.route_id not in self.routes:
            return "ineligible_cohort"
        if self.operators and request.operator not in self.operators:
            return "ineligible_cohort"
        if self.modes and request.mode.value not in self.modes:
            return "ineligible_cohort"
        return None


class ArtifactModelProvider:
    def __init__(
        self,
        artifact: LoadedArtifact,
        *,
        eligibility: CohortEligibility = CohortEligibility(),
        cache=None,
    ):
        self.artifact = artifact
        self.eligibility = eligibility
        self.cache = cache

    async def predict(self, request: ETARequest) -> PredictionCandidate | None:
        reason = self.eligibility.reason(request)
        if reason:
            raise PredictionUnavailable(reason)
        observation = request.latest_observation
        if observation is None:
            raise PredictionUnavailable("gps_unavailable")
        age = (request.requested_at - observation.observed_at).total_seconds()
        freshness = FRESHNESS_SECONDS[request.mode]
        if age < 0:
            raise PredictionUnavailable("gps_future")
        if age > freshness:
            raise PredictionUnavailable("stale_gps")
        features = request.online_features
        if features is None:
            raise PredictionUnavailable("feature_unavailable")
        if features.schema_version != self.artifact.feature_schema_version:
            raise PredictionUnavailable("feature_version_mismatch")

        key = self._cache_key(request)
        cached = await self._cache_get(key)
        if cached is not None:
            try:
                candidate = PredictionCandidate.model_validate(cached)
                if request.requested_at <= (
                    candidate.observed_at + timedelta(seconds=freshness)
                ):
                    return candidate
            except Exception:
                pass

        try:
            row = self._feature_row(request)
            point, lower, upper = self.artifact.candidate.predict(row)
        except PredictionUnavailable:
            raise
        except Exception as exc:
            raise PredictionUnavailable("feature_error") from exc
        candidate = PredictionCandidate(
            predicted_at=request.requested_at + timedelta(seconds=point),
            observed_at=observation.observed_at,
            interval_lower_seconds=max(0, round(lower)),
            interval_upper_seconds=max(0, round(upper)),
            model_version=self.artifact.model_version,
        )
        ttl = int(
            (
                candidate.observed_at
                + timedelta(seconds=freshness)
                - request.requested_at
            ).total_seconds()
        )
        await self._cache_set(key, candidate.model_dump(mode="json"), ttl)
        return candidate

    def _feature_row(self, request: ETARequest):
        features = request.online_features
        observation = request.latest_observation
        if features.feature_available_at > request.requested_at:
            raise PredictionUnavailable("feature_future")
        return SimpleNamespace(
            operator=request.operator,
            mode=request.mode.value,
            route_id=request.route_id,
            direction_id=features.direction_id or request.direction or "",
            target_stop_id=request.target_stop_id,
            scheduled_seconds=features.scheduled_seconds,
            remaining_distance_m=features.remaining_distance_m,
            remaining_stops=features.remaining_stops,
            recent_speed_mps=(
                features.recent_speed_mps
                if features.recent_speed_mps is not None
                else observation.speed_mps
            ),
            elapsed_trip_seconds=features.elapsed_trip_seconds,
            schedule_deviation_seconds=features.schedule_deviation_seconds,
            stop_sequence=features.stop_sequence,
            is_transfer_terminal=features.is_transfer_terminal,
            local_hour=features.local_hour,
            service_day_type=features.service_day_type,
            recent_segment_seconds=features.recent_segment_seconds,
            recent_headway_seconds=features.recent_headway_seconds,
            observation_age_seconds=max(
                0, (request.requested_at - observation.observed_at).total_seconds()
            ),
            source_health=features.source_health_score,
            match_confidence=features.match_confidence,
            disruption_active=features.disruption_active,
        )

    def _cache_key(self, request: ETARequest) -> str:
        features = request.online_features
        observation = request.latest_observation
        identity = {
            "model": self.artifact.model_version,
            "vehicle": request.vehicle_id,
            "route": request.route_id,
            "stop": request.target_stop_id,
            "observed_at": observation.observed_at.isoformat(),
            "features": features.model_dump(mode="json"),
        }
        canonical = json.dumps(
            identity, sort_keys=True, separators=(",", ":"), ensure_ascii=True
        )
        return hashlib.sha256(canonical.encode()).hexdigest()

    async def _cache_get(self, key: str):
        if self.cache is None:
            return None
        try:
            return await self.cache.get_eta_prediction(key)
        except Exception:
            logger.warning(
                "ETA cache bypassed",
                extra={"eta_source": "model", "mode": "internal"},
            )
            return None

    async def _cache_set(self, key: str, value: dict, ttl: int):
        if self.cache is None or ttl <= 0:
            return
        try:
            await self.cache.set_eta_prediction(key, value, ttl)
        except Exception:
            logger.warning(
                "ETA cache bypassed",
                extra={"eta_source": "model", "mode": "internal"},
            )


class UnavailableModelProvider:
    """Keeps startup/model-load failures on the deterministic fallback path."""

    def __init__(self, reason: str = "model_unavailable"):
        self.reason = reason

    async def predict(self, request: ETARequest):
        raise PredictionUnavailable(self.reason)


def model_provider_from_settings(settings, cache=None):
    if not settings.eta_model_artifact:
        return UnavailableModelProvider()
    try:
        artifact = load_artifact(
            Path(settings.eta_model_artifact),
            accepted_statuses=(
                status.strip()
                for status in settings.eta_model_statuses.split(",")
                if status.strip()
            ),
        )
        eligibility = CohortEligibility(
            routes=frozenset(filter(None, settings.eta_enabled_routes.split(","))),
            operators=frozenset(
                filter(None, settings.eta_enabled_operators.split(","))
            ),
            modes=frozenset(filter(None, settings.eta_enabled_modes.split(","))),
        )
        return ArtifactModelProvider(
            artifact, eligibility=eligibility, cache=cache
        )
    except ArtifactLoadError:
        logger.warning(
            "ETA model unavailable",
            extra={"eta_source": "model", "mode": Mode.unknown.value},
        )
        return UnavailableModelProvider("model_error")
