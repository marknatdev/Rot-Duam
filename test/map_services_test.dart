import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rot_duam/domain/journey.dart';
import 'package:rot_duam/services/nominatim_service.dart';
import 'package:rot_duam/services/osrm_service.dart';

void main() {
  test('Nominatim parser keeps Bangkok results and creates place labels', () {
    final places = NominatimService.parseSearchResults([
      {
        'place_id': 123,
        'display_name': 'สยามพารากอน, ปทุมวัน, กรุงเทพมหานคร',
        'lat': '13.7463',
        'lon': '100.5347',
      },
      {
        'place_id': 456,
        'display_name': 'เชียงใหม่',
        'lat': '18.7883',
        'lon': '98.9853',
      },
    ]);

    expect(places, hasLength(1));
    expect(places.single.name, 'สยามพารากอน');
    expect(places.single.subtitle, contains('กรุงเทพมหานคร'));
  });

  test('OSRM parser exposes distance, duration and route geometry', () {
    final route = OsrmService.parseRoute({
      'code': 'Ok',
      'routes': [
        {
          'distance': 4200.5,
          'duration': 780.0,
          'geometry': {
            'coordinates': [
              [100.50, 13.75],
              [100.55, 13.77],
            ],
          },
        },
      ],
    });

    expect(route, isNotNull);
    expect(route!.distanceMeters, 4200.5);
    expect(route.minutes, 13);
    expect(route.points.last.longitude, 100.55);
  });

  test('OSRM parser rejects malformed route payloads safely', () {
    expect(
      OsrmService.parseRoute({
        'code': 'Ok',
        'routes': [
          {'distance': 1},
        ],
      }),
      isNull,
    );
  });

  test('OSRM parser rejects semantically invalid metrics and coordinates', () {
    Map<String, dynamic> payload({
      required num distance,
      required num duration,
      required num longitude,
      required num latitude,
    }) => {
      'code': 'Ok',
      'routes': [
        {
          'distance': distance,
          'duration': duration,
          'geometry': {
            'coordinates': [
              [longitude, latitude],
              [longitude, latitude],
            ],
          },
        },
      ],
    };

    expect(
      OsrmService.parseRoute(
        payload(distance: -1, duration: 60, longitude: 100.5, latitude: 13.7),
      ),
      isNull,
    );
    expect(
      OsrmService.parseRoute(
        payload(distance: 100, duration: -2, longitude: 100.5, latitude: 13.7),
      ),
      isNull,
    );
    expect(
      OsrmService.parseRoute(
        payload(distance: 100, duration: 60, longitude: 181, latitude: 13.7),
      ),
      isNull,
    );
    expect(
      OsrmService.parseRoute(
        payload(
          distance: double.infinity,
          duration: 60,
          longitude: 100.5,
          latitude: 13.7,
        ),
      ),
      isNull,
    );
  });

  test('Nominatim serializes requests across service instances', () async {
    final starts = <DateTime>[];
    final client = MockClient((_) async {
      starts.add(DateTime.now());
      return http.Response('[]', 200);
    });
    final first = NominatimService(
      client: client,
      endpointConfigUrl: null,
      minimumInterval: const Duration(milliseconds: 25),
    );
    final second = NominatimService(
      client: client,
      endpointConfigUrl: null,
      minimumInterval: const Duration(milliseconds: 25),
    );

    await Future.wait([first.search('Siam'), second.search('Asok')]);

    expect(starts, hasLength(2));
    expect(
      starts[1].difference(starts[0]),
      greaterThanOrEqualTo(const Duration(milliseconds: 20)),
    );
  });

  test('Nominatim endpoint can be switched through runtime config', () async {
    final requestedHosts = <String>[];
    final client = MockClient((request) async {
      requestedHosts.add(request.url.host);
      if (request.url.host == 'raw.githubusercontent.com') {
        return http.Response('{"nominatim":"https://geo.example.test"}', 200);
      }
      expect(request.url.host, 'geo.example.test');
      return http.Response('[]', 200);
    });
    final service = NominatimService(
      client: client,
      minimumInterval: Duration.zero,
    );

    await service.search('Siam');

    expect(requestedHosts, ['raw.githubusercontent.com', 'geo.example.test']);
  });

  test(
    'external map requests time out instead of leaving the UI waiting',
    () async {
      final slowClient = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        return http.Response('[]', 200);
      });
      final geocoder = NominatimService(
        client: slowClient,
        endpointConfigUrl: null,
        requestTimeout: const Duration(milliseconds: 1),
        minimumInterval: Duration.zero,
      );
      final roadRouter = OsrmService(
        client: slowClient,
        requestTimeout: const Duration(milliseconds: 1),
      );
      const origin = GeoPlace(
        id: 'o',
        name: 'O',
        latitude: 13.75,
        longitude: 100.50,
      );
      const destination = GeoPlace(
        id: 'd',
        name: 'D',
        latitude: 13.76,
        longitude: 100.51,
      );

      await expectLater(
        geocoder.search('Siam'),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        roadRouter.drivingRoute(origin, destination),
        throwsA(isA<TimeoutException>()),
      );
    },
  );
}
