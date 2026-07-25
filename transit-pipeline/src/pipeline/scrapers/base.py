from abc import ABC, abstractmethod
from datetime import datetime, timezone
import logging

logger = logging.getLogger(__name__)


class ScrapeResult:
    def __init__(self, source: str, success: bool, data: object | None = None, error: str | None = None):
        self.source = source
        self.success = success
        self.data = data
        self.error = error
        self.fetched_at = datetime.now(timezone.utc)


class BaseScraper(ABC):
    def __init__(self, source_name: str):
        self.source_name = source_name

    @abstractmethod
    async def fetch(self) -> ScrapeResult:
        ...

    async def run(self) -> ScrapeResult:
        logger.info(f"[{self.source_name}] Starting scrape")
        try:
            result = await self.fetch()
            if result.success:
                logger.info(f"[{self.source_name}] Scrape OK")
            else:
                logger.warning(f"[{self.source_name}] Scrape failed: {result.error}")
            return result
        except Exception as e:
            logger.exception(f"[{self.source_name}] Scrape error")
            return ScrapeResult(self.source_name, success=False, error=str(e))
