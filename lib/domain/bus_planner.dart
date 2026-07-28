import 'dart:math' as math;

import 'journey.dart';

class BusStop {
  const BusStop({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
  });

  final String id;
  final String name;
  final double latitude;
  final double longitude;

  GeoPlace get place => GeoPlace(
    id: 'bus-$id',
    name: name,
    latitude: latitude,
    longitude: longitude,
  );
}

class BusRoute {
  const BusRoute({
    required this.id,
    required this.shortName,
    required this.stopIds,
    this.longName = '',
    this.fare = 15,
    this.averageWaitMinutes = 8,
    this.segmentMinutes = const [],
  });

  final String id;
  final String shortName;
  final String longName;
  final List<String> stopIds;
  final int fare;
  final int averageWaitMinutes;
  final List<int> segmentMinutes;
}

class BusNetwork {
  factory BusNetwork.fromJson(Map<String, dynamic> json) {
    final stops = <String, BusStop>{};
    for (final raw in json['stops'] as List<dynamic>) {
      final values = raw as List<dynamic>;
      final stop = BusStop(
        id: values[0] as String,
        name: values[1] as String,
        latitude: (values[2] as num).toDouble(),
        longitude: (values[3] as num).toDouble(),
      );
      stops[stop.id] = stop;
    }
    final routes = <String, BusRoute>{};
    for (final raw in json['routes'] as List<dynamic>) {
      final values = raw as List<dynamic>;
      final route = BusRoute(
        id: values[0] as String,
        shortName: values[1] as String,
        longName: values[2] as String,
        fare: values[3] as int,
        averageWaitMinutes: values[4] as int,
        stopIds: (values[5] as List<dynamic>).cast<String>(),
        segmentMinutes: (values[6] as List<dynamic>).cast<int>(),
      );
      routes[route.id] = route;
    }
    return BusNetwork(stops: stops, routes: routes);
  }

  BusNetwork({required this.stops, required this.routes}) {
    for (final route in routes.values) {
      for (var index = 0; index < route.stopIds.length; index++) {
        final stopId = route.stopIds[index];
        if (!stops.containsKey(stopId)) continue;
        (routesAtStop[stopId] ??= []).add(route.id);
        if (index + 1 < route.stopIds.length &&
            stops.containsKey(route.stopIds[index + 1])) {
          (_edgesFrom[stopId] ??= []).add(
            _BusEdge(
              routeId: route.id,
              toStopId: route.stopIds[index + 1],
              minutes: index < route.segmentMinutes.length
                  ? route.segmentMinutes[index]
                  : 3,
            ),
          );
        }
      }
    }
    _buildWalkTransfers();
  }

  final Map<String, BusStop> stops;
  final Map<String, BusRoute> routes;
  final Map<String, List<String>> routesAtStop = {};
  final Map<String, List<_BusEdge>> _edgesFrom = {};
  final Map<String, List<_WalkTransfer>> _walkTransfersFrom = {};

  void _buildWalkTransfers() {
    final grid = <String, List<BusStop>>{};
    String key(int latitudeCell, int longitudeCell) =>
        '$latitudeCell:$longitudeCell';
    for (final stop in stops.values) {
      final latCell = (stop.latitude * 1000).floor();
      final lonCell = (stop.longitude * 1000).floor();
      (grid[key(latCell, lonCell)] ??= []).add(stop);
    }
    for (final stop in stops.values) {
      final latCell = (stop.latitude * 1000).floor();
      final lonCell = (stop.longitude * 1000).floor();
      for (var latOffset = -2; latOffset <= 2; latOffset++) {
        for (var lonOffset = -2; lonOffset <= 2; lonOffset++) {
          final nearby =
              grid[key(latCell + latOffset, lonCell + lonOffset)] ??
              const <BusStop>[];
          for (final other in nearby) {
            if (other.id == stop.id) continue;
            final distance = geoDistanceMeters(
              stop.latitude,
              stop.longitude,
              other.latitude,
              other.longitude,
            );
            if (distance <= 120) {
              (_walkTransfersFrom[stop.id] ??= []).add(
                _WalkTransfer(other.id, distance),
              );
            }
          }
        }
      }
    }
  }
}

class BusPlanner {
  const BusPlanner(this.network);

  final BusNetwork network;

