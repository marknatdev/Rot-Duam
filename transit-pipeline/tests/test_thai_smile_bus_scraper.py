import pytest
from unittest.mock import MagicMock, patch, AsyncMock

from pipeline.scrapers.thai_smile_bus import ThaiSmileBusScraper


@pytest.mark.asyncio
async def test_smile_bus_success():
    scraper = ThaiSmileBusScraper()

    mock_data = [
        {"vehicle_id": "sb1", "route_id": "S1", "latitude": 13.7500, "longitude": 100.5400, "bearing": 90.0, "speed": 25.0, "occupancy": "many"},
        {"id": "sb2", "route": "S2", "lat": 13.7300, "lon": 100.5200},
    ]

    with patch("pipeline.scrapers.thai_smile_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.return_value = mock_data
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert len(result.data.vehicles) == 2
    assert result.data.vehicles[0].operator == "thai_smile_bus"
    assert result.data.vehicles[0].vehicle_id == "sb1"
    assert result.data.vehicles[0].bearing == 90.0
    assert result.data.vehicles[0].speed == 25.0
    assert result.data.vehicles[0].occupancy == "many"
    assert result.data.vehicles[1].vehicle_id == "sb2"


@pytest.mark.asyncio
async def test_smile_bus_empty():
    scraper = ThaiSmileBusScraper()

    with patch("pipeline.scrapers.thai_smile_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.return_value = []
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert len(result.data.vehicles) == 0


@pytest.mark.asyncio
async def test_smile_bus_404():
    scraper = ThaiSmileBusScraper()

    with patch("pipeline.scrapers.thai_smile_bus.httpx.AsyncClient") as mock_client:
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
async def test_smile_bus_http_error():
    scraper = ThaiSmileBusScraper()

    with patch("pipeline.scrapers.thai_smile_bus.httpx.AsyncClient") as mock_client:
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
async def test_smile_bus_json_error():
    scraper = ThaiSmileBusScraper()

    with patch("pipeline.scrapers.thai_smile_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.side_effect = ValueError("bad json")
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is False
    assert "JSON" in (result.error or "")
