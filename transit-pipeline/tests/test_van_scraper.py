import pytest
from datetime import datetime, timedelta
from unittest.mock import MagicMock, patch, AsyncMock

from pipeline.scrapers.van_via_bus import ViaBusVanScraper


@pytest.mark.asyncio
async def test_van_scraper_success():
    scraper = ViaBusVanScraper(agency_id="van_test")

    mock_data = [
        {
            "vehicle_id": "v1",
            "route_id": "VAN-001",
            "latitude": 13.7563,
            "longitude": 100.5018,
            "bearing": 90.0,
            "speed": 35.0,
        },
        {
            "vehicle_id": "v2",
            "route_id": "VAN-002",
            "lat": 13.7300,
            "lon": 100.5200,
            "bearing": 180.0,
            "speed": 0.0,
        },
    ]

    with patch("pipeline.scrapers.van_via_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.return_value = mock_data
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert result.source == "via_bus_van_van_test"
    assert result.data is not None
    assert len(result.data.vehicles) == 2

    v1 = result.data.vehicles[0]
    assert v1.vehicle_id == "v1"
    assert v1.route_id == "VAN-001"
    assert v1.lat == 13.7563
    assert v1.lng == 100.5018
    assert v1.bearing == 90.0
    assert v1.speed == 35.0
    assert v1.operator == "van_van_test"

    v2 = result.data.vehicles[1]
    assert v2.vehicle_id == "v2"
    assert v2.lat == 13.7300
    assert v2.lng == 100.5200


@pytest.mark.asyncio
async def test_van_scraper_404():
    scraper = ViaBusVanScraper(agency_id="nonexistent")

    with patch("pipeline.scrapers.van_via_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 404
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is False
    assert "not found" in (result.error or "")


@pytest.mark.asyncio
async def test_van_scraper_http_error():
    scraper = ViaBusVanScraper(agency_id="van_test")

    with patch("pipeline.scrapers.van_via_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 500
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is False
    assert "HTTP 500" in (result.error or "")


@pytest.mark.asyncio
async def test_van_scraper_empty_response():
    scraper = ViaBusVanScraper(agency_id="van_test")

    with patch("pipeline.scrapers.van_via_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.return_value = []
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert result.data is not None
    assert len(result.data.vehicles) == 0


@pytest.mark.asyncio
async def test_van_scraper_json_error():
    scraper = ViaBusVanScraper(agency_id="van_test")

    with patch("pipeline.scrapers.van_via_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.side_effect = ValueError("bad json")
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is False
    assert "JSON parse error" in (result.error or "")


@pytest.mark.asyncio
async def test_van_scraper_net_error():
    scraper = ViaBusVanScraper(agency_id="van_test")

    with patch("pipeline.scrapers.van_via_bus.httpx.AsyncClient") as mock_client:
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.side_effect = ConnectionError("network failure")
        mock_client.return_value = mock_instance

        result = await scraper.run()

    assert result.success is False
    assert "network failure" in (result.error or "")