  JourneyPlan? findFastestRoute(
    GeoPlace origin,
    GeoPlace destination, {
    double maxAccessMeters = 1200,
  }) {
    final originStops = _nearestStops(origin, maxAccessMeters);
    final destinationStops = _nearestStops(destination, maxAccessMeters);
    if (originStops.isEmpty || destinationStops.isEmpty) return null;

    final targetWalkMeters = {
      for (final entry in destinationStops) entry.stop.id: entry.distance,
    };
    final distances = <_BusState, double>{};
    final previous = <_BusState, _BusState>{};
    final queue = _MinQueue();

    for (final access in originStops) {
      for (final routeId in network.routesAtStop[access.stop.id] ?? const []) {
        final state = _BusState(access.stop.id, routeId);
        final route = network.routes[routeId]!;
        final minutes = access.distance / 75 + route.averageWaitMinutes;
        if (minutes < (distances[state] ?? double.infinity)) {
          distances[state] = minutes;
          queue.add(_QueueEntry(state, minutes));
        }
      }
    }

    _BusState? winner;
    var winnerMinutes = double.infinity;
    while (queue.isNotEmpty) {
      final entry = queue.removeFirst();
      final current = entry.state;
      if (entry.minutes > (distances[current] ?? double.infinity)) continue;
      if (entry.minutes >= winnerMinutes) continue;

      final lastWalk = targetWalkMeters[current.stopId];
      if (lastWalk != null) {
        final total = entry.minutes + lastWalk / 75;
        if (total < winnerMinutes) {
          winner = current;
          winnerMinutes = total;
        }
      }

      for (final edge in network._edgesFrom[current.stopId] ?? const []) {
        if (edge.routeId != current.routeId) continue;
        _relax(
          current,
          _BusState(edge.toStopId, current.routeId),
          edge.minutes.toDouble(),
          distances,
          previous,
          queue,
        );
      }

      for (final routeId in network.routesAtStop[current.stopId] ?? const []) {
        if (routeId == current.routeId) continue;
        final route = network.routes[routeId]!;
        _relax(
          current,
          _BusState(current.stopId, routeId),
          4 + route.averageWaitMinutes.toDouble(),
          distances,
          previous,
          queue,
        );
      }

      for (final transfer
          in network._walkTransfersFrom[current.stopId] ?? const []) {
        for (final routeId
            in network.routesAtStop[transfer.toStopId] ?? const []) {
          if (routeId == current.routeId) continue;
          final route = network.routes[routeId]!;
          _relax(
            current,
            _BusState(transfer.toStopId, routeId),
            transfer.distanceMeters / 75 +
                4 +
                route.averageWaitMinutes.toDouble(),
            distances,
            previous,
            queue,
          );
        }
      }
    }

    if (winner == null) return null;
    final states = <_BusState>[winner];
    while (previous.containsKey(states.last)) {
      states.add(previous[states.last]!);
    }
    final ordered = states.reversed.toList();
    final firstStop = network.stops[ordered.first.stopId]!;
    final lastStop = network.stops[ordered.last.stopId]!;
    final busLegs = _busLegs(ordered);
    if (busLegs.isEmpty) return null;
    final legs = <JourneyLeg>[
      _walkLeg(origin, firstStop.place),
      ...busLegs,
      _walkLeg(lastStop.place, destination),
    ];

    return JourneyPlan(
      kind: JourneyKind.bus,
      title: 'รถเมล์',
      origin: origin,
      destination: destination,
      legs: legs,
      totalMinutes: legs.fold(0, (sum, leg) => sum + leg.minutes),
      totalFare: legs.fold(0, (sum, leg) => sum + leg.fare),
      note: 'เวลาและค่าโดยสารรถเมล์เป็นค่าประมาณจากข้อมูลตารางเดินรถ',
    );
  }

  List<JourneyLeg> _busLegs(List<_BusState> states) {
    final result = <JourneyLeg>[];
    var routeId = states.first.routeId;
    var stopIds = <String>[states.first.stopId];
    var routeMinutes = network.routes[routeId]!.averageWaitMinutes;

    void flush() {
      if (stopIds.length < 2) return;
      final route = network.routes[routeId]!;
      final points = stopIds.map((id) => network.stops[id]!).toList();
      var distance = 0.0;
      for (var index = 1; index < points.length; index++) {
        distance += geoDistanceMeters(
          points[index - 1].latitude,
          points[index - 1].longitude,
          points[index].latitude,
          points[index].longitude,
        );
      }
      result.add(
        JourneyLeg(
          mode: JourneyMode.bus,
          from: points.first.place,
          to: points.last.place,
          minutes: math.max(1, routeMinutes),
          distanceMeters: distance,
          fare: route.fare,
          serviceId: route.id,
          serviceName: route.shortName,
          instruction:
              '${route.longName} • รวมเวลารอรถโดยประมาณ ${route.averageWaitMinutes} นาที',
          colorValue: 0xFFFF9500,
          points: points
              .map((stop) => JourneyPoint(stop.latitude, stop.longitude))
              .toList(),
        ),
      );
    }

    for (var index = 1; index < states.length; index++) {
      final before = states[index - 1];
      final after = states[index];
      if (after.routeId != routeId) {
        flush();
        if (after.stopId != before.stopId) {
          result.add(
            _walkLeg(
              network.stops[before.stopId]!.place,
              network.stops[after.stopId]!.place,
            ),
          );
        }
        routeId = after.routeId;
        stopIds = <String>[after.stopId];
        routeMinutes = 4 + network.routes[routeId]!.averageWaitMinutes;
      } else if (after.stopId != before.stopId) {
        stopIds.add(after.stopId);
        routeMinutes += _edgeMinutes(before, after);
      }
    }
    flush();
    return result;
  }

