import 'package:flutter_test/flutter_test.dart';
import 'package:rot_duam/domain/journey.dart';
import 'package:rot_duam/services/journey_request_coordinator.dart';
import 'package:rot_duam/services/osrm_service.dart';

void main() {
  const origin = GeoPlace(
    id: 'o',
    name: 'Origin',
    latitude: 13.75,
    longitude: 100.50,
  );
  const destination = GeoPlace(
    id: 'd',
    name: 'Destination',
    latitude: 13.76,
    longitude: 100.51,
  );
  const swappedOrigin = GeoPlace(
    id: 'd',
    name: 'Destination',
    latitude: 13.76,
    longitude: 100.51,
  );
  const road = RoadRoute(
    distanceMeters: 4200,
    minutes: 13,
    points: [JourneyPoint(13.75, 100.50), JourneyPoint(13.76, 100.51)],
  );

  test('stale road responses cannot update changed endpoints', () {
    final coordinator = JourneyRequestCoordinator();
    final request = coordinator.begin(origin, destination);

    coordinator.invalidate();

    expect(coordinator.accept(request, road), isFalse);
    expect(coordinator.roadFor(swappedOrigin, origin), isNull);
  });

  test('accepted road data survives local bus-network replanning', () {
    final coordinator = JourneyRequestCoordinator();
    final request = coordinator.begin(origin, destination);

    expect(coordinator.accept(request, road), isTrue);
    expect(coordinator.roadFor(origin, destination), same(road));
    expect(coordinator.roadFor(destination, origin), isNull);
  });
}
