from datetime import datetime
from enum import Enum

from pydantic import BaseModel, ConfigDict, Field, model_validator

FEATURE_SCHEMA_VERSION = "eta-features-v1"


class Mode(str, Enum):
    rail = "rail"
    metro = "metro"
    monorail = "monorail"
    bus = "bus"
    ferry = "ferry"
    boat = "boat"
    van = "van"
    unknown = "unknown"

    @classmethod
    def _missing_(cls, value):
        return cls.unknown


class ETASource(str, Enum):
    operator = "operator"
    model = "model"
    historical = "historical"
    scheduled = "scheduled"
    unavailable = "unavailable"

    @classmethod
    def _missing_(cls, value):
        return cls.unavailable


class DataStatus(str, Enum):
    live = "live"
    estimated = "estimated"
    scheduled = "scheduled"
    stale = "stale"
    unavailable = "unavailable"
    unknown = "unknown"

    @classmethod
    def _missing_(cls, value):
        return cls.unknown


class SourceHealth(str, Enum):
    healthy = "healthy"
    degraded = "degraded"
    unavailable = "unavailable"
    unknown = "unknown"

    @classmethod
    def _missing_(cls, value):
        return cls.unknown


class StrictContract(BaseModel):
    model_config = ConfigDict(extra="forbid")


class PredictionCandidate(StrictContract):
    predicted_at: datetime
    observed_at: datetime
    confidence: float | None = Field(default=None, ge=0, le=1)
    interval_lower_seconds: int | None = Field(default=None, ge=0)
    interval_upper_seconds: int | None = Field(default=None, ge=0)
    model_version: str | None = None

    @model_validator(mode="after")
    def validate_timestamps(self):
        if self.predicted_at.tzinfo is None or self.observed_at.tzinfo is None:
            raise ValueError("ETA timestamps must include a timezone")
        if (
            self.interval_lower_seconds is not None
            and self.interval_upper_seconds is not None
            and self.interval_lower_seconds > self.interval_upper_seconds
        ):
            raise ValueError("ETA interval lower bound must not exceed upper bound")
        return self


class HistoricalCandidate(StrictContract):
    travel_seconds: int = Field(ge=0)
    computed_at: datetime
    sample_count: int = Field(ge=1)

    @model_validator(mode="after")
    def validate_timestamp(self):
        if self.computed_at.tzinfo is None:
            raise ValueError("Historical candidate timestamp must include a timezone")
        return self


class ScheduledCandidate(StrictContract):
    scheduled_at: datetime
    feed_generated_at: datetime | None = None
    stale_after: datetime | None = None

    @model_validator(mode="after")
    def validate_timestamps(self):
        values = (self.scheduled_at, self.feed_generated_at, self.stale_after)
        if any(value is not None and value.tzinfo is None for value in values):
            raise ValueError("Schedule timestamps must include a timezone")
        return self


class VehicleObservation(StrictContract):
    observed_at: datetime
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    speed_mps: float | None = Field(default=None, ge=0)
    bearing: float | None = Field(default=None, ge=0, lt=360)

    @model_validator(mode="after")
    def validate_timestamp(self):
        if self.observed_at.tzinfo is None:
            raise ValueError("Observation timestamp must include a timezone")
        return self


class OnlineFeatures(StrictContract):
    """Versioned features captured at prediction time.

    Label or future-arrival fields intentionally do not exist in this contract.
    ``feature_available_at`` makes the prediction-time cutoff independently
    replayable and enforceable.
    """

    schema_version: str = FEATURE_SCHEMA_VERSION
    feature_available_at: datetime
    scheduled_seconds: float = Field(ge=0)
    remaining_distance_m: float = Field(ge=0)
    remaining_stops: int = Field(ge=0)
    elapsed_trip_seconds: float = Field(ge=0)
    stop_sequence: int = Field(ge=0)
    local_hour: int = Field(ge=0, le=23)
    service_day_type: str
    source_health_score: float = Field(ge=0, le=1)
    match_confidence: float = Field(ge=0, le=1)
    recent_speed_mps: float | None = Field(default=None, ge=0)
    schedule_deviation_seconds: float | None = None
    recent_segment_seconds: float | None = Field(default=None, ge=0)
    recent_headway_seconds: float | None = Field(default=None, ge=0)
    direction_id: str = ""
    is_transfer_terminal: bool = False
    disruption_active: bool = False

    @model_validator(mode="after")
    def validate_timestamp(self):
        if self.feature_available_at.tzinfo is None:
            raise ValueError("feature_available_at must include a timezone")
        return self


class ETARequest(StrictContract):
    operator: str
    mode: Mode
    target_stop_id: str
    requested_at: datetime
    route_id: str | None = None
    trip_id: str | None = None
    vehicle_id: str | None = None
    direction: str | None = None
    request_id: str | None = None
    source_health: SourceHealth = SourceHealth.unknown
    latest_observation: VehicleObservation | None = None
    recent_observations: list[VehicleObservation] = Field(
        default_factory=list, max_length=20
    )
    online_features: OnlineFeatures | None = None
    scheduled: ScheduledCandidate | None = None

    @model_validator(mode="after")
    def validate_requested_at(self):
        if self.requested_at.tzinfo is None:
            raise ValueError("requested_at must include a timezone")
        if (
            self.online_features is not None
            and self.online_features.feature_available_at > self.requested_at
        ):
            raise ValueError("online features were unavailable at prediction time")
        return self


class ETAResult(StrictContract):
    predicted_at: datetime | None
    scheduled_at: datetime | None
    prediction_seconds: int | None = Field(default=None, ge=0)
    interval_lower_seconds: int | None = Field(default=None, ge=0)
    interval_upper_seconds: int | None = Field(default=None, ge=0)
    source: ETASource
    data_status: DataStatus
    observed_at: datetime | None
    generated_at: datetime
    stale_after: datetime
    confidence: float | None = Field(default=None, ge=0, le=1)
    model_version: str | None = None
    fallback_reason: str | None = None
