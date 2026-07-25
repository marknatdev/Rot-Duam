import json
import logging
from datetime import datetime, timezone

import redis.asyncio as aioredis

logger = logging.getLogger(__name__)


class RedisCache:
    def __init__(self, dsn: str):
        self.dsn = dsn
        self.client: aioredis.Redis | None = None

    async def connect(self):
        self.client = await aioredis.from_url(self.dsn, decode_responses=True)
        logger.info("Connected to Redis")

    async def close(self):
        if self.client:
            await self.client.aclose()

    async def set_vehicle_positions(self, operator: str, data: list[dict], ttl: int = 120):
        key = f"vp:{operator}"
        await self.client.set(key, json.dumps(data, default=str), ex=ttl)

    async def get_vehicle_positions(self, operator: str) -> list[dict] | None:
        key = f"vp:{operator}"
        raw = await self.client.get(key)
        if raw is None:
            return None
        return json.loads(raw)

    async def set_arrival_estimates(self, stop_id: str, data: list[dict], ttl: int = 60):
        key = f"arrivals:{stop_id}"
        await self.client.set(key, json.dumps(data, default=str), ex=ttl)

    async def get_arrival_estimates(self, stop_id: str) -> list[dict] | None:
        key = f"arrivals:{stop_id}"
        raw = await self.client.get(key)
        if raw is None:
            return None
        return json.loads(raw)

    async def get_eta_prediction(self, key: str) -> dict | None:
        raw = await self.client.get(f"eta:{key}")
        return json.loads(raw) if raw is not None else None

    async def set_eta_prediction(self, key: str, value: dict, ttl: int) -> None:
        if ttl > 0:
            await self.client.set(
                f"eta:{key}", json.dumps(value, default=str), ex=ttl
            )

    async def set_health(self, operator: str, healthy: bool):
        key = f"health:{operator}"
        await self.client.set(key, json.dumps({
            "healthy": healthy,
            "checked_at": datetime.now(timezone.utc).isoformat(),
        }), ex=300)

    async def get_all_health(self) -> dict:
        keys = await self.client.keys("health:*")
        result = {}
        for key in keys:
            raw = await self.client.get(key)
            if raw:
                op = key.split(":", 1)[1]
                result[op] = json.loads(raw)
        return result

    async def get_all_vehicle_positions(self) -> list[dict]:
        keys = await self.client.keys("vp:*")
        result = []
        for key in keys:
            raw = await self.client.get(key)
            if raw:
                data = json.loads(raw)
                if isinstance(data, list):
                    result.extend(data)
        return result

    async def get_all_arrival_estimates(self) -> list[dict]:
        keys = await self.client.keys("arrivals:*")
        result = []
        for key in keys:
            raw = await self.client.get(key)
            if raw:
                data = json.loads(raw)
                if isinstance(data, list):
                    result.extend(data)
        return result
