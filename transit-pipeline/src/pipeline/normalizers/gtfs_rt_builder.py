from google.transit import gtfs_realtime_pb2
from ..models.vehicle_position import VehiclePosition
from ..models.arrival_estimate import ArrivalEstimate


class GTFSRealtimeBuilder:
    @staticmethod
    def build_vehicle_positions(vehicles: list[VehiclePosition]) -> bytes:
        feed = gtfs_realtime_pb2.FeedMessage()
        feed.header.gtfs_realtime_version = "2.0"
        feed.header.incrementality = gtfs_realtime_pb2.FeedHeader.FULL_DATASET
        feed.header.timestamp = int(__import__("time").time())

        for v in vehicles:
            entity = feed.entity.add()
            entity.id = f"{v.operator}_{v.vehicle_id}"
            vp = entity.vehicle
            vp.trip.route_id = v.route_id or ""
            vp.vehicle.id = v.vehicle_id
            vp.position.latitude = v.lat
            vp.position.longitude = v.lng
            if v.bearing is not None:
                vp.position.bearing = v.bearing
            if v.speed is not None:
                vp.position.speed = v.speed

        return feed.SerializeToString()

    @staticmethod
    def build_trip_updates(estimates: list[ArrivalEstimate]) -> bytes:
        feed = gtfs_realtime_pb2.FeedMessage()
        feed.header.gtfs_realtime_version = "2.0"
        feed.header.incrementality = gtfs_realtime_pb2.FeedHeader.FULL_DATASET
        feed.header.timestamp = int(__import__("time").time())

        for e in estimates:
            entity = feed.entity.add()
            entity.id = f"{e.operator}_{e.stop_id}_{int(e.timestamp.timestamp())}"
            tu = entity.trip_update
            tu.trip.route_id = e.route_id
            stu = tu.stop_time_update.add()
            stu.stop_id = e.stop_id
            stu.arrival.time = int(e.timestamp.timestamp()) + e.arrival_seconds

        return feed.SerializeToString()
