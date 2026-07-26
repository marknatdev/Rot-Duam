import logging
import hashlib
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware

from .config.settings import settings
from .storage import Database, RedisCache
from .normalizers import GTFSRealtimeBuilder
from .models import VehiclePosition, ArrivalEstimate
from .pilot import PLACE_BY_ID, plan_journey, search_places
from .eta import (
    DatabaseHistoricalProvider,
    DatabaseOperatorProvider,
    DeterministicETAPredictor,
    ETARequest,
    ETAResult,
    model_provider_from_settings,
)

logger = logging.getLogger(__name__)

db: Database | None = None
cache: RedisCache | None = None
eta_predictor = DeterministicETAPredictor()


@asynccontextmanager
async def lifespan(app: FastAPI):
    global db, cache, eta_predictor
    db = Database(settings.db_dsn)
    await db.connect()
    cache = RedisCache(settings.redis_dsn)
    await cache.connect()
    eta_predictor = DeterministicETAPredictor(
        operator=DatabaseOperatorProvider(db),
        model=model_provider_from_settings(settings, cache),
        historical=DatabaseHistoricalProvider(db),
    )
    yield
    await cache.close()
    await db.close()


app = FastAPI(title="Rot Duam Transit API", version="0.1.0", lifespan=lifespan)

# The credential-free web pilot is commonly served by a local static server on
# a different port. Keep CORS limited to local development origins; deployed
# environments should put the client and API behind the same origin.
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"https?://(localhost|127\.0\.0\.1)(:\d+)?$",
    allow_methods=["GET"],
    allow_headers=["*"],
)


@app.get("/health")
async def health():
    if not db or not cache:
        raise HTTPException(503, "Not initialized")
    db_ok = False
    try:
        async with db.conn.cursor() as cur:
            await cur.execute("SELECT 1")
            db_ok = True
    except Exception as e:
        logger.warning(f"DB health check failed: {e}")
    redis_ok = False
    try:
        await cache.client.ping()
        redis_ok = True
    except Exception as e:
        logger.warning(f"Redis health check failed: {e}")
    return {
        "status": "ok" if (db_ok and redis_ok) else "degraded",
        "db": db_ok,
        "redis": redis_ok,
    }


@app.get("/api/v1/operators")
async def list_operators():
    async with db.conn.cursor() as cur:
        await cur.execute("""
            SELECT DISTINCT operator FROM transit_routes
            UNION
            SELECT DISTINCT operator FROM transit_stops
            ORDER BY operator
        """)
        rows = await cur.fetchall()
    return {"operators": [r["operator"] for r in rows]}


@app.get("/api/v1/places")
async def find_places(q: str = Query(min_length=2, max_length=80)):
    """Search the credential-free Bangkok core pilot corpus."""

    return {"places": search_places(q)}


@app.get("/api/v1/plan")
async def plan_pilot_journey(
    origin_id: str = Query(),
    destination_id: str = Query(),
):
    """Return a scheduled-only multimodal pilot journey.

    Unknown places are invalid input. Known but unsupported pairs return an
    empty journey list so clients can show an honest unavailable state.
    """

    unknown = [
        place_id
        for place_id in (origin_id, destination_id)
        if place_id not in PLACE_BY_ID
    ]
    if unknown:
        raise HTTPException(404, f"Unknown place: {unknown[0]}")
    if origin_id == destination_id:
        raise HTTPException(422, "Origin and destination must be different")
    return plan_journey(origin_id, destination_id)


@app.get("/api/v1/routes")
async def list_routes(operator_id: str = Query(None)):
    if operator_id:
        async with db.conn.cursor() as cur:
            await cur.execute(
                "SELECT * FROM transit_routes WHERE operator = %s ORDER BY short_name",
                (operator_id,),
            )
            rows = await cur.fetchall()
    else:
        async with db.conn.cursor() as cur:
            await cur.execute("SELECT * FROM transit_routes ORDER BY operator, short_name")
            rows = await cur.fetchall()
    return {"routes": [dict(r) for r in rows]}


