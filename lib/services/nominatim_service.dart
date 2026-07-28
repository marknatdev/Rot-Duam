import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../domain/journey.dart';

class NominatimService {
  NominatimService({
    http.Client? client,
    this.baseUrl = const String.fromEnvironment(
      'ROT_DUAM_NOMINATIM_URL',
      defaultValue: 'https://nominatim.openstreetmap.org',
    ),
    this.endpointConfigUrl =
        'https://raw.githubusercontent.com/marknatdev/Rot-Duam/main/config/public-services.json',
    this.requestTimeout = const Duration(seconds: 12),
    this.minimumInterval = const Duration(seconds: 1),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  static Future<void> _globalRequestQueue = Future<void>.value();
  static DateTime? _lastGlobalRequest;

  final http.Client _client;
  final bool _ownsClient;
  final String baseUrl;
  final String? endpointConfigUrl;
  final Duration requestTimeout;
  final Duration minimumInterval;
  final Map<String, List<GeoPlace>> _cache = {};
  Future<String>? _resolvedBaseUrl;

  Future<List<GeoPlace>> search(String query) async {
    final normalized = query.trim();
    if (normalized.length < 2) return const [];
    final cached = _cache[normalized.toLowerCase()];
    if (cached != null) return cached;

    final endpoint = await (_resolvedBaseUrl ??= _resolveBaseUrl());
    final uri = Uri.parse('$endpoint/search').replace(
      queryParameters: {
        'q': '$normalized, กรุงเทพมหานคร',
        'format': 'jsonv2',
        'addressdetails': '1',
        'limit': '8',
        'countrycodes': 'th',
        'viewbox': '99.90,14.30,100.95,13.45',
        'bounded': '1',
        'accept-language': 'th,en',
      },
    );
    final response = await _scheduledGet(uri);
    if (response.statusCode != 200) {
      throw StateError('ค้นหาสถานที่ไม่สำเร็จ (${response.statusCode})');
    }
    final decoded = jsonDecode(response.body) as List<dynamic>;
    final places = parseSearchResults(decoded);
    _cache[normalized.toLowerCase()] = places;
    return places;
  }

  Future<String> _resolveBaseUrl() async {
    final configUrl = endpointConfigUrl;
    if (configUrl == null || configUrl.isEmpty) return baseUrl;
    try {
      final response = await _client
          .get(
            Uri.parse(configUrl),
            headers: {
              'Accept': 'application/json',
              if (!kIsWeb)
                'User-Agent': 'RotDuam/2.0 (github.com/marknatdev/Rot-Duam)',
            },
          )
          .timeout(const Duration(seconds: 4));
      if (response.statusCode != 200) return baseUrl;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return baseUrl;
      final candidate = decoded['nominatim'];
      if (candidate is! String) return baseUrl;
      final uri = Uri.tryParse(candidate);
      if (uri == null ||
          !uri.hasScheme ||
          !uri.hasAuthority ||
          (uri.scheme != 'https' &&
              uri.host != 'localhost' &&
              uri.host != '127.0.0.1')) {
        return baseUrl;
      }
      return candidate.replaceAll(RegExp(r'/$'), '');
    } catch (_) {
      return baseUrl;
    }
  }

  Future<http.Response> _scheduledGet(Uri uri) {
    final completer = Completer<http.Response>();
    _globalRequestQueue = _globalRequestQueue.then((_) async {
      final last = _lastGlobalRequest;
      if (last != null) {
        final wait = minimumInterval - DateTime.now().difference(last);
        if (wait > Duration.zero) await Future<void>.delayed(wait);
      }
      try {
        final response = await _client
            .get(
              uri,
              headers: {
                'Accept': 'application/json',
                'Accept-Language': 'th,en;q=0.8',
                if (!kIsWeb)
                  'User-Agent': 'RotDuam/2.0 (github.com/marknatdev/Rot-Duam)',
              },
            )
            .timeout(requestTimeout);
        completer.complete(response);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        _lastGlobalRequest = DateTime.now();
      }
    });
    return completer.future;
  }

  void close() {
    if (_ownsClient) _client.close();
  }

  static List<GeoPlace> parseSearchResults(List<dynamic> values) {
    final result = <GeoPlace>[];
    for (final raw in values) {
      final value = raw as Map<String, dynamic>;
      final latitude = double.tryParse('${value['lat']}');
      final longitude = double.tryParse('${value['lon']}');
      if (latitude == null ||
          longitude == null ||
          !BangkokBounds.contains(latitude, longitude)) {
        continue;
      }
      final displayName = '${value['display_name'] ?? 'จุดหมาย'}';
      final parts = displayName.split(',').map((part) => part.trim()).toList();
      result.add(
        GeoPlace(
          id: 'osm-${value['place_id']}',
          name: parts.first,
          subtitle: parts.skip(1).join(', '),
          latitude: latitude,
          longitude: longitude,
        ),
      );
    }
    return result;
  }
}

abstract final class BangkokBounds {
  static bool contains(double latitude, double longitude) =>
      latitude >= 13.45 &&
      latitude <= 14.30 &&
      longitude >= 99.90 &&
      longitude <= 100.95;
}