  int _edgeMinutes(_BusState before, _BusState after) {
    for (final edge in network._edgesFrom[before.stopId] ?? const []) {
      if (edge.routeId == before.routeId && edge.toStopId == after.stopId) {
        return edge.minutes;
      }
    }
    return 3;
  }

  JourneyLeg _walkLeg(GeoPlace from, GeoPlace to) {
    final distance = geoDistanceMeters(
      from.latitude,
      from.longitude,
      to.latitude,
      to.longitude,
    );
    return JourneyLeg(
      mode: JourneyMode.walk,
      from: from,
      to: to,
      minutes: math.max(1, (distance / 75).ceil()),
      distanceMeters: distance,
      fare: 0,
      instruction: 'เดิน ${distance.round()} ม.',
      colorValue: 0xFF6E6E73,
      points: [
        JourneyPoint(from.latitude, from.longitude),
        JourneyPoint(to.latitude, to.longitude),
      ],
    );
  }

  List<_StopDistance> _nearestStops(GeoPlace place, double maxMeters) {
    final result = <_StopDistance>[];
    for (final stop in network.stops.values) {
      final distance = geoDistanceMeters(
        place.latitude,
        place.longitude,
        stop.latitude,
        stop.longitude,
      );
      if (distance <= maxMeters &&
          (network.routesAtStop[stop.id]?.isNotEmpty ?? false)) {
        result.add(_StopDistance(stop, distance));
      }
    }
    result.sort((a, b) => a.distance.compareTo(b.distance));
    return result.take(8).toList();
  }

  static void _relax(
    _BusState current,
    _BusState next,
    double cost,
    Map<_BusState, double> distances,
    Map<_BusState, _BusState> previous,
    _MinQueue queue,
  ) {
    final candidate = distances[current]! + cost;
    if (candidate < (distances[next] ?? double.infinity)) {
      distances[next] = candidate;
      previous[next] = current;
      queue.add(_QueueEntry(next, candidate));
    }
  }
}

class _BusState {
  const _BusState(this.stopId, this.routeId);
  final String stopId;
  final String routeId;

  @override
  bool operator ==(Object other) =>
      other is _BusState && other.stopId == stopId && other.routeId == routeId;

  @override
  int get hashCode => Object.hash(stopId, routeId);
}

class _BusEdge {
  const _BusEdge({
    required this.routeId,
    required this.toStopId,
    required this.minutes,
  });
  final String routeId;
  final String toStopId;
  final int minutes;
}

class _WalkTransfer {
  const _WalkTransfer(this.toStopId, this.distanceMeters);
  final String toStopId;
  final double distanceMeters;
}

class _QueueEntry {
  const _QueueEntry(this.state, this.minutes);
  final _BusState state;
  final double minutes;
}

class _MinQueue {
  final List<_QueueEntry> _values = [];

  bool get isNotEmpty => _values.isNotEmpty;

  void add(_QueueEntry value) {
    _values.add(value);
    var index = _values.length - 1;
    while (index > 0) {
      final parent = (index - 1) ~/ 2;
      if (_values[parent].minutes <= value.minutes) break;
      _values[index] = _values[parent];
      index = parent;
    }
    _values[index] = value;
  }

  _QueueEntry removeFirst() {
    final first = _values.first;
    final last = _values.removeLast();
    if (_values.isEmpty) return first;
    var index = 0;
    while (true) {
      final left = index * 2 + 1;
      if (left >= _values.length) break;
      final right = left + 1;
      var child = left;
      if (right < _values.length &&
          _values[right].minutes < _values[left].minutes) {
        child = right;
      }
      if (_values[child].minutes >= last.minutes) break;
      _values[index] = _values[child];
      index = child;
    }
    _values[index] = last;
    return first;
  }
}

class _StopDistance {
  const _StopDistance(this.stop, this.distance);
  final BusStop stop;
  final double distance;
}