@app.get("/api/v1/stops")
async def list_stops(route_id: str = Query(None), lat: float = Query(None), lon: float = Query(None), radius: float = Query(1000)):
    if route_id:
        async with db.conn.cursor() as cur:
            await cur.execute("""
                SELECT DISTINCT s.*
                FROM transit_stops s
                JOIN gtfs_stop_times st ON s.stop_id = st.stop_id
                JOIN gtfs_trips t ON st.trip_id = t.trip_id
                WHERE t.route_id = %s
                ORDER BY s.name_th
            """, (route_id,))
            rows = await cur.fetchall()
    elif lat is not None and lon is not None:
        async with db.conn.cursor() as cur:
            await cur.execute("""
                SELECT *, (
                    6371 * acos(cos(radians(%s)) * cos(radians(lat))
                    * cos(radians(lng) - radians(%s)) + sin(radians(%s))
                    * sin(radians(lat)))
                ) AS distance_km
                FROM transit_stops
                WHERE (
                    6371 * acos(cos(radians(%s)) * cos(radians(lat))
                    * cos(radians(lng) - radians(%s)) + sin(radians(%s))
                    * sin(radians(lat)))
                ) < (%s / 1000.0)
                ORDER BY distance_km
            """, (lat, lon, lat, lat, lon, lat, radius))
            rows = await cur.fetchall()
    else:
        async with db.conn.cursor() as cur:
            await cur.execute("SELECT * FROM transit_stops ORDER BY name_th LIMIT 500")
            rows = await cur.fetchall()
    return {"stops": [dict(r) for r in rows]}


@app.get("/api/v1/stops/{stop_id}/arrivals")
async def stop_arrivals(stop_id: str):
    cached = await cache.get_arrival_estimates(stop_id)
    if cached is not None:
        return {"arrivals": cached, "source": "cache"}
    async with db.conn.cursor() as cur:
        await cur.execute("""
            SELECT operator, stop_id, route_id, vehicle_id, arrival_seconds, direction, recorded_at
            FROM arrival_estimates
            WHERE stop_id = %s
            ORDER BY recorded_at DESC
            LIMIT 20
        """, (stop_id,))
        rows = await cur.fetchall()
    return {"arrivals": [dict(r) for r in rows], "source": "db"}


@app.post("/internal/v1/eta/predict", response_model=ETAResult)
async def predict_eta(request: ETARequest):
    """Internal BAR-5 boundary consumed by BAR-7.

    The predictor owns dependency degradation. Persistence is best-effort so a
    valid scheduled result remains available during a database outage.
    """
    prediction = await eta_predictor.predict(request)
    if db is not None:
        identity = "|".join(
            (
                request.request_id or "",
                request.operator,
                request.route_id or "",
                request.trip_id or "",
                request.target_stop_id,
                request.requested_at.isoformat(),
            )
        )
        prediction_key = hashlib.sha256(identity.encode("utf-8")).hexdigest()
        try:
            await db.save_eta_prediction(prediction_key, request, prediction)
        except Exception:
            logger.warning(
                "ETA persistence failed",
                extra={
                    "eta_source": prediction.source.value,
                    "mode": request.mode.value,
                },
            )
    return prediction


@app.get("/api/v1/vehicles")
async def list_vehicles(operator_id: str = Query(None), route_id: str = Query(None)):
    if operator_id:
        cached = await cache.get_vehicle_positions(operator_id)
        if cached is not None:
            return {"vehicles": cached, "source": "cache"}
    conditions = []
    params = []
    if operator_id:
        conditions.append("operator = %s")
        params.append(operator_id)
    if route_id:
        conditions.append("route_id = %s")
        params.append(route_id)
    where_clause = " AND ".join(conditions) if conditions else "TRUE"
    async with db.conn.cursor() as cur:
        await cur.execute(f"""
            SELECT DISTINCT ON (vehicle_id) *
            FROM vehicle_positions
            WHERE {where_clause}
            ORDER BY vehicle_id, recorded_at DESC
            LIMIT 200
        """, params)
        rows = await cur.fetchall()
    return {"vehicles": [dict(r) for r in rows], "source": "db"}


@app.get("/api/v1/disruptions")
async def list_disruptions():
    async with db.conn.cursor() as cur:
        await cur.execute("""
            SELECT operator, route_ids, stop_ids, type, severity, title, body, start_at, end_at
            FROM disruptions
            WHERE end_at IS NULL OR end_at > NOW()
            ORDER BY start_at DESC
        """)
        rows = await cur.fetchall()
    return {"disruptions": [dict(r) for r in rows]}


@app.get("/api/v1/gtfs-rt/vehicle-positions")
async def gtfs_rt_vehicles():
    raw = await cache.get_all_vehicle_positions()
    if not raw:
        raise HTTPException(404, "No vehicle positions cached")
    vehicles = [VehiclePosition(**v) for v in raw]
    return GTFSRealtimeBuilder.build_vehicle_positions(vehicles)


@app.get("/api/v1/gtfs-rt/trip-updates")
async def gtfs_rt_trip_updates():
    raw = await cache.get_all_arrival_estimates()
    if not raw:
        raise HTTPException(404, "No arrival estimates cached")
    estimates = [ArrivalEstimate(**e) for e in raw]
    return GTFSRealtimeBuilder.build_trip_updates(estimates)
