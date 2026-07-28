import 'package:flutter_test/flutter_test.dart';
import 'package:rot_duam/domain/bus_planner.dart';
import 'package:rot_duam/domain/journey.dart';

void main() {
  final network = BusNetwork(
    stops: const {
      'a': BusStop(
        id: 'a',
        name: 'ป้าย A',
        latitude: 13.7500,
        longitude: 100.5000,
      ),
      'b': BusStop(
        id: 'b',
        name: 'ป้าย B',
        latitude: 13.7500,
        longitude: 100.5100,
      ),
      'c': BusStop(
        id: 'c',
        name: 'ป้าย C',
        latitude: 13.7500,
        longitude: 100.5200,
      ),
    },
    routes: const {
      '8': BusRoute(id: '8', shortName: '8', stopIds: ['a', 'b'], fare: 15),
      '15': BusRoute(id: '15', shortName: '15', stopIds: ['b', 'c'], fare: 15),
    },
  );

  test('bus network loads the compact asset format', () {
    final loaded = BusNetwork.fromJson({
      'stops': [
        ['a', 'ป้าย A', 13.75, 100.5],
        ['b', 'ป้าย B', 13.76, 100.51],
      ],
      'routes': [
        [
          'route-a',
          '8',
          'ตลาด A - ตลาด B',
          15,
          8,
          ['a', 'b'],
          [4],
        ],
      ],
    });

    expect(loaded.stops['a']!.name, 'ป้าย A');
    expect(loaded.routes['route-a']!.shortName, '8');
    expect(loaded.routes['route-a']!.segmentMinutes, [4]);
  });

  test('bus planner returns walk, bus transfer, and final walk legs', () {
    final result = BusPlanner(network).findFastestRoute(
      const GeoPlace(
        id: 'origin',
        name: 'ต้นทาง',
        latitude: 13.7500,
        longitude: 100.4998,
      ),
      const GeoPlace(
        id: 'destination',
        name: 'ปลายทาง',
        latitude: 13.7500,
        longitude: 100.5202,
      ),
      maxAccessMeters: 300,
    );

    expect(result, isNotNull);
    expect(result!.legs.map((leg) => leg.mode), [
      JourneyMode.walk,
      JourneyMode.bus,
      JourneyMode.bus,
      JourneyMode.walk,
    ]);
    expect(result.transferCount, 1);
    expect(result.totalFare, 30);
    expect(
      result.totalMinutes,
      result.legs.fold(0, (sum, leg) => sum + leg.minutes),
      reason: 'summary time must equal the leg times shown to the user',
    );
    expect(
      result.legs
          .where((leg) => leg.mode == JourneyMode.bus)
          .map((leg) => leg.minutes),
      [11, 15],
      reason: 'bus legs include initial/transfer waits and GTFS segment time',
    );
    expect(
      result.legs
          .where((leg) => leg.mode == JourneyMode.bus)
          .map((leg) => leg.serviceName),
      ['8', '15'],
    );
  });

  test('bus planner can transfer between nearby physical stops', () {
    final nearbyTransferNetwork = BusNetwork(
      stops: const {
        'a': BusStop(
          id: 'a',
          name: 'A',
          latitude: 13.7500,
          longitude: 100.5000,
        ),
        'b': BusStop(
          id: 'b',
          name: 'B ฝั่งหนึ่ง',
          latitude: 13.7500,
          longitude: 100.5100,
        ),
        'b2': BusStop(
          id: 'b2',
          name: 'B อีกฝั่ง',
          latitude: 13.7503,
          longitude: 100.5100,
        ),
        'c': BusStop(
          id: 'c',
          name: 'C',
          latitude: 13.7500,
          longitude: 100.5200,
        ),
      },
      routes: const {
        '8': BusRoute(id: '8', shortName: '8', stopIds: ['a', 'b']),
        '15': BusRoute(id: '15', shortName: '15', stopIds: ['b2', 'c']),
      },
    );

    final result = BusPlanner(nearbyTransferNetwork).findFastestRoute(
      const GeoPlace(
        id: 'o',
        name: 'O',
        latitude: 13.7500,
        longitude: 100.4998,
      ),
      const GeoPlace(
        id: 'd',
        name: 'D',
        latitude: 13.7500,
        longitude: 100.5202,
      ),
      maxAccessMeters: 300,
    );

    expect(result, isNotNull);
    expect(
      result!.legs.where((leg) => leg.mode == JourneyMode.bus),
      hasLength(2),
    );
  });

  test('bus planner does not offer a bus without riding any segment', () {
    final result = BusPlanner(network).findFastestRoute(
      const GeoPlace(
        id: 'near-a-1',
        name: 'Near A 1',
        latitude: 13.7500,
        longitude: 100.5000,
      ),
      const GeoPlace(
        id: 'near-a-2',
        name: 'Near A 2',
        latitude: 13.7501,
        longitude: 100.5001,
      ),
      maxAccessMeters: 300,
    );

    expect(result, isNull);
  });

  test('bus planner returns null when no stop is close enough', () {
    final result = BusPlanner(network).findFastestRoute(
      const GeoPlace(
        id: 'far',
        name: 'ไกล',
        latitude: 13.9000,
        longitude: 100.7000,
      ),
      const GeoPlace(
        id: 'destination',
        name: 'ปลายทาง',
        latitude: 13.7500,
        longitude: 100.5202,
      ),
      maxAccessMeters: 700,
    );

    expect(result, isNull);
  });
}
