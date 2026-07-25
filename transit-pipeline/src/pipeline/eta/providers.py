from datetime import timedelta

from .contracts import ETARequest, HistoricalCandidate, PredictionCandidate


class DatabaseOperatorProvider:
    """Adapts legacy BAR-4 operator estimates without changing their schema."""

    def __init__(self, database):
        self.database = database

    async def predict(self, request: ETARequest) -> PredictionCandidate | None:
        route_filter = "AND route_id = %s" if request.route_id else ""
        parameters = (
            (request.operator, request.target_stop_id, request.route_id)
            if request.route_id
            else (request.operator, request.target_stop_id)
        )
        async with self.database.conn.cursor() as cursor:
            await cursor.execute(
                f"""
                SELECT arrival_seconds, recorded_at
                FROM arrival_estimates
                WHERE operator = %s AND stop_id = %s {route_filter}
                ORDER BY recorded_at DESC
                LIMIT 1
                """,
                parameters,
            )
            row = await cursor.fetchone()
        if row is None:
            return None
        return PredictionCandidate(
            predicted_at=row["recorded_at"] + timedelta(
                seconds=row["arrival_seconds"]
            ),
            observed_at=row["recorded_at"],
        )


class DatabaseHistoricalProvider:
    """Reads the deterministic route/time-bucket baseline."""

    def __init__(self, database):
        self.database = database

    async def predict(self, request: ETARequest) -> HistoricalCandidate | None:
        if request.route_id is None:
            return None
        service_day_type = (
            "weekend" if request.requested_at.weekday() >= 5 else "weekday"
        )
        time_bucket = request.requested_at.hour
        async with self.database.conn.cursor() as cursor:
            await cursor.execute(
                """
                SELECT travel_seconds, sample_count, computed_at
                FROM eta_historical_baselines
                WHERE operator = %s
                  AND mode = %s
                  AND route_id = %s
                  AND stop_id = %s
                  AND direction = %s
                  AND service_day_type = %s
                  AND time_bucket = %s
                LIMIT 1
                """,
                (
                    request.operator,
                    request.mode.value,
                    request.route_id,
                    request.target_stop_id,
                    request.direction or "",
                    service_day_type,
                    time_bucket,
                ),
            )
            row = await cursor.fetchone()
        if row is None:
            return None
        return HistoricalCandidate(
            travel_seconds=row["travel_seconds"],
            sample_count=row["sample_count"],
            computed_at=row["computed_at"],
        )
