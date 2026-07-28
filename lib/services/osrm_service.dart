import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../domain/journey.dart';

class RoadRoute {
  const RoadRoute({
    required this.distanceMeters,
    required this.minutes,
    required this.points,
  });

  final double distanceMeters;
  final int minutes;
  final List<JourneyPoint> points;
}

class OsrmService {
  OsrmService({
    http.Client? client,
    this.baseUrl = const String.fromEnvironment(
      'ROT_DUAM_OSRM_URL',
      defaultValue: 'https://router.project-osrm.org',
    ),
    this.requestTimeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;
  final String baseUrl;
  final Duration requestTimeout;

  Future<RoadRoute?> drivingRoute(GeoPlace origin, GeoPlace destination) async {
    final coordinates =
        '${origin.longitude},${origin.latitude};${destination.longitude},${destination.latitude}';
    final uri = Uri.parse('$baseUrl/route/v1/driving/$coordinates').replace(
      queryParameters: {
        'overview': 'full',
        'geometries': 'geojson',
        'steps': 'false',
      },
    );
    final response = await _client
        .get(
          uri,
          headers: {
            'Accept': 'application/json',
            'X-Application': 'RotDuam/2.0',
            if (!kIsWeb)
              'User-Agent': 'RotDuam/2.0 (github.com/marknatdev/Rot-Duam)',
          },
        )
        .timeout(requestTimeout);
    if (response.statusCode != 200) return null;
    return parseRoute(jsonDecode(response.body) as Map<String, dynamic>);
  }

  void close() {
    if (_ownsClient) _client.close();
  }

  static RoadRoute? parseRoute(Map<String, dynamic> value) {
    try {
      if (value['code'] != 'Ok') return null;
      final routes = value['routes'] as List<dynamic>?;
      if (routes == null || routes.isEmpty) return null;
      final route = routes.first as Map<String, dynamic>;
      final distance = route['distance'] as num?;
      final duration = route['duration'] as num?;
      final geometry = route['geometry'] as Map<String, dynamic>?;
      final coordinates = geometry?['coordinates'] as List<dynamic>?;
      if (distance == null ||
          duration == null ||
          coordinates == null ||
          coordinates.length < 2) {
        return null;
      }
      final distanceMeters = distance.toDouble();
      final durationSeconds = duration.toDouble();
      if (!distanceMeters.isFinite ||
          distanceMeters < 0 ||
          !durationSeconds.isFinite ||
          durationSeconds < 0) {
        return null;
      }
      final points = <JourneyPoint>[];
      for (final raw in coordinates) {
        final pair = raw as List<dynamic>;
        if (pair.length < 2 || pair[0] is! num || pair[1] is! num) return null;
        final longitude = (pair[0] as num).toDouble();
        final latitude = (pair[1] as num).toDouble();
        if (!longitude.isFinite ||
            longitude < -180 ||
            longitude > 180 ||
            !latitude.isFinite ||
            latitude < -90 ||
            latitude > 90) {
          return null;
        }
        points.add(JourneyPoint(latitude, longitude));
      }
      return RoadRoute(
        distanceMeters: distanceMeters,
        minutes: (durationSeconds / 60).ceil(),
        points: points,
      );
    } on Object {
      return null;
    }
  }
}
