import json
from datetime import datetime
from unittest.mock import AsyncMock, MagicMock, patch

import pytest

from pipeline.storage.cache import RedisCache


@pytest.fixture
def cache():
    c = RedisCache("redis://localhost:6379/0")
    c.client = AsyncMock()
    return c


@pytest.mark.asyncio
async def test_set_vehicle_positions(cache):
    data = [{"vehicle_id": "V1", "lat": 13.74, "lng": 100.53}]
    await cache.set_vehicle_positions("bts", data, ttl=120)
    cache.client.set.assert_called_once_with(
        "vp:bts", json.dumps(data, default=str), ex=120
    )


@pytest.mark.asyncio
async def test_get_vehicle_positions(cache):
    expected = [{"vehicle_id": "V1", "lat": 13.74}]
    cache.client.get.return_value = json.dumps(expected)
    result = await cache.get_vehicle_positions("bts")
    assert result == expected
    cache.client.get.assert_called_once_with("vp:bts")


@pytest.mark.asyncio
async def test_get_vehicle_positions_miss(cache):
    cache.client.get.return_value = None
    result = await cache.get_vehicle_positions("bts")
    assert result is None


@pytest.mark.asyncio
async def test_set_arrival_estimates(cache):
    data = [{"stop_id": "E1", "arrival_seconds": 300}]
    await cache.set_arrival_estimates("E1", data, ttl=60)
    cache.client.set.assert_called_once_with(
        "arrivals:E1", json.dumps(data, default=str), ex=60
    )


@pytest.mark.asyncio
async def test_get_arrival_estimates(cache):
    expected = [{"stop_id": "E1", "arrival_seconds": 300}]
    cache.client.get.return_value = json.dumps(expected)
    result = await cache.get_arrival_estimates("E1")
    assert result == expected


@pytest.mark.asyncio
async def test_set_health(cache):
    await cache.set_health("bts", True)
    cache.client.set.assert_called_once()
    key = cache.client.set.call_args[0][0]
    assert key.startswith("health:")


@pytest.mark.asyncio
async def test_get_all_health(cache):
    cache.client.keys.return_value = ["health:bts", "health:bmta"]
    cache.client.get.side_effect = [
        json.dumps({"healthy": True, "checked_at": "2026-01-01T00:00:00"}),
        json.dumps({"healthy": False, "checked_at": "2026-01-01T00:00:00"}),
    ]
    result = await cache.get_all_health()
    assert "bts" in result
    assert result["bts"]["healthy"] is True
    assert result["bmta"]["healthy"] is False
