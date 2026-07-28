enum RailOperator { bts, mrt, srt }

class Station {
  const Station({
    required this.id,
    required this.nameThai,
    required this.nameEnglish,
    required this.code,
    required this.latitude,
    required this.longitude,
    required this.lineIds,
  });

  final String id;
  final String nameThai;
  final String nameEnglish;
  final String code;
  final double latitude;
  final double longitude;
  final Set<String> lineIds;

  String get displayName => '$nameThai · $nameEnglish';
}

class RailLine {
  const RailLine({
    required this.id,
    required this.nameThai,
    required this.nameEnglish,
    required this.shortName,
    required this.operator,
    required this.colorValue,
    required this.paths,
    this.segmentMinutes = 2.5,
    this.averageWaitMinutes = 4,
  });

  final String id;
  final String nameThai;
  final String nameEnglish;
  final String shortName;
  final RailOperator operator;
  final int colorValue;
  final List<List<String>> paths;
  final double segmentMinutes;
  final double averageWaitMinutes;
}

class RailEdge {
  const RailEdge({
    required this.from,
    required this.to,
    required this.lineId,
    required this.minutes,
  });

  final String from;
  final String to;
  final String lineId;
  final double minutes;
}

class TransitNetwork {
  TransitNetwork({
    required List<Station> stations,
    required List<RailLine> lines,
  }) : stations = {for (final station in stations) station.id: station},
       lines = {for (final line in lines) line.id: line} {
    for (final line in lines) {
      for (final path in line.paths) {
        for (var index = 0; index < path.length - 1; index++) {
          final from = path[index];
          final to = path[index + 1];
          _edgesByStation
              .putIfAbsent(from, () => [])
              .add(
                RailEdge(
                  from: from,
                  to: to,
                  lineId: line.id,
                  minutes: line.segmentMinutes,
                ),
              );
          _edgesByStation
              .putIfAbsent(to, () => [])
              .add(
                RailEdge(
                  from: to,
                  to: from,
                  lineId: line.id,
                  minutes: line.segmentMinutes,
                ),
              );
        }
      }
    }
  }

  final Map<String, Station> stations;
  final Map<String, RailLine> lines;
  final Map<String, List<RailEdge>> _edgesByStation = {};

  List<RailEdge> edgesFrom(String stationId) =>
      List.unmodifiable(_edgesByStation[stationId] ?? const []);

  List<Station> searchStations(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return const [];
    final exactCodeMatches = stations.values
        .where((station) => station.code.toLowerCase() == normalized)
        .toList();
    if (exactCodeMatches.isNotEmpty) return exactCodeMatches;
    final results = stations.values.where((station) {
      return station.nameThai.toLowerCase().contains(normalized) ||
          station.nameEnglish.toLowerCase().contains(normalized) ||
          station.code.toLowerCase().contains(normalized);
    }).toList();
    results.sort((a, b) {
      final aStarts =
          a.nameThai.toLowerCase().startsWith(normalized) ||
          a.nameEnglish.toLowerCase().startsWith(normalized) ||
          a.code.toLowerCase().startsWith(normalized);
      final bStarts =
          b.nameThai.toLowerCase().startsWith(normalized) ||
          b.nameEnglish.toLowerCase().startsWith(normalized) ||
          b.code.toLowerCase().startsWith(normalized);
      if (aStarts != bStarts) return aStarts ? -1 : 1;
      return a.nameEnglish.compareTo(b.nameEnglish);
    });
    return results;
  }
}

class RouteLeg {
  const RouteLeg({
    required this.line,
    required this.stations,
    required this.minutes,
    required this.fare,
  });

  final RailLine line;
  final List<Station> stations;
  final int minutes;
  final int fare;

  Station get from => stations.first;
  Station get to => stations.last;
  int get stopCount => stations.length - 1;
}

class RoutePlan {
  const RoutePlan({
    required this.origin,
    required this.destination,
    required this.legs,
    required this.totalMinutes,
    required this.totalFare,
  });

  final Station origin;
  final Station destination;
  final List<RouteLeg> legs;
  final int totalMinutes;
  final int totalFare;

  int get transferCount => legs.isEmpty ? 0 : legs.length - 1;
  List<Station> get stationPath {
    if (legs.isEmpty) return [origin];
    final result = <Station>[];
    for (final leg in legs) {
      if (result.isEmpty) {
        result.addAll(leg.stations);
      } else {
        result.addAll(leg.stations.skip(1));
      }
    }
    return result;
  }
}
