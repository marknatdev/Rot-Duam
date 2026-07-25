import pytest
from unittest.mock import MagicMock, patch, AsyncMock

from pipeline.scrapers.bts_bangkoktransit import BTSBangkokTransitScraper

SAMPLE_HTML = """
<div class="mb-4">
    <h3>Heading to Kheha</h3>
    <div class="flex items-center justify-between">
        <span>Kheha</span>
        <span>3</span>
    </div>
    <div class="flex items-center justify-between">
        <span>Kheha</span>
        <span>8</span>
    </div>
</div>
<div class="mb-4">
    <h3>Heading to Mo Chit</h3>
    <div class="flex items-center justify-between">
        <span>Mo Chit</span>
        <span>2</span>
    </div>
</div>
"""

EMPTY_HTML = "<html><body></body></html>"


@pytest.mark.asyncio
async def test_bts_scraper_success():
    scraper = BTSBangkokTransitScraper(stations=["chit-lom"])

    with patch("pipeline.scrapers.bts_bangkoktransit.httpx.AsyncClient") as mock_client:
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
    assert result.data.estimates[0].operator == "bts"
    assert result.data.estimates[0].stop_id == "chit-lom"
    assert result.data.estimates[0].route_id == "bts-sukhumvit"
    assert result.data.estimates[0].arrival_seconds == 180
    assert result.data.estimates[0].direction == "Heading to Kheha"


@pytest.mark.asyncio
async def test_bts_scraper_empty_html():
    scraper = BTSBangkokTransitScraper(stations=["chit-lom"])

    with patch("pipeline.scrapers.bts_bangkoktransit.httpx.AsyncClient") as mock_client:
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
async def test_bts_scraper_http_error_skips_station():
    scraper = BTSBangkokTransitScraper(stations=["chit-lom", "siam"])

    mock_instance = AsyncMock()
    mock_instance.__aenter__.return_value = mock_instance

    def get_side_effect(url, **kw):
        mock_resp = MagicMock()
        if "chit-lom" in url:
            mock_resp.status_code = 200
            mock_resp.text = SAMPLE_HTML
        else:
            mock_resp.raise_for_status.side_effect = Exception("HTTP error")
            mock_resp.status_code = 500
        return mock_resp

    mock_instance.get.side_effect = get_side_effect

    with patch("pipeline.scrapers.bts_bangkoktransit.httpx.AsyncClient") as mock_client:
        mock_client.return_value = mock_instance

        result = await scraper.fetch()

    assert result.success is True
    assert len(result.data.estimates) == 3


@pytest.mark.asyncio
async def test_bts_scraper_line_detection():
    scraper = BTSBangkokTransitScraper()
    assert scraper._detect_line("siam") == "sukhumvit"
    assert scraper._detect_line("sala-daeng") == "silom"
    assert scraper._detect_line("unknown-station") is None


@pytest.mark.asyncio
async def test_bts_scraper_parse_minutes():
    scraper = BTSBangkokTransitScraper()
    assert scraper._parse_minutes("5") == 5
    assert scraper._parse_minutes(" 3 ") == 3
    assert scraper._parse_minutes("ไม่มา") is None
    assert scraper._parse_minutes("") is None
