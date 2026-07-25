import pytest
from unittest.mock import MagicMock, patch, AsyncMock

from pipeline.scrapers.boat_via_bus import ViaBusBoatScraper


@pytest.mark.asyncio
async def test_boat_scraper_success():
    scraper = ViaBusBoatScraper()

    mock_data = [
        {"vehicle_id": "b1", "route_id": "boat-1", "latitude": 13.7460, "longitude": 100.4900, "bearing": 45.0, "speed": 8.0},
        {"id": "b2", "route": "boat-2", "lat": 13.7200, "lon": 100.5100},
    ]

    with patch("pipeline.scrapers.boat_via_bus.httpx.AsyncClient") as mock_client:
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
    assert result.data.vehicles[0].operator == "chaophraya_boat"
    assert result.data.vehicles[0].vehicle_id == "b1"
    assert result.data.vehicles[1].vehicle_id == "b2"


@pytest.mark.asyncio
async def test_boat_scraper_empty():
    scraper = ViaBusBoatScraper()

    with patch("pipeline.scrapers.boat_via_bus.httpx.AsyncClient") as mock_client:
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
async def test_boat_scraper_http_error():
    scraper = ViaBusBoatScraper()

    with patch("pipeline.scrapers.boat_via_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 500
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()
    assert result.success is False
    assert "HTTP 500" in (result.error or "")
