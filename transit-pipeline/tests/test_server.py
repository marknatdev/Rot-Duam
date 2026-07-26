from unittest.mock import AsyncMock, MagicMock, patch

import pytest
import httpx
from fastapi.testclient import TestClient

from pipeline.api_server import app, db, cache


@pytest.fixture(autouse=True)
def reset_globals():
    import pipeline.api_server as srv
    srv.db = None
    srv.cache = None
    from pipeline.eta import DeterministicETAPredictor
    srv.eta_predictor = DeterministicETAPredictor()


def _setup_db():
    mock_db = MagicMock()
    mock_db.conn = MagicMock()
    cursor = AsyncMock()
    cursor.__aenter__.return_value = cursor
    cursor.__aexit__.return_value = None
    mock_db.conn.cursor.return_value.__aenter__.return_value = cursor
    mock_db.conn.cursor.return_value.__aexit__.return_value = None
    return mock_db, cursor


def _setup_cache():
    mock_redis = MagicMock()
    mock_redis.client = AsyncMock()
    mock_redis.client.ping.return_value = True
    return mock_redis


def test_health_degraded_when_uninitialized():
    client = TestClient(app)
    response = client.get("/health")
    assert response.status_code == 503


def test_health_ok():
    mock_db, _ = _setup_db()
    mock_redis = _setup_cache()

    import pipeline.api_server as srv
    srv.db = mock_db
    srv.cache = mock_redis

    client = TestClient(app)
    response = client.get("/health")
    assert response.status_code == 200
    data = response.json()
    assert data["status"] in ("ok", "degraded")


@pytest.mark.asyncio
async def test_pilot_allows_local_web_origin():
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        response = await client.options(
            "/api/v1/places?q=Siam",
            headers={
                "Origin": "http://localhost:4173",
                "Access-Control-Request-Method": "GET",
            },
        )
    assert response.status_code == 200
    assert response.headers["access-control-allow-origin"] == "http://localhost:4173"


def test_operators_endpoint():
    mock_db, cursor = _setup_db()
    cursor.fetchall.return_value = [
        {"operator": "bts"},
        {"operator": "bmta"},
    ]

    import pipeline.api_server as srv
    srv.db = mock_db

    client = TestClient(app)
    response = client.get("/api/v1/operators")
    assert response.status_code == 200
    data = response.json()
    assert "operators" in data
    assert "bts" in data["operators"]


def test_routes_endpoint():
    mock_db, cursor = _setup_db()
    cursor.fetchall.return_value = [
        {"route_id": "S1", "operator": "bts", "short_name": "Sukhumvit", "route_type": 1},
        {"route_id": "R1", "operator": "bmta", "short_name": "8", "route_type": 3},
    ]

    import pipeline.api_server as srv
    srv.db = mock_db

    client = TestClient(app)
    response = client.get("/api/v1/routes")
    assert response.status_code == 200
    data = response.json()
    assert len(data["routes"]) == 2


def test_routes_endpoint_filtered():
    mock_db, cursor = _setup_db()
    cursor.fetchall.return_value = [
        {"route_id": "S1", "operator": "bts", "short_name": "Sukhumvit", "route_type": 1},
    ]

    import pipeline.api_server as srv
    srv.db = mock_db

    client = TestClient(app)
    response = client.get("/api/v1/routes?operator_id=bts")
    assert response.status_code == 200
    data = response.json()
    assert len(data["routes"]) == 1
    assert data["routes"][0]["operator"] == "bts"


def test_stops_endpoint():
    mock_db, cursor = _setup_db()
    cursor.fetchall.return_value = [
        {"stop_id": "E1", "name_th": "ชิดลม", "name_en": "Chit Lom", "lat": 13.742, "lng": 100.538},
    ]

    import pipeline.api_server as srv
    srv.db = mock_db

    client = TestClient(app)
    response = client.get("/api/v1/stops")
    assert response.status_code == 200
    data = response.json()
    assert len(data["stops"]) == 1
    assert data["stops"][0]["stop_id"] == "E1"


@pytest.mark.asyncio
async def test_pilot_place_search_supports_thai_and_english():
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        english = await client.get("/api/v1/places?q=Siam")
        thai = await client.get("/api/v1/places?q=สยาม")

    assert english.status_code == 200
    assert thai.status_code == 200
    assert english.json()["places"][0]["id"] == "siam"
    assert thai.json()["places"][0]["id"] == "siam"


@pytest.mark.asyncio
async def test_pilot_plan_is_multimodal_and_never_claims_live_data():
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        response = await client.get(
            "/api/v1/plan",
            params={"origin_id": "siam", "destination_id": "icon-siam"},
        )

    assert response.status_code == 200
    journey = response.json()["journeys"][0]
    assert {leg["mode"] for leg in journey["legs"]} == {"rail", "boat"}
    assert journey["eta"]["status"] == "scheduled"
    assert journey["eta"]["confidence"] is None
    assert journey["freshness"]["observed_at"] is None
    assert "live feed is unavailable" in journey["freshness"]["message_en"]


