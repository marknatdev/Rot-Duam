import asyncio
import logging

import uvicorn
from fastapi import FastAPI, Response
from fastapi.responses import ORJSONResponse, PlainTextResponse

from .api import HealthAPI
from .config.settings import settings
from .storage import Database, RedisCache

logger = logging.getLogger(__name__)


def create_app(db: Database, cache: RedisCache) -> FastAPI:
    api = HealthAPI(db, cache)

    app = FastAPI(title="Rot Duam Transit Pipeline", version="0.1.0")

    @app.get("/healthz")
    async def healthz():
        return ORJSONResponse(await api.health_check())

    @app.get("/health/operators")
    async def operator_health():
        return ORJSONResponse(await api.operator_health())

    @app.get("/gtfs-rt/vehicles", response_class=Response)
    async def gtfs_rt_vehicles():
        data = await api.serve_gtfs_rt_vehicles()
        if not data:
            return PlainTextResponse("", status_code=503)
        return Response(content=data, media_type="application/x-protobuf")

    @app.get("/gtfs-rt/trip-updates", response_class=Response)
    async def gtfs_rt_trip_updates():
        data = await api.serve_gtfs_rt_trip_updates()
        if not data:
            return PlainTextResponse("", status_code=503)
        return Response(content=data, media_type="application/x-protobuf")

    return app


async def start_server(db: Database, cache: RedisCache):
    app = create_app(db, cache)
    config = uvicorn.Config(
        app,
        host=settings.api_host,
        port=settings.api_port,
        log_level=settings.log_level.lower(),
    )
    server = uvicorn.Server(config)
    asyncio.create_task(server.serve())
    logger.info(f"Health API listening on {settings.api_host}:{settings.api_port}")
