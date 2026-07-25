from unittest.mock import AsyncMock, MagicMock, patch

import pytest

from pipeline.storage.db import Database, SCHEMA_SQL


@pytest.mark.asyncio
async def test_connect(mock_db):
    pass


@pytest.mark.asyncio
async def test_run_migrations(mock_db):
    db = mock_db
    with patch.object(db, 'run_migrations', new_callable=AsyncMock) as mock_migrate:
        mock_migrate.return_value = None
        await db.run_migrations()

        cursor_ctx = db.conn.cursor.return_value
        cursor = cursor_ctx.__aenter__.return_value
        cursor.execute.return_value = None

        await db.run_migrations()


@pytest.mark.asyncio
async def test_real_migration_runner_can_execute_same_schema_twice(mock_db):
    db = Database("postgresql://unused")
    db.conn = mock_db.conn

    await db.run_migrations()
    await db.run_migrations()

    cursor = mock_db.conn.cursor.return_value.__aenter__.return_value
    assert cursor.execute.await_count == 2
    assert cursor.execute.await_args_list[0].args == (SCHEMA_SQL,)
    assert cursor.execute.await_args_list[1].args == (SCHEMA_SQL,)


def test_schema_sql_contains_required_tables():
    assert "vehicle_positions" in SCHEMA_SQL
    assert "arrival_estimates" in SCHEMA_SQL
    assert "transit_routes" in SCHEMA_SQL
    assert "transit_stops" in SCHEMA_SQL
    assert "disruptions" in SCHEMA_SQL
    assert "eta_predictions" in SCHEMA_SQL
    assert "eta_historical_baselines" in SCHEMA_SQL
    assert "eta_observation_matches" in SCHEMA_SQL
    assert "eta_observation_quarantine" in SCHEMA_SQL
    assert "eta_observed_arrivals" in SCHEMA_SQL
    assert "eta_prediction_scores" in SCHEMA_SQL


def test_eta_schema_is_additive_and_idempotent():
    assert "CREATE TABLE IF NOT EXISTS eta_predictions" in SCHEMA_SQL
    assert "CREATE TABLE IF NOT EXISTS eta_historical_baselines" in SCHEMA_SQL
    assert "CREATE INDEX IF NOT EXISTS idx_eta_predictions" in SCHEMA_SQL
    assert "arrival_key TEXT NOT NULL UNIQUE" in SCHEMA_SQL
    assert "UNIQUE (source_observation_id, reason)" in SCHEMA_SQL


def test_schema_sql_has_postgis():
    assert "postgis" in SCHEMA_SQL.lower()


def test_schema_sql_has_timescaledb():
    assert "timescaledb" in SCHEMA_SQL.lower() or "hypertable" in SCHEMA_SQL.lower()
