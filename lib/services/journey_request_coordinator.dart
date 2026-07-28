import '../domain/journey.dart';
import 'osrm_service.dart';

class JourneyRequest {
  const JourneyRequest({
    required this.generation,
    required this.origin,
    required this.destination,
  });

  final int generation;
  final GeoPlace origin;
  final GeoPlace destination;
}

class JourneyRequestCoordinator {
  int _generation = 0;
  GeoPlace? _roadOrigin;
  GeoPlace? _roadDestination;
  RoadRoute? _road;

  JourneyRequest begin(GeoPlace origin, GeoPlace destination) => JourneyRequest(
    generation: ++_generation,
    origin: origin,
    destination: destination,
  );

  void invalidate() {
    _generation++;
    _roadOrigin = null;
    _roadDestination = null;
    _road = null;
  }

  bool isCurrent(JourneyRequest request) => request.generation == _generation;

  bool accept(JourneyRequest request, RoadRoute? road) {
    if (!isCurrent(request)) return false;
    _roadOrigin = request.origin;
    _roadDestination = request.destination;
    _road = road;
    return true;
  }

  RoadRoute? roadFor(GeoPlace origin, GeoPlace destination) {
    if (_samePoint(origin, _roadOrigin) &&
        _samePoint(destination, _roadDestination)) {
      return _road;
    }
    return null;
  }

  static bool _samePoint(GeoPlace place, GeoPlace? other) =>
      other != null &&
      place.latitude == other.latitude &&
      place.longitude == other.longitude;
}
