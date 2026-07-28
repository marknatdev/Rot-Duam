import 'dart:math' as math;

import 'bus_planner.dart';
import 'journey.dart';
import 'route_planner.dart';
import 'taxi_fare.dart';

class MultimodalPlanner {
  MultimodalPlanner(this.railNetwork, {this.busPlanner})
    : railPlanner = RoutePlanner(railNetwork);

  final TransitNetwork railNetwork;
  final RoutePlanner railPlanner;
  final BusPlanner? busPlanner;

  List<JourneyPlan> plan(
    GeoPlace origin,
    GeoPlace destination, {
    double? drivingDistanceMeters,
    int? drivingMinutes,
    List<JourneyPoint>? drivingPoints,
  }) {
    final plans = <JourneyPlan>[];
    final transit = _railPlan(origin, destination);
    if (transit != null) plans.add(transit);

    final bus = busPlanner?.findFastestRoute(origin, destination);
    if (bus != null) plans.add(bus);

    final straightDistance = geoDistanceMeters(
      origin.latitude,
      origin.longitude,
      destination.latitude,
      destination.longitude,
    );
    final roadDistance = drivingDistanceMeters ?? straightDistance * 1.28;
    if (straightDistance <= 2200) {
      plans.add(_directWalk(origin, destination, straightDistance));
    }
    plans.add(
      _directTaxi(
        origin,
        destination,
        roadDistance,
        drivingMinutes ?? math.max(5, (roadDistance / 360).round()),
        drivingPoints,
      ),
    );

    plans.sort((a, b) => a.totalMinutes.compareTo(b.totalMinutes));
    return plans;
  }

  JourneyPlan? _railPlan(GeoPlace origin, GeoPlace destination) {
    final origins = _nearestStations(origin).take(5).toList();
    final destinations = _nearestStations(destination).take(5).toList();
    _RailCandidate? best;

    for (final from in origins) {
      for (final to in destinations) {
        final rail = railPlanner.findFastestRoute(
          from.station.id,
          to.station.id,
        );
        if (rail == null || rail.legs.isEmpty) continue;
        final accessMinutes = _estimatedAccessMinutes(from.distance);
        final egressMinutes = _estimatedAccessMinutes(to.distance);
        final total = accessMinutes + rail.totalMinutes + egressMinutes;
        if (best == null || total < best.totalMinutes) {
          best = _RailCandidate(from, to, rail, total);
        }
      }
    }
    if (best == null) return null;

    final fromPlace = _stationPlace(best.origin.station);
    final toPlace = _stationPlace(best.destination.station);
    final access = _accessLegs(origin, fromPlace);
    final egress = _accessLegs(toPlace, destination);
    final railLegs = _railLegs(best.route);
    final legs = [...access, ...railLegs, ...egress];

    return JourneyPlan(
      kind: JourneyKind.publicTransit,
      title: 'ขนส่งสาธารณะ',
      origin: origin,
      destination: destination,
      legs: legs,
      totalMinutes: legs.fold(0, (sum, leg) => sum + leg.minutes),
      totalFare: legs.fold(0, (sum, leg) => sum + leg.fare),
      note:
          'เส้นทางรถไฟและรถเมล์เป็นข้อมูลตารางเดินรถ ไม่ใช่ตำแหน่งรถแบบเรียลไทม์',
    );
  }

  List<JourneyLeg> _accessLegs(GeoPlace from, GeoPlace to) {
    final distance = geoDistanceMeters(
      from.latitude,
      from.longitude,
      to.latitude,
      to.longitude,
    );
    if (distance <= 1400) return [_walkLeg(from, to, distance)];

    final bus = busPlanner?.findFastestRoute(from, to, maxAccessMeters: 1000);
    if (bus != null && bus.totalMinutes <= _taxiMinutes(distance) + 8) {
      return bus.legs;
    }
    return [_taxiAccessLeg(from, to, distance)];
  }

  List<JourneyLeg> _railLegs(RoutePlan route) {
    final legs = <JourneyLeg>[];
    final scheduledMinutes = route.legs.fold(
      0,
      (sum, leg) => sum + leg.minutes,
    );
    final waitingMinutes = math.max(0, route.totalMinutes - scheduledMinutes);
    for (var index = 0; index < route.legs.length; index++) {
      final leg = route.legs[index];
      var distance = 0.0;
      for (
        var stationIndex = 1;
        stationIndex < leg.stations.length;
        stationIndex++
      ) {
        final before = leg.stations[stationIndex - 1];
        final after = leg.stations[stationIndex];
        distance += geoDistanceMeters(
          before.latitude,
          before.longitude,
          after.latitude,
          after.longitude,
        );
      }
      legs.add(
        JourneyLeg(
          mode: _modeFor(leg.line.operator),
          from: _stationPlace(leg.from),
          to: _stationPlace(leg.to),
          minutes: leg.minutes + (index == 0 ? waitingMinutes : 0),
          distanceMeters: distance,
          fare: leg.fare,
          serviceId: leg.line.id,
          serviceName: leg.line.shortName,
          instruction: '${leg.stopCount} สถานี',
          colorValue: leg.line.colorValue,
          points: leg.stations
              .map(
                (station) => JourneyPoint(station.latitude, station.longitude),
              )
              .toList(),
        ),
      );
    }
    return legs;
  }

