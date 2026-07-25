import pytest
from unittest.mock import MagicMock, patch, AsyncMock

from pipeline.scrapers.mrt_bangkoktransit import MRTBangkokTransitScraper

SAMPLE_HTML = """
<div class="mb-4">
    <h3>Heading to Lak Song</h3>
    <div class="flex items-center justify-between">
        <span>Lak Song</span>
        <span>4</span>
    </div>
</div>
<div class="mb-4">
    <h3>Heading to Tao Poon</h3>
    <div class="flex items-center justify-between">
        <span>Tao Poon</span>
        <span>7</span>
    </div>
    <div class="flex items-center justify-between">
        <span>Tao Poon</span>
        <span>12</span>
    </div>
</div>
"""

EMPTY_HTML = "<html><body></body></html>"


@pytest.mark.asyncio
async def test_mrt_scraper_success():
    scraper = MRTBangkokTransitScraper(stations=["sukhumvit"])

    with patch("pipeline.scrapers.mrt_bangkoktransit.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.text = SAMPLE_HTML
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert len(result.data.estimates) == 3
    assert result.data.estimates[0].operator == "mrt"
    assert result.data.estimates[0].stop_id == "sukhumvit"
    assert result.data.estimates[0].route_id == "mrt-blue"
    assert result.data.estimates[0].arrival_seconds == 240
    assert result.data.estimates[0].direction == "Heading to Lak Song"


@pytest.mark.asyncio
async def test_mrt_scraper_empty_html():
    scraper = MRTBangkokTransitScraper(stations=["sukhumvit"])

    with patch("pipeline.scrapers.mrt_bangkoktransit.httpx.AsyncClient") as mock_client:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.text = EMPTY_HTML
        mock_instance = AsyncMock()
        mock_instance.__aenter__.return_value = mock_instance
        mock_instance.get.return_value = mock_response
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert len(result.data.estimates) == 0


@pytest.mark.asyncio
async def test_mrt_scraper_http_error_skips_station():
    scraper = MRTBangkokTransitScraper(stations=["sukhumvit", "silom"])

    mock_instance = AsyncMock()
    mock_instance.__aenter__.return_value = mock_instance

    def get_side_effect(url, **kw):
        mock_resp = MagicMock()
        if "sukhumvit" in url:
            mock_resp.status_code = 200
            mock_resp.text = SAMPLE_HTML
        else:
            mock_resp.raise_for_status.side_effect = Exception("HTTP error")
            mock_resp.status_code = 500
        return mock_resp

    mock_instance.get.side_effect = get_side_effect

    with patch("pipeline.scrapers.mrt_bangkoktransit.httpx.AsyncClient") as mock_client:
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert len(result.data.estimates) == 3


@pytest.mark.asyncio
async def test_mrt_scraper_line_detection():
    scraper = MRTBangkokTransitScraper()
    assert scraper._detect_line("sukhumvit") == "blue"
    assert scraper._detect_line("talad-bang-yai") == "purple"
    assert scraper._detect_line("unknown-station") is None


@pytest.mark.asyncio
async def test_mrt_scraper_parse_minutes():
    scraper = MRTBangkokTransitScraper()
    assert scraper._parse_minutes("5") == 5
    assert scraper._parse_minutes(" 3 ") == 3
    assert scraper._parse_minutes("ไม่มา") is None
    assert scraper._parse_minutes("") is None
