from datetime import datetime
from pydantic import BaseModel


class VehiclePosition(BaseModel):
    operator: str
    vehicle_id: str
    route_id: str | None = None
    lat: float
    lng: float
    bearing: float | None = None
    speed: float | None = None
    occupancy: str | None = None
    timestamp: datetime


class VehiclePositionPayload(BaseModel):
    vehicles: list[VehiclePosition]
    source: str
    fetched_at: datetime