@pytest.mark.asyncio
async def test_pilot_plan_returns_empty_for_unsupported_known_pair():
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        response = await client.get(
            "/api/v1/plan",
            params={"origin_id": "asok", "destination_id": "sanam-pao"},
        )

    assert response.status_code == 200
    assert response.json()["journeys"] == []


@pytest.mark.asyncio
async def test_pilot_plan_rejects_unknown_place():
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        response = await client.get(
            "/api/v1/plan",
            params={"origin_id": "missing", "destination_id": "siam"},
        )

    assert response.status_code == 404


def test_vehicles_endpoint_db_fallback():
    mock_db, cursor = _setup_db()
    cursor.fetchall.return_value = [
        {"operator": "bts", "vehicle_id": "v1", "route_id": "S1", "lat": 13.75, "lng": 100.54},
    ]

    import pipeline.api_server as srv
    srv.db = mock_db
    srv.cache = _setup_cache()
    srv.cache.get_vehicle_positions = AsyncMock(return_value=None)

    client = TestClient(app)
    response = client.get("/api/v1/vehicles")
    assert response.status_code == 200
    data = response.json()
    assert len(data["vehicles"]) == 1
    assert data["source"] == "db"


def test_vehicles_endpoint_cache_hit():
    mock_db, _ = _setup_db()
    mock_cache = _setup_cache()
    mock_cache.get_vehicle_positions = AsyncMock(return_value=[
        {"operator": "bts", "vehicle_id": "v1", "route_id": "S1", "lat": 13.75, "lng": 100.54},
    ])

    import pipeline.api_server as srv
    srv.db = mock_db
    srv.cache = mock_cache

    client = TestClient(app)
    response = client.get("/api/v1/vehicles?operator_id=bts")
    assert response.status_code == 200
    data = response.json()
    assert len(data["vehicles"]) == 1
    assert data["source"] == "cache"


def test_disruptions_endpoint():
    mock_db, cursor = _setup_db()
    cursor.fetchall.return_value = [
        {"operator": "bts", "type": "delay", "severity": "medium",
         "title": "Signal problem", "body": "Delay on Sukhumvit line",
         "route_ids": None, "stop_ids": None, "start_at": None, "end_at": None},
    ]

    import pipeline.api_server as srv
    srv.db = mock_db

    client = TestClient(app)
    response = client.get("/api/v1/disruptions")
    assert response.status_code == 200
    data = response.json()
    assert len(data["disruptions"]) == 1
    assert data["disruptions"][0]["title"] == "Signal problem"


def test_gtfs_rt_vehicles_not_found():
    import pipeline.api_server as srv
    srv.cache = _setup_cache()
    srv.cache.get_all_vehicle_positions = AsyncMock(return_value=None)

    client = TestClient(app)
    response = client.get("/api/v1/gtfs-rt/vehicle-positions")
    assert response.status_code == 404


def test_gtfs_rt_trip_updates_not_found():
    import pipeline.api_server as srv
    srv.cache = _setup_cache()
    srv.cache.get_all_arrival_estimates = AsyncMock(return_value=None)

    client = TestClient(app)
    response = client.get("/api/v1/gtfs-rt/trip-updates")
    assert response.status_code == 404


def test_stop_arrivals_endpoint_cache_hit():
    mock_db, _ = _setup_db()
    mock_cache = _setup_cache()
    mock_cache.get_arrival_estimates = AsyncMock(return_value=[
        {"operator": "bts", "stop_id": "chit-lom", "route_id": "S1", "arrival_seconds": 180},
    ])

    import pipeline.api_server as srv
    srv.db = mock_db
    srv.cache = mock_cache

    client = TestClient(app)
    response = client.get("/api/v1/stops/chit-lom/arrivals")
    assert response.status_code == 200
    data = response.json()
    assert data["source"] == "cache"
    assert len(data["arrivals"]) == 1


@pytest.mark.asyncio
async def test_internal_eta_returns_schedule_when_dependencies_are_absent():
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(
        transport=transport, base_url="http://test"
    ) as client:
        response = await client.post("/internal/v1/eta/predict", json={
            "operator": "srt",
            "mode": "rail",
            "route_id": "red",
            "trip_id": "trip-1",
            "target_stop_id": "bang-sue",
            "requested_at": "2026-07-25T13:20:00+07:00",
            "scheduled": {
                "scheduled_at": "2026-07-25T13:35:00+07:00",
                "feed_generated_at": "2026-07-25T00:05:00+07:00",
                "stale_after": "2026-07-26T00:00:00+07:00"
            }
        })

    assert response.status_code == 200
    data = response.json()
    assert data["source"] == "scheduled"
    assert data["data_status"] == "scheduled"
    assert data["predicted_at"] is None
    assert data["confidence"] is None
