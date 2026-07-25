from unittest.mock import AsyncMock, patch

import pytest

from pipeline.storage.gtfs_importer import GTFSImporter, GTFS_TABLES


@pytest.mark.asyncio
async def test_ensure_tables(mock_db):
    importer = GTFSImporter(mock_db)
    await importer.ensure_tables()
    assert mock_db.conn.cursor.call_count >= 1
    calls = mock_db.conn.cursor.return_value.__aenter__.return_value.execute.call_args_list
    assert len(calls) == len(GTFS_TABLES)


@pytest.mark.asyncio
async def test_import_from_url_skips_when_no_url(mock_db, caplog):
    importer = GTFSImporter(mock_db, url="")
    await importer.import_from_url()
    assert "No GTFS URL configured" in caplog.text


@pytest.mark.asyncio
async def test_import_csv(mock_db, sample_gtfs_zip):
    importer = GTFSImporter(mock_db)
    await importer._import_zip(sample_gtfs_zip)
    cursor = mock_db.conn.cursor.return_value.__aenter__.return_value
    rows_inserted = len(cursor.execute.call_args_list)
    assert rows_inserted > 0


@pytest.mark.asyncio
async def test_sync_routes(mock_db):
    importer = GTFSImporter(mock_db)
    cursor = mock_db.conn.cursor.return_value.__aenter__.return_value
    await importer._sync_routes()
    assert cursor.execute.called


@pytest.mark.asyncio
async def test_sync_stops(mock_db):
    importer = GTFSImporter(mock_db)
    cursor = mock_db.conn.cursor.return_value.__aenter__.return_value
    await importer._sync_stops()
    assert cursor.execute.called
