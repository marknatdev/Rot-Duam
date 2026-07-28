import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rot_duam/data/bangkok_bus_data.dart';
import 'package:rot_duam/domain/bus_planner.dart';
import 'package:rot_duam/domain/journey.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bundled Bangkok bus graph can be loaded', () async {
    final network = await BangkokBusData.load();

    expect(network.stops.length, greaterThan(3000));
    expect(network.routes.length, greaterThan(300));
    for (final route in network.routes.values) {
      expect(
        route.stopIds.toSet().length,
        route.stopIds.length,
        reason: 'route ${route.id} must not repeat a stop in one pattern',
      );
    }
  });

  test('bundled bus data carries source and CC BY attribution', () async {
    final raw = await rootBundle.loadString('assets/bangkok_bus_network.json');
    final metadata =
        (jsonDecode(raw) as Map<String, dynamic>)['metadata']
            as Map<String, dynamic>;

    expect(metadata['license'], 'CC-BY-4.0');
    expect(metadata['source'], 'https://namtang-api.otp.go.th/opendata');
    expect(metadata['routePatternTransform'], contains('repeated'));
  });

  test(
    'real bundled graph plans a Bangkok bus journey within the test budget',
    () async {
      final network = await BangkokBusData.load();
      final plan = BusPlanner(network).findFastestRoute(
        const GeoPlace(
          id: 'victory',
          name: 'Victory Monument',
          latitude: 13.7649,
          longitude: 100.5383,
        ),
        const GeoPlace(
          id: 'siam',
          name: 'Siam',
          latitude: 13.7463,
          longitude: 100.5347,
        ),
      );

      expect(plan, isNotNull);
      expect(plan!.legs.any((leg) => leg.mode == JourneyMode.bus), isTrue);
    },
    timeout: const Timeout(Duration(seconds: 10)),
  );
}
