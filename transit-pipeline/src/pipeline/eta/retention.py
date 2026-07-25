"""Configurable, retry-safe deletion of ETA operational data."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta


@dataclass(frozen=True)
class RetentionPolicy:
    raw_observations_days: int = 30
    predictions_days: int = 90
    labels_days: int = 365
    quarantine_days: int = 30

    def __post_init__(self):
        if min(
            self.raw_observations_days,
            self.predictions_days,
            self.labels_days,
            self.quarantine_days,
        ) < 1:
            raise ValueError("retention periods must be at least one day")


RETENTION_TARGETS = (
    ("eta_observation_matches", "created_at", "raw_observations_days"),
    ("eta_predictions", "created_at", "predictions_days"),
    ("eta_prediction_scores", "scored_at", "labels_days"),
    ("eta_observed_arrivals", "created_at", "labels_days"),
    ("eta_observation_quarantine", "created_at", "quarantine_days"),
)


async def run_retention(conn, *, now: datetime, policy: RetentionPolicy) -> dict[str, int]:
    """Delete bounded table targets; aggregation contains counts only."""

    deleted: dict[str, int] = {}
    async with conn.cursor() as cursor:
        for table, timestamp_column, policy_field in RETENTION_TARGETS:
            cutoff = now - timedelta(days=getattr(policy, policy_field))
            await cursor.execute(
                f"DELETE FROM {table} WHERE {timestamp_column} < %s",
                (cutoff,),
            )
            deleted[table] = max(0, cursor.rowcount)
    await conn.commit()
    return deleted
