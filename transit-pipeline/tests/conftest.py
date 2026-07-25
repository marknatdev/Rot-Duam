from unittest.mock import AsyncMock, MagicMock, patch

import pytest


@pytest.fixture
def mock_db():
    cursor = AsyncMock()
    cursor.__aenter__.return_value = cursor
    cursor.__aexit__.return_value = None

    cursor_ctx = MagicMock()
    cursor_ctx.__aenter__.return_value = cursor
    cursor_ctx.__aexit__.return_value = None

    conn = MagicMock()
    conn.cursor.return_value = cursor_ctx
    conn.commit = AsyncMock()
    conn.close = AsyncMock()

    db = MagicMock()
    db.conn = conn
    return db


@pytest.fixture
def mock_cache():
    cache = MagicMock()
    cache.client = AsyncMock()
    return cache


@pytest.fixture
def sample_gtfs_zip(tmp_path):
    import zipfile
    import io

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as zf:
        zf.writestr("agency.txt", "agency_id,agency_name,agency_url,agency_timezone,agency_lang\n1,BTS,https://bts.co.th,Asia/Bangkok,th\n")
        zf.writestr("routes.txt", "route_id,agency_id,route_short_name,route_long_name,route_type\nS1,1,S1,Sukhumvit Line,1\n")
        zf.writestr("stops.txt", "stop_id,stop_name,stop_lat,stop_lon,location_type\nE1,Chit Lom,13.742,100.538,0\n")
        zf.writestr("trips.txt", "route_id,service_id,trip_id,trip_headsign,direction_id\nS1,WD,T1,Kheha,0\n")
        zf.writestr("stop_times.txt", "trip_id,arrival_time,departure_time,stop_id,stop_sequence\nT1,08:00:00,08:01:00,E1,1\n")
        zf.writestr("calendar.txt", "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nWD,1,1,1,1,1,0,0,20260101,20261231\n")
    return buf.getvalue()
