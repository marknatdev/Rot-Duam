export 'models.dart';

import 'dart:math' as math;

import 'fare_policy.dart';
import 'models.dart';

class RoutePlanner {
  const RoutePlanner(this.network);

  final TransitNetwork network;

  RoutePlan? findFastestRoute(String originId, String destinationId) {
    final origin = network.stations[originId];
    final destination = network.stations[destinationId];
    if (origin == null || destination == null) return null;
    if (originId == destinationId) {
      return RoutePlan(
        origin: origin,
        destination: destination,
        legs: const [],
        totalMinutes: 0,
        totalFare: 0,
      );
    }

    final distances = <_State, double>{};
    final previous = <_State, _State>{};
    final queue = <_QueueEntry>[];

    for (final lineId in origin.lineIds) {
      final state = _State(originId, lineId);
      final wait = network.lines[lineId]!.averageWaitMinutes;
      distances[state] = wait;
      queue.add(_QueueEntry(state, wait));
    }

    _State? winner;
    while (queue.isNotEmpty) {
      queue.sort((a, b) => a.minutes.compareTo(b.minutes));
      final currentEntry = queue.removeAt(0);
      final current = currentEntry.state;
      if (currentEntry.minutes > (distances[current] ?? double.infinity)) {
        continue;
      }
      if (current.stationId == destinationId) {
        winner = current;
        break;
      }

      for (final edge in network.edgesFrom(current.stationId)) {
        if (edge.lineId != current.lineId) continue;
        final next = _State(edge.to, current.lineId);
        _relax(current, next, edge.minutes, distances, previous, queue);
      }

      final station = network.stations[current.stationId]!;
      for (final nextLineId in station.lineIds) {
        if (nextLineId == current.lineId) continue;
        final next = _State(current.stationId, nextLineId);
        final nextLine = network.lines[nextLineId]!;
        final transferMinutes = 5 + nextLine.averageWaitMinutes / 2;
        _relax(current, next, transferMinutes, distances, previous, queue);
      }
    }

    if (winner == null) return null;
    final states = <_State>[winner];
    while (previous.containsKey(states.last)) {
      states.add(previous[states.last]!);
    }
    final orderedStates = states.reversed.toList();
    final rawLegs = _buildRawLegs(orderedStates);
    final fares = _faresFor(rawLegs);
    final legs = <RouteLeg>[];
    for (var index = 0; index < rawLegs.length; index++) {
      final raw = rawLegs[index];
      legs.add(
        RouteLeg(
          line: network.lines[raw.lineId]!,
          stations: raw.stationIds.map((id) => network.stations[id]!).toList(),
          minutes: math.max(
            1,
            (raw.stopCount * network.lines[raw.lineId]!.segmentMinutes).round(),
          ),
          fare: fares[index],
        ),
      );
    }

    return RoutePlan(
      origin: origin,
      destination: destination,
      legs: legs,
      totalMinutes: (distances[winner] ?? 0).round(),
      totalFare: fares.fold(0, (sum, fare) => sum + fare),
    );
  }

  static void _relax(
    _State current,
    _State next,
    double cost,
    Map<_State, double> distances,
    Map<_State, _State> previous,
    List<_QueueEntry> queue,
  ) {
    final candidate = distances[current]! + cost;
    if (candidate < (distances[next] ?? double.infinity)) {
      distances[next] = candidate;
      previous[next] = current;
      queue.add(_QueueEntry(next, candidate));
    }
  }

  List<_RawLeg> _buildRawLegs(List<_State> states) {
    final result = <_RawLeg>[];
    _RawLeg? current;
    for (var index = 1; index < states.length; index++) {
      final before = states[index - 1];
      final after = states[index];
      if (before.stationId == after.stationId) continue;
      if (current == null || current.lineId != after.lineId) {
        if (current != null) result.add(current);
        current = _RawLeg(after.lineId, [before.stationId, after.stationId]);
      } else {
        current.stationIds.add(after.stationId);
      }
    }
    if (current != null) result.add(current);
    return result;
  }

  List<int> _faresFor(List<_RawLeg> legs) {
    final fares = List<int>.filled(legs.length, 0);
    var index = 0;
    while (index < legs.length) {
      final operator = network.lines[legs[index].lineId]!.operator;
      var end = index;
      var stops = 0;
      while (end < legs.length &&
          network.lines[legs[end].lineId]!.operator == operator) {
        stops += legs[end].stopCount;
        end++;
      }
      fares[index] = FarePolicy.forOperator(operator).fareForStops(stops);
      index = end;
    }
    return fares;
  }
}

class _State {
  const _State(this.stationId, this.lineId);
  final String stationId;
  final String lineId;

  @override
  bool operator ==(Object other) =>
      other is _State && other.stationId == stationId && other.lineId == lineId;

  @override
  int get hashCode => Object.hash(stationId, lineId);
}

class _QueueEntry {
  const _QueueEntry(this.state, this.minutes);
  final _State state;
  final double minutes;
}

class _RawLeg {
  _RawLeg(this.lineId, this.stationIds);
  final String lineId;
  final List<String> stationIds;
  int get stopCount => stationIds.length - 1;
}
