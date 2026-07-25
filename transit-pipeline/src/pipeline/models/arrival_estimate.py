from datetime import datetime
from pydantic import BaseModel


class ArrivalEstimate(BaseModel):
    operator: str
    stop_id: str
    route_id: str
    vehicle_id: str | None = None
    arrival_seconds: int
    direction: str | None = None
    timestamp: datetime


class ArrivalEstimatePayload(BaseModel):
    estimates: list[ArrivalEstimate]
    source: str
    fetched_at: datetime
