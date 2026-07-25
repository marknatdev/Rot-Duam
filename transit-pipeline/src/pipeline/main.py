import asyncio
import logging
from datetime import datetime, timezone
from apscheduler.schedulers.asyncio import AsyncIOScheduler

from .config.settings import settings
import uvicorn

from .scrapers import (
    BTSBangkokTransitScraper,
    BMTABusScraper,
    BMTARouteScraper,
    MRTBangkokTransitScraper,
    ViaBusBoatScraper,
    ViaBusVanScraper,
    ThaiSmileBusScraper,
)
from .storage import Database, RedisCache, GTFSImporter
from .models import BMTARoutePayload, BMTABusStopsPayload
from .eta.retention import RetentionPolicy, run_retention

logging.basicConfig(level=getattr(logging, settings.log_level.upper(), logging.INFO))
logger = logging.getLogger("rotduam")


async def persist_vehicle_positions(db, cache, payload, operator):
    if not payload or not payload.vehicles:
        return
    async with db.conn.cursor() as cur:
        for v in payload.vehicles:
            await cur.execute(
                """
                INSERT INTO vehicle_positions
                    (operator, vehicle_id, route_id, lat, lng, bearing, speed, occupancy, recorded_at)
                VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s)
                """,
                (operator, v.vehicle_id, v.route_id, v.lat, v.lng,
                 v.bearing, v.speed, v.occupancy, v.timestamp),
            )
    await db.conn.commit()
    await cache.set_vehicle_positions(
        operator, [v.model_dump() for v in payload.vehicles]
    )


async def persist_arrival_estimates(db, cache, payload, operator):
    if not payload or not payload.estimates:
        return
    async with db.conn.cursor() as cur:
        for e in payload.estimates:
            await cur.execute(
                """
                INSERT INTO arrival_estimates
                    (operator, stop_id, route_id, vehicle_id, arrival_seconds, direction, recorded_at)
                VALUES (%s, %s, %s, %s, %s, %s, %s)
                """,
                (operator, e.stop_id, e.route_id, e.vehicle_id,
                 e.arrival_seconds, e.direction, e.timestamp),
            )
    await db.conn.commit()
    stop_keys = set(e.stop_id for e in payload.estimates)
    for stop_id in stop_keys:
        stop_estimates = [e for e in payload.estimates if e.stop_id == stop_id]
        await cache.set_arrival_estimates(
            stop_id, [e.model_dump() for e in stop_estimates]
        )


async def persist_routes(db, payload):
    if not payload or not payload.routes:
        return
    async with db.conn.cursor() as cur:
        for r in payload.routes:
            await cur.execute(
                """
                INSERT INTO transit_routes (route_id, operator, short_name, long_name, route_type, color, text_color)
                VALUES (%s, %s, %s, %s, %s, %s, %s)
                ON CONFLICT (route_id) DO UPDATE SET
                    short_name = EXCLUDED.short_name,
                    long_name = EXCLUDED.long_name,
                    route_type = EXCLUDED.route_type,
                    color = EXCLUDED.color,
                    text_color = EXCLUDED.text_color,
                    updated_at = NOW()
                """,
                (r.route_id, r.operator, r.short_name, r.long_name,
                 r.route_type, r.color, r.text_color),
            )
    await db.conn.commit()


async def persist_stops(db, payload):
    if not payload or not payload.stops:
        return
    async with db.conn.cursor() as cur:
        for s in payload.stops:
            await cur.execute(
                """
                INSERT INTO transit_stops (stop_id, operator, name_th, name_en, lat, lng, stop_type)
                VALUES (%s, %s, %s, %s, %s, %s, %s)
                ON CONFLICT (stop_id) DO UPDATE SET
                    name_th = EXCLUDED.name_th,
                    name_en = EXCLUDED.name_en,
                    lat = EXCLUDED.lat,
                    lng = EXCLUDED.lng,
                    stop_type = EXCLUDED.stop_type,
                    updated_at = NOW()
                """,
                (s.stop_id, s.operator, s.name_th, s.name_en, s.lat, s.lng, s.stop_type),
            )
    await db.conn.commit()


async def run_scraper(scraper, db, cache, persist_fn, operator):
    result = await scraper.run()
    await cache.set_health(operator, result.success)
    if result.success and result.data:
        payload = result.data
        if hasattr(payload, "vehicles"):
            await persist_vehicle_positions(db, cache, payload, operator)
        elif hasattr(payload, "estimates"):
            await persist_arrival_estimates(db, cache, payload, operator)
        elif hasattr(payload, "routes"):
            await persist_routes(db, payload)
        elif hasattr(payload, "stops"):
            await persist_stops(db, payload)
        count = len(
            payload.vehicles
            if hasattr(payload, "vehicles")
            else payload.estimates
            if hasattr(payload, "estimates")
            else payload.routes
            if hasattr(payload, "routes")
            else payload.stops
            if hasattr(payload, "stops")
            else []
        )
        logger.info(f"{operator}: {count} records")
    else:
        logger.warning(f"{operator}: scrape failed - {result.error}")


