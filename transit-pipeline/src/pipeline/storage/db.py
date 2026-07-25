import logging
import psycopg
from psycopg.rows import dict_row

logger = logging.getLogger(__name__)


class Database:
    def __init__(self, dsn: str):
        self.dsn = dsn
        self.conn: psycopg.Connection | None = None

    async def connect(self):
        self.conn = await psycopg.AsyncConnection.connect(self.dsn, row_factory=dict_row)
        logger.info("Connected to PostgreSQL")

    async def close(self):
        if self.conn:
            await self.conn.close()

    async def run_migrations(self):
        async with self.conn.cursor() as cur:
            await cur.execute(SCHEMA_SQL)
        await self.conn.commit()
        logger.info("Schema applied")

    async def save_eta_prediction(self, prediction_key: str, request, prediction):
        """Persist an ETA decision once without coupling callers to the schema."""
        async with self.conn.cursor() as cur:
            await cur.execute(
                """
                INSERT INTO eta_predictions (
                    prediction_key, request_id, operator, mode, route_id, trip_id,
                    stop_id, predicted_at, scheduled_at, prediction_seconds,
                    interval_lower_seconds, interval_upper_seconds, source,
                    data_status, observed_at, generated_at, stale_after,
                    confidence, model_version, fallback_reason
                ) VALUES (
                    %s, %s, %s, %s, %s, %s, %s, %s, %s, %s,
                    %s, %s, %s, %s, %s, %s, %s, %s, %s, %s
                )
                ON CONFLICT (prediction_key) DO NOTHING
                """,
                (
                    prediction_key,
                    request.request_id,
                    request.operator,
                    request.mode.value,
                    request.route_id,
                    request.trip_id,
                    request.target_stop_id,
                    prediction.predicted_at,
                    prediction.scheduled_at,
                    prediction.prediction_seconds,
                    prediction.interval_lower_seconds,
                    prediction.interval_upper_seconds,
                    prediction.source.value,
                    prediction.data_status.value,
                    prediction.observed_at,
                    prediction.generated_at,
                    prediction.stale_after,
                    prediction.confidence,
                    prediction.model_version,
                    prediction.fallback_reason,
                ),
            )
        await self.conn.commit()

    async def save_ground_truth(self, result):
        """Persist a deterministic replay result with retry-safe natural keys."""
        async with self.conn.cursor() as cur:
            for item in result.matched:
                await cur.execute(
                    """
                    INSERT INTO eta_observation_matches (
                        observation_key, source_observation_id, operator, vehicle_id,
                        route_id, trip_id, direction_id, service_date, observed_at,
                        ingested_at, lat, lng, shape_distance_m, progress_m,
                        next_stop_id, next_stop_sequence, match_confidence
                    ) VALUES (
                        %s, %s, %s, %s, %s, %s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s, %s, %s
                    ) ON CONFLICT (observation_key) DO NOTHING
                    """,
                    (
                        item.observation_key, item.observation_id, item.operator,
                        item.vehicle_id, item.route_id, item.trip_id,
                        item.direction_id, item.service_date, item.observed_at,
                        item.ingested_at, item.point.latitude, item.point.longitude,
                        item.shape_distance_m, item.progress_m, item.next_stop_id,
                        item.next_stop_sequence, item.match_confidence,
                    ),
                )
            for item in result.quarantined:
                await cur.execute(
                    """
                    INSERT INTO eta_observation_quarantine (
                        source_observation_id, reason, detail
                    ) VALUES (%s, %s, %s)
                    ON CONFLICT (source_observation_id, reason)
                    DO UPDATE SET detail = EXCLUDED.detail
                    """,
                    (item.observation_id, item.reason.value, item.detail),
                )
            for item in result.arrivals:
                await cur.execute(
                    """
                    INSERT INTO eta_observed_arrivals (
                        arrival_key, operator, vehicle_id, route_id, trip_id,
                        service_date, stop_id, stop_sequence, actual_arrival_at,
                        derivation_method, quality_grade,
                        source_observation_start, source_observation_end
                    ) VALUES (
                        %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s
                    ) ON CONFLICT (arrival_key) DO NOTHING
                    """,
                    (
                        item.arrival_key, item.operator, item.vehicle_id,
                        item.route_id, item.trip_id, item.service_date,
                        item.stop_id, item.stop_sequence, item.arrived_at,
                        item.method, item.quality.value,
                        item.source_observation_start, item.source_observation_end,
                    ),
                )
            for item in result.scores:
                await cur.execute(
                    """
                    INSERT INTO eta_prediction_scores (
                        score_key, prediction_key, arrival_key, actual_arrival_at,
                        signed_error_seconds, absolute_error_seconds,
                        horizon_seconds, label_quality
                    ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
                    ON CONFLICT (score_key) DO NOTHING
                    """,
                    (
                        item.score_key, item.prediction_key, item.arrival_key,
                        item.actual_arrival_at, item.signed_error_seconds,
                        item.absolute_error_seconds, item.horizon_seconds,
                        item.label_quality.value,
                    ),
                )
        await self.conn.commit()


SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS vehicle_positions (
    id BIGSERIAL PRIMARY KEY,
    operator TEXT NOT NULL,
    vehicle_id TEXT NOT NULL,
    route_id TEXT,
    lat DOUBLE PRECISION NOT NULL,
    lng DOUBLE PRECISION NOT NULL,
    bearing DOUBLE PRECISION,
    speed DOUBLE PRECISION,
    occupancy TEXT,
    recorded_at TIMESTAMPTZ NOT NULL,
    ingested_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_vp_operator_time
    ON vehicle_positions (operator, recorded_at DESC);

CREATE TABLE IF NOT EXISTS arrival_estimates (
    id BIGSERIAL PRIMARY KEY,
    operator TEXT NOT NULL,
    stop_id TEXT NOT NULL,
    route_id TEXT NOT NULL,
    vehicle_id TEXT,
    arrival_seconds INT NOT NULL,
    direction TEXT,
    recorded_at TIMESTAMPTZ NOT NULL,
    ingested_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ae_stop_time
    ON arrival_estimates (stop_id, recorded_at DESC);

CREATE TABLE IF NOT EXISTS transit_routes (
    route_id TEXT PRIMARY KEY,
    operator TEXT NOT NULL,
    short_name TEXT NOT NULL,
    long_name TEXT,
    route_type INT NOT NULL,
    color TEXT,
    text_color TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS transit_stops (
    stop_id TEXT PRIMARY KEY,
    operator TEXT NOT NULL,
    name_th TEXT NOT NULL,
    name_en TEXT,
    lat DOUBLE PRECISION NOT NULL,
    lng DOUBLE PRECISION NOT NULL,
    stop_type TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

SELECT PostGIS_RemoveFromCache();
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS timescaledb;

CREATE TABLE IF NOT EXISTS disruptions (
    id BIGSERIAL PRIMARY KEY,
    operator TEXT NOT NULL,
    route_ids TEXT[] DEFAULT '{}',
    stop_ids TEXT[] DEFAULT '{}',
    type TEXT NOT NULL DEFAULT 'unknown',
    severity TEXT NOT NULL DEFAULT 'info',
    title TEXT NOT NULL,
    body TEXT,
    start_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    end_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_disruptions_active
    ON disruptions (end_at);

-- BAR-5 prediction decisions are separate from operator-provided arrival_estimates.
-- prediction_key makes retries safe while leaving the legacy schema untouched.
CREATE TABLE IF NOT EXISTS eta_predictions (
    id BIGSERIAL PRIMARY KEY,
    prediction_key TEXT NOT NULL UNIQUE,
    request_id TEXT,
    operator TEXT NOT NULL,
    mode TEXT NOT NULL,
    route_id TEXT,
    trip_id TEXT,
    stop_id TEXT NOT NULL,
    predicted_at TIMESTAMPTZ,
    scheduled_at TIMESTAMPTZ,
    prediction_seconds INT,
    interval_lower_seconds INT,
    interval_upper_seconds INT,
    source TEXT NOT NULL,
    data_status TEXT NOT NULL,
    observed_at TIMESTAMPTZ,
    generated_at TIMESTAMPTZ NOT NULL,
    stale_after TIMESTAMPTZ NOT NULL,
    confidence DOUBLE PRECISION,
    model_version TEXT,
    fallback_reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (confidence IS NULL OR (confidence >= 0 AND confidence <= 1))
);

CREATE INDEX IF NOT EXISTS idx_eta_predictions_stop_generated
    ON eta_predictions (stop_id, generated_at DESC);

-- GPS-derived matching and labels. Operator arrival_estimates never feed these
-- tables; prediction scores join to independently observed arrivals.
CREATE TABLE IF NOT EXISTS eta_observation_matches (
    id BIGSERIAL PRIMARY KEY,
    observation_key TEXT NOT NULL UNIQUE,
    source_observation_id TEXT NOT NULL,
    operator TEXT NOT NULL,
    vehicle_id TEXT NOT NULL,
    route_id TEXT NOT NULL,
    trip_id TEXT NOT NULL,
    direction_id TEXT NOT NULL,
    service_date DATE NOT NULL,
    observed_at TIMESTAMPTZ NOT NULL,
    ingested_at TIMESTAMPTZ NOT NULL,
    lat DOUBLE PRECISION NOT NULL,
    lng DOUBLE PRECISION NOT NULL,
    shape_distance_m DOUBLE PRECISION NOT NULL,
    progress_m DOUBLE PRECISION NOT NULL,
    next_stop_id TEXT,
    next_stop_sequence INT,
    match_confidence DOUBLE PRECISION NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (match_confidence >= 0 AND match_confidence <= 1)
);

CREATE INDEX IF NOT EXISTS idx_eta_matches_trip_time
    ON eta_observation_matches (trip_id, service_date, observed_at);

CREATE TABLE IF NOT EXISTS eta_observation_quarantine (
    id BIGSERIAL PRIMARY KEY,
    source_observation_id TEXT NOT NULL,
    reason TEXT NOT NULL,
    detail TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (source_observation_id, reason)
);

CREATE TABLE IF NOT EXISTS eta_observed_arrivals (
    id BIGSERIAL PRIMARY KEY,
    arrival_key TEXT NOT NULL UNIQUE,
    operator TEXT NOT NULL,
    vehicle_id TEXT NOT NULL,
    route_id TEXT NOT NULL,
    trip_id TEXT NOT NULL,
    service_date DATE NOT NULL,
    stop_id TEXT NOT NULL,
    stop_sequence INT NOT NULL,
    actual_arrival_at TIMESTAMPTZ NOT NULL,
    derivation_method TEXT NOT NULL,
    quality_grade TEXT NOT NULL,
    source_observation_start TEXT NOT NULL,
    source_observation_end TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (quality_grade IN ('high', 'medium', 'low'))
);

CREATE INDEX IF NOT EXISTS idx_eta_arrivals_stop_time
    ON eta_observed_arrivals (stop_id, actual_arrival_at);

CREATE TABLE IF NOT EXISTS eta_prediction_scores (
    id BIGSERIAL PRIMARY KEY,
    score_key TEXT NOT NULL UNIQUE,
    prediction_key TEXT NOT NULL,
    arrival_key TEXT NOT NULL,
    actual_arrival_at TIMESTAMPTZ NOT NULL,
    signed_error_seconds INT NOT NULL,
    absolute_error_seconds INT NOT NULL,
    horizon_seconds INT NOT NULL,
    label_quality TEXT NOT NULL,
    scored_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (prediction_key, arrival_key)
);

CREATE TABLE IF NOT EXISTS eta_historical_baselines (
    operator TEXT NOT NULL,
    mode TEXT NOT NULL,
    route_id TEXT NOT NULL,
    stop_id TEXT NOT NULL,
    direction TEXT NOT NULL DEFAULT '',
    service_day_type TEXT NOT NULL,
    time_bucket SMALLINT NOT NULL,
    travel_seconds INT NOT NULL,
    sample_count INT NOT NULL,
    computed_at TIMESTAMPTZ NOT NULL,
    PRIMARY KEY (
        operator, mode, route_id, stop_id, direction,
        service_day_type, time_bucket
    )
);

SELECT create_hypertable('vehicle_positions', 'recorded_at',
    if_not_exists => TRUE);
SELECT create_hypertable('arrival_estimates', 'recorded_at',
    if_not_exists => TRUE);
""".replace("SELECT PostGIS_RemoveFromCache();\n", "")