  JourneyPlan _directWalk(
    GeoPlace origin,
    GeoPlace destination,
    double distance,
  ) {
    final leg = _walkLeg(origin, destination, distance);
    return JourneyPlan(
      kind: JourneyKind.fastest,
      title: 'เดิน',
      origin: origin,
      destination: destination,
      legs: [leg],
      totalMinutes: leg.minutes,
      totalFare: 0,
    );
  }

  JourneyPlan _directTaxi(
    GeoPlace origin,
    GeoPlace destination,
    double roadDistance,
    int minutes,
    List<JourneyPoint>? roadPoints,
  ) {
    final fare = BangkokTaxiFare.estimate(distanceKm: roadDistance / 1000);
    final leg = JourneyLeg(
      mode: JourneyMode.taxi,
      from: origin,
      to: destination,
      minutes: minutes,
      distanceMeters: roadDistance,
      fare: fare,
      instruction: 'แท็กซี่มิเตอร์ หรือเปิดแอปเรียกรถ',
      colorValue: 0xFFAF52DE,
      points:
          roadPoints ??
          [
            JourneyPoint(origin.latitude, origin.longitude),
            JourneyPoint(destination.latitude, destination.longitude),
          ],
    );
    return JourneyPlan(
      kind: JourneyKind.taxi,
      title: 'Taxi / เรียกรถ',
      origin: origin,
      destination: destination,
      legs: [leg],
      totalMinutes: minutes,
      totalFare: fare,
      note:
          'ค่า Taxi เป็นค่าประมาณรถเล็ก ฿35 แรก; รถใหญ่อาจเริ่ม ฿40 และไม่รวมค่ารอรถติด ทางด่วน สนามบิน หรือ surge — โปรดตรวจราคาในแอปผู้ให้บริการ',
    );
  }

  JourneyLeg _walkLeg(GeoPlace from, GeoPlace to, double distance) =>
      JourneyLeg(
        mode: JourneyMode.walk,
        from: from,
        to: to,
        minutes: math.max(1, (distance / 75).ceil()),
        distanceMeters: distance,
        fare: 0,
        instruction: 'เดิน ${_distanceLabel(distance)}',
        colorValue: 0xFF6E6E73,
        points: [
          JourneyPoint(from.latitude, from.longitude),
          JourneyPoint(to.latitude, to.longitude),
        ],
      );

  JourneyLeg _taxiAccessLeg(GeoPlace from, GeoPlace to, double distance) {
    final roadDistance = distance * 1.25;
    return JourneyLeg(
      mode: JourneyMode.taxi,
      from: from,
      to: to,
      minutes: _taxiMinutes(distance),
      distanceMeters: roadDistance,
      fare: BangkokTaxiFare.estimate(distanceKm: roadDistance / 1000),
      instruction: 'ต่อแท็กซี่ไปสถานี',
      colorValue: 0xFFAF52DE,
      points: [
        JourneyPoint(from.latitude, from.longitude),
        JourneyPoint(to.latitude, to.longitude),
      ],
    );
  }

  int _taxiMinutes(double straightDistance) =>
      math.max(5, (straightDistance * 1.25 / 330).ceil() + 3);

  int _estimatedAccessMinutes(double distance) => distance <= 1400
      ? math.max(1, (distance / 75).ceil())
      : _taxiMinutes(distance);

  List<_StationDistance> _nearestStations(GeoPlace place) {
    final result = railNetwork.stations.values
        .map(
          (station) => _StationDistance(
            station,
            geoDistanceMeters(
              place.latitude,
              place.longitude,
              station.latitude,
              station.longitude,
            ),
          ),
        )
        .toList();
    result.sort((a, b) => a.distance.compareTo(b.distance));
    return result;
  }

  static GeoPlace _stationPlace(Station station) => GeoPlace(
    id: 'rail-${station.id}',
    name: station.nameThai,
    subtitle: station.nameEnglish,
    latitude: station.latitude,
    longitude: station.longitude,
  );

  static JourneyMode _modeFor(RailOperator operator) => switch (operator) {
    RailOperator.bts => JourneyMode.bts,
    RailOperator.mrt => JourneyMode.mrt,
    RailOperator.srt => JourneyMode.srt,
  };

  static String _distanceLabel(double meters) => meters < 1000
      ? '${meters.round()} ม.'
      : '${(meters / 1000).toStringAsFixed(1)} กม.';
}

class _StationDistance {
  const _StationDistance(this.station, this.distance);
  final Station station;
  final double distance;
}

class _RailCandidate {
  const _RailCandidate(
    this.origin,
    this.destination,
    this.route,
    this.totalMinutes,
  );
  final _StationDistance origin;
  final _StationDistance destination;
  final RoutePlan route;
  final int totalMinutes;
}
