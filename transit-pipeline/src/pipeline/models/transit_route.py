from datetime import datetime
from pydantic import BaseModel


class TransitRoute(BaseModel):
    route_id: str
    operator: str
    short_name: str
    long_name: str
    route_type: int
    color: str | None = None
    text_color: str | None = None


class TransitStop(BaseModel):
    stop_id: str
    operator: str
    name_th: str
    name_en: str | None = None
    lat: float
    lng: float
    stop_type: str | None = None


class BMTARoutePayload(BaseModel):
    routes: list[TransitRoute]
    fetched_at: datetime


class BMTABusStopsPayload(BaseModel):
    route_id: str
    stops: list[TransitStop]
    fetched_at: datetime
