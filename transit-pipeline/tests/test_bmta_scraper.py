import pytest
from unittest.mock import MagicMock, patch, AsyncMock

from pipeline.scrapers.bmta_bus import BMTABusScraper, BMTARouteScraper, BMTABusStopScraper


@pytest.mark.asyncio
async def test_bmta_bus_success():
    scraper = BMTABusScraper()

    mock_data = [
        {"vehicle_id": "v1", "route_id": "R1", "lat": 13.75, "lng": 100.54, "bearing": 90, "speed": 30, "occupancy": "many"},
        {"bus_id": "v2", "line": "R2", "latitude": 13.74, "longitude": 100.53},
    ]

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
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
    assert result.data.vehicles[0].operator == "bmta"
    assert result.data.vehicles[0].vehicle_id == "v1"
    assert result.data.vehicles[0].bearing == 90.0
    assert result.data.vehicles[0].occupancy == "many"
    assert result.data.vehicles[1].vehicle_id == "v2"


@pytest.mark.asyncio
async def test_bmta_bus_empty():
    scraper = BMTABusScraper()

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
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
async def test_bmta_bus_404():
    scraper = BMTABusScraper()

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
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
async def test_bmta_bus_http_error():
    scraper = BMTABusScraper()

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 503
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is False
    assert "HTTP 503" in (result.error or "")


@pytest.mark.asyncio
async def test_bmta_bus_retry_then_succeed():
    scraper = BMTABusScraper()

    call_count = 0

    async def get_side_effect(url, **kw):
        nonlocal call_count
        call_count += 1
        mock_resp = MagicMock()
        if call_count == 1:
            mock_resp.status_code = 503
        elif call_count == 2:
            mock_resp.status_code = 502
        else:
            mock_resp.status_code = 200
            mock_resp.json.return_value = [{"vehicle_id": "v1", "route_id": "R1", "lat": 13.75, "lng": 100.54}]
        return mock_resp

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get = get_side_effect
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert len(result.data.vehicles) == 1
    assert call_count == 3


@pytest.mark.asyncio
async def test_bmta_bus_json_error():
    scraper = BMTABusScraper()

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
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


@pytest.mark.asyncio
async def test_bmta_route_scraper_success():
    scraper = BMTARouteScraper()

    mock_data = [
        {"route_id": "R1", "short_name": "8", "long_name": "Bus 8", "color": "FF0000", "text_color": "FFFFFF"},
        {"id": "R2", "name": "38", "full_name": "Bus 38"},
    ]

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.return_value = mock_data
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert len(result.data.routes) == 2
    assert result.data.routes[0].operator == "bmta"
    assert result.data.routes[0].route_id == "R1"
    assert result.data.routes[0].short_name == "8"
    assert result.data.routes[0].color == "FF0000"
    assert result.data.routes[1].route_id == "R2"


@pytest.mark.asyncio
async def test_bmta_route_scraper_http_error():
    scraper = BMTARouteScraper()

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 500
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is False


@pytest.mark.asyncio
async def test_bmta_stop_scraper_success():
    scraper = BMTABusStopScraper(route_id="R1")

    mock_data = [
        {"stop_id": "S1", "name_th": "สถานีกลาง", "name_en": "Central Station", "lat": 13.75, "lng": 100.54},
        {"id": "S2", "name": "อุโมงค์", "lat": 13.74, "lon": 100.53},
    ]

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.return_value = mock_data
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert result.data.route_id == "R1"
    assert len(result.data.stops) == 2
    assert result.data.stops[0].operator == "bmta"
    assert result.data.stops[0].stop_id == "S1"
    assert result.data.stops[0].name_en == "Central Station"
    assert result.data.stops[1].stop_id == "S2"


@pytest.mark.asyncio
async def test_bmta_stop_scraper_http_error():
    scraper = BMTABusStopScraper(route_id="R1")

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 500
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is False
    assert "R1" in (result.error or "")


@pytest.mark.asyncio
async def test_bmta_bus_skips_zero_coords():
    scraper = BMTABusScraper()

    mock_data = [
        {"vehicle_id": "v1", "route_id": "R1", "lat": 0, "lng": 0},
        {"vehicle_id": "v2", "route_id": "R2", "lat": 13.75, "lng": 100.54},
    ]

    with patch("pipeline.scrapers.bmta_bus.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.return_value = mock_data
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert len(result.data.vehicles) == 1
    assert result.data.vehicles[0].vehicle_id == "v2"