async def main():
    logger.info("Rot Duam pipeline starting")

    db = Database(settings.db_dsn)
    await db.connect()
    await db.run_migrations()

    cache = RedisCache(settings.redis_dsn)
    await cache.connect()

    gtfs = GTFSImporter(db, settings.gtfs_static_url, settings.gtfs_data_dir)
    await gtfs.ensure_tables()

    if settings.gtfs_static_url:
        await gtfs.import_from_url()

    bts_scraper = BTSBangkokTransitScraper()
    bmta_vehicles = BMTABusScraper()
    bmta_routes = BMTARouteScraper()
    mrt_scraper = MRTBangkokTransitScraper()
    boat_scraper = ViaBusBoatScraper()
    thai_smile_scraper = ThaiSmileBusScraper()

    van_agencies = [a.strip() for a in settings.via_bus_van_agency_ids.split(",") if a.strip()]
    van_scrapers = [ViaBusVanScraper(agency_id=a) for a in van_agencies]

    scheduler = AsyncIOScheduler()

    async def retain_eta_data():
        deleted = await run_retention(
            db.conn,
            now=datetime.now(timezone.utc),
            policy=RetentionPolicy(
                raw_observations_days=settings.eta_raw_observations_retention_days,
                predictions_days=settings.eta_predictions_retention_days,
                labels_days=settings.eta_labels_retention_days,
                quarantine_days=settings.eta_quarantine_retention_days,
            ),
        )
        logger.info(
            "ETA retention completed",
            extra={"deleted_records": sum(deleted.values())},
        )

    async def scrape_bts():
        await run_scraper(bts_scraper, db, cache, persist_arrival_estimates, "bts")

    async def scrape_bmta_buses():
        await run_scraper(bmta_vehicles, db, cache, persist_vehicle_positions, "bmta")

    async def scrape_bmta_routes():
        await run_scraper(bmta_routes, db, cache, persist_routes, "bmta_routes")

    async def scrape_mrt():
        await run_scraper(mrt_scraper, db, cache, persist_arrival_estimates, "mrt")

    async def scrape_boat():
        await run_scraper(boat_scraper, db, cache, persist_vehicle_positions, "chaophraya_boat")

    async def scrape_thai_smile():
        await run_scraper(thai_smile_scraper, db, cache, persist_vehicle_positions, "thai_smile_bus")

    def make_van_job(scraper, op):
        async def scrape_van():
            await run_scraper(scraper, db, cache, persist_vehicle_positions, op)
        return scrape_van

    for van_scraper in van_scrapers:
        op = f"van_{van_scraper.agency_id}"
        scheduler.add_job(
            make_van_job(van_scraper, op),
            "interval",
            seconds=settings.scrape_interval_van_sec,
            id=f"van_scrape_{van_scraper.agency_id}",
        )

    scheduler.add_job(scrape_bts, "interval", seconds=settings.scrape_interval_bts_sec, id="bts_scrape")
    scheduler.add_job(scrape_bmta_buses, "interval", seconds=settings.scrape_interval_bus_sec, id="bmta_bus_scrape")
    scheduler.add_job(scrape_bmta_routes, "interval", seconds=settings.scrape_interval_bus_routes_sec, id="bmta_route_scrape")
    scheduler.add_job(scrape_mrt, "interval", seconds=settings.scrape_interval_mrt_sec, id="mrt_scrape")
    scheduler.add_job(scrape_boat, "interval", seconds=settings.scrape_interval_boat_sec, id="boat_scrape")
    scheduler.add_job(scrape_thai_smile, "interval", seconds=settings.scrape_interval_bus_sec, id="thai_smile_scrape")
    scheduler.add_job(
        retain_eta_data,
        "interval",
        hours=settings.eta_retention_job_hours,
        id="eta_retention",
        max_instances=1,
        coalesce=True,
    )
    scheduler.start()

    logger.info(f"Health API starting on {settings.api_host}:{settings.api_port}")
    from .api_server import app as api_app
    config = uvicorn.Config(api_app, host=settings.api_host, port=settings.api_port, log_level=settings.log_level.lower())
    server = uvicorn.Server(config)
    asyncio.create_task(server.serve())

    logger.info("Pipeline running. Press Ctrl+C to exit.")
    try:
        while True:
            await asyncio.sleep(1)
    except (KeyboardInterrupt, asyncio.CancelledError):
        pass
    finally:
        scheduler.shutdown()
        await cache.close()
        await db.close()


if __name__ == "__main__":
    asyncio.run(main())
