import logging
import zipfile
import io
import csv
from pathlib import Path

import httpx

logger = logging.getLogger(__name__)

GTFS_TABLES = {
    "agency": """
        CREATE TABLE IF NOT EXISTS gtfs_agency (
            agency_id TEXT PRIMARY KEY,
            agency_name TEXT NOT NULL,
            agency_url TEXT,
            agency_timezone TEXT,
            agency_lang TEXT
        )
    """,
    "routes": """
        CREATE TABLE IF NOT EXISTS gtfs_routes (
            route_id TEXT PRIMARY KEY,
            agency_id TEXT,
            route_short_name TEXT,
            route_long_name TEXT,
            route_type INTEGER,
            route_color TEXT,
            route_text_color TEXT
        )
    """,
    "stops": """
        CREATE TABLE IF NOT EXISTS gtfs_stops (
            stop_id TEXT PRIMARY KEY,
            stop_name TEXT,
            stop_lat DOUBLE PRECISION,
            stop_lon DOUBLE PRECISION,
            location_type INTEGER,
            parent_station TEXT,
            wheelchair_boarding INTEGER
        )
    """,
    "trips": """
        CREATE TABLE IF NOT EXISTS gtfs_trips (
            route_id TEXT,
            service_id TEXT,
            trip_id TEXT PRIMARY KEY,
            trip_headsign TEXT,
            direction_id INTEGER,
            shape_id TEXT,
            wheelchair_accessible INTEGER
        )
    """,
    "stop_times": """
        CREATE TABLE IF NOT EXISTS gtfs_stop_times (
            trip_id TEXT,
            arrival_time TEXT,
            departure_time TEXT,
            stop_id TEXT,
            stop_sequence INTEGER,
            pickup_type INTEGER,
            drop_off_type INTEGER,
            shape_dist_traveled DOUBLE PRECISION
        )
    """,
    "calendar": """
        CREATE TABLE IF NOT EXISTS gtfs_calendar (
            service_id TEXT PRIMARY KEY,
            monday INTEGER, tuesday INTEGER, wednesday INTEGER,
            thursday INTEGER, friday INTEGER, saturday INTEGER, sunday INTEGER,
            start_date TEXT, end_date TEXT
        )
    """,
}

GTFS_ROUTE_TYPE_MAP = {
    0: "tram",
    1: "metro",
    2: "rail",
    3: "bus",
    4: "ferry",
    5: "cable_car",
    6: "gondola",
    7: "funicular",
    11: "trolleybus",
    12: "monorail",
}


class GTFSImporter:
    def __init__(self, db, url: str | None = None, data_dir: str = "/data/gtfs"):
        self.db = db
        self.url = url
        self.data_dir = Path(data_dir)

    async def ensure_tables(self):
        async with self.db.conn.cursor() as cur:
            for table_name, ddl in GTFS_TABLES.items():
                await cur.execute(ddl)
        await self.db.conn.commit()
        logger.info("GTFS static tables ensured")

    async def import_from_url(self, url: str | None = None):
        source = url or self.url
        if not source:
            logger.warning("No GTFS URL configured, skipping import")
            return

        logger.info(f"Downloading GTFS from {source}")
        async with httpx.AsyncClient(timeout=120) as client:
            resp = await client.get(source)
            resp.raise_for_status()

        await self._import_zip(resp.content)
        await self._sync_to_operational_tables()
        logger.info("GTFS import complete")

    async def import_from_file(self, path: str):
        with open(path, "rb") as f:
            await self._import_zip(f.read())
        await self._sync_to_operational_tables()

    async def _import_zip(self, data: bytes):
        with zipfile.ZipFile(io.BytesIO(data)) as zf:
            for table_name in GTFS_TABLES:
                txt_name = f"{table_name}.txt"
                if txt_name in zf.namelist():
                    await self._import_csv(table_name, zf.read(txt_name))
                else:
                    logger.debug(f"{txt_name} not found in GTFS archive, skipping")

    async def _import_csv(self, table_name: str, content: bytes):
        text = content.decode("utf-8-sig")
        reader = csv.DictReader(io.StringIO(text))
        rows = list(reader)
        if not rows:
            return

        columns = list(rows[0].keys())
        placeholders = ", ".join(f"%({c})s" for c in columns)
        column_names = ", ".join(columns)

        insert_sql = f"""
            INSERT INTO gtfs_{table_name} ({column_names})
            VALUES ({placeholders})
            ON CONFLICT DO NOTHING
        """

        async with self.db.conn.cursor() as cur:
            for row in rows:
                try:
                    await cur.execute(insert_sql, row)
                except Exception as e:
                    logger.warning(f"Error inserting {table_name} row: {e}")

        await self.db.conn.commit()
        logger.info(f"Imported {len(rows)} rows into gtfs_{table_name}")

    async def _sync_to_operational_tables(self):
        await self._sync_routes()
        await self._sync_stops()
        logger.info("Synced GTFS data to operational transit tables")

    async def _sync_routes(self):
        async with self.db.conn.cursor() as cur:
            await cur.execute("""
                INSERT INTO transit_routes (route_id, operator, short_name, long_name, route_type, color, text_color, updated_at)
                SELECT
                    r.route_id,
                    COALESCE(a.agency_id, 'unknown'),
                    COALESCE(r.route_short_name, ''),
                    COALESCE(r.route_long_name, r.route_short_name, ''),
                    r.route_type,
                    r.route_color,
                    r.route_text_color,
                    NOW()
                FROM gtfs_routes r
                LEFT JOIN gtfs_agency a ON r.agency_id = a.agency_id
                ON CONFLICT (route_id) DO UPDATE SET
                    operator = EXCLUDED.operator,
                    short_name = EXCLUDED.short_name,
                    long_name = EXCLUDED.long_name,
                    route_type = EXCLUDED.route_type,
                    color = EXCLUDED.color,
                    text_color = EXCLUDED.text_color,
                    updated_at = NOW()
            """)
        await self.db.conn.commit()
        logger.info("Synced transit_routes from GTFS")

    async def _sync_stops(self):
        async with self.db.conn.cursor() as cur:
            await cur.execute("""
                INSERT INTO transit_stops (stop_id, operator, name_th, name_en, lat, lng, stop_type, updated_at)
                SELECT
                    s.stop_id,
                    'namtang',
                    COALESCE(s.stop_name, ''),
                    '',
                    s.stop_lat,
                    s.stop_lon,
                    CASE s.location_type
                        WHEN 0 THEN 'stop'
                        WHEN 1 THEN 'station'
                        ELSE 'other'
                    END,
                    NOW()
                FROM gtfs_stops s
                ON CONFLICT (stop_id) DO UPDATE SET
                    name_th = EXCLUDED.name_th,
                    lat = EXCLUDED.lat,
                    lng = EXCLUDED.lng,
                    stop_type = EXCLUDED.stop_type,
                    updated_at = NOW()
            """)
        await self.db.conn.commit()
        logger.info("Synced transit_stops from GTFS")
