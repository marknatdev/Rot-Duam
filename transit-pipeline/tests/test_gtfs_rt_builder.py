import pytest
from datetime import datetime, timezone

from pipeline.models.vehicle_position import VehiclePosition
from pipeline.models.arrival_estimate import ArrivalEstimate
from pipeline.normalizers.gtfs_rt_builder import GTFSRealtimeBuilder
from google.transit import gtfs_realtime_pb2


def test_build_vehicle_positions():
    now = datetime.now(timezone.utc)
    vehicles = [
        VehiclePosition(operator="bts", vehicle_id="v1", route_id="S1",
                        lat=13.75, lng=100.54, bearing=45.0, speed=30.0,
                        occupancy="many", timestamp=now),
        VehiclePosition(operator="bmta", vehicle_id="v2", route_id="R1",
                        lat=13.74, lng=100.53, bearing=None, speed=None,
                        occupancy=None, timestamp=now),
    ]

    raw = GTFSRealtimeBuilder.build_vehicle_positions(vehicles)

    feed = gtfs_realtime_pb2.FeedMessage()
    feed.ParseFromString(raw)

    assert len(feed.entity) == 2
    assert feed.entity[0].id == "bts_v1"
    assert feed.entity[0].vehicle.trip.route_id == "S1"
    assert feed.entity[0].vehicle.vehicle.id == "v1"
    assert feed.entity[0].vehicle.position.latitude == 13.75
    assert feed.entity[0].vehicle.position.longitude == pytest.approx(100.54, rel=1e-6)
    assert feed.entity[0].vehicle.position.bearing == 45.0
    assert feed.entity[0].vehicle.position.speed == 30.0

    assert feed.entity[1].vehicle.trip.route_id == "R1"
    assert not feed.entity[1].vehicle.position.HasField("bearing")
    assert not feed.entity[1].vehicle.position.HasField("speed")


def test_build_vehicle_positions_empty():
    raw = GTFSRealtimeBuilder.build_vehicle_positions([])
    feed = gtfs_realtime_pb2.FeedMessage()
    feed.ParseFromString(raw)
    assert len(feed.entity) == 0
    assert feed.header.gtfs_realtime_version == "2.0"


def test_build_trip_updates():
    now = datetime.now(timezone.utc)
    estimates = [
        ArrivalEstimate(operator="bts", stop_id="chit-lom", route_id="bts-sukhumvit",
                        arrival_seconds=180, direction="Heading to Kheha", timestamp=now),
        ArrivalEstimate(operator="mrt", stop_id="sukhumvit", route_id="mrt-blue",
                        arrival_seconds=240, direction="Heading to Lak Song", timestamp=now),
    ]

    raw = GTFSRealtimeBuilder.build_trip_updates(estimates)

    feed = gtfs_realtime_pb2.FeedMessage()
    feed.ParseFromString(raw)

    assert len(feed.entity) == 2
    assert feed.header.gtfs_realtime_version == "2.0"
    assert feed.entity[0].trip_update.trip.route_id == "bts-sukhumvit"
    assert feed.entity[0].trip_update.stop_time_update[0].stop_id == "chit-lom"
    expected_time = int(now.timestamp()) + 180
    assert feed.entity[0].trip_update.stop_time_update[0].arrival.time == expected_time

    assert feed.entity[1].trip_update.trip.route_id == "mrt-blue"
    assert feed.entity[1].trip_update.stop_time_update[0].stop_id == "sukhumvit"


def test_build_trip_updates_empty():
    raw = GTFSRealtimeBuilder.build_trip_updates([])
    feed = gtfs_realtime_pb2.FeedMessage()
    feed.ParseFromString(raw)
    assert len(feed.entity) == 0
