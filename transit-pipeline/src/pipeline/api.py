import logging

from .config.settings import settings
from .storage import Database, RedisCache
from .normalizers import GTFSRealtimeBuilder
from .models import VehiclePosition, ArrivalEstimate

logger = logging.getLogger(__name__)

KNOWN_OPERATORS = ["bts", "bmta", "chaophraya_boat", "mrt", "srt"]
VAN_PREFIX = "van_"


class HealthAPI:
    def __init__(self, db: Database, cache: RedisCache):
        self.db = db
        self.cache = cache

    async def health_check(self) -> dict:
        db_ok = False
        try:
            async with self.db.conn.cursor() as cur:
                await cur.execute("SELECT 1")
                db_ok = True
        except Exception as e:
            logger.warning(f"DB health check failed: {e}")

        redis_ok = False
        try:
            await self.cache.client.ping()
            redis_ok = True
        except Exception as e:
            logger.warning(f"Redis health check failed: {e}")

        return {
            "status": "ok" if (db_ok and redis_ok) else "degraded",
            "db": db_ok,
            "redis": redis_ok,
        }

    async def operator_health(self) -> dict:
        return await self.cache.get_all_health()

    async def serve_gtfs_rt_vehicles(self) -> bytes:
        all_vehicles = await self.cache.get_all_vehicle_positions()
        if not all_vehicles:
            return b""
        vehicles = [VehiclePosition(**v) for v in all_vehicles]
        return GTFSRealtimeBuilder.build_vehicle_positions(vehicles)

    async def serve_gtfs_rt_trip_updates(self) -> bytes:
        all_estimates = await self.cache.get_all_arrival_estimates()
        if not all_estimates:
            return b""
        estimates = [ArrivalEstimate(**e) for e in all_estimates]
        return GTFSRealtimeBuilder.build_trip_updates(estimates)
