import 'dart:convert';

import '../domain/journey.dart';
import 'user_data_store.dart';

abstract class TelemetryClient {
  Future<void> setCollectionEnabled(bool enabled);

  Future<void> logEvent(String name, Map<String, Object> parameters);

  Future<void> resetAnalyticsData();
}

class PrivacyController {
  PrivacyController({
    required UserDataStore store,
    required TelemetryClient telemetry,
    DateTime Function()? now,
  }) : _store = store,
       _telemetry = telemetry,
       _now = now ?? DateTime.now;

  final UserDataStore _store;
  final TelemetryClient _telemetry;
  final DateTime Function() _now;

  PrivacySettings _settings = PrivacySettings.defaults();
  List<StoredRoute> _history = [];
  List<StoredRoute> _favorites = [];

  PrivacySettings get settings => _settings;
  List<StoredRoute> get history => List.unmodifiable(_history);
  List<StoredRoute> get favorites => List.unmodifiable(_favorites);

  Future<void> initialize() async {
    try {
      await _initialize();
    } catch (error, stackTrace) {
      // An incomplete initialization must not leave any optional purpose on.
      _settings = PrivacySettings.defaults();
      _history = [];
      _favorites = [];
      try {
        await _telemetry.setCollectionEnabled(false);
      } catch (_) {
        // Preserve the original error while keeping the in-app gate denied.
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> _initialize() async {
    try {
      _settings = await _store.loadSettings();
    } catch (_) {
      // Fail closed if local preferences are unavailable or malformed.
      _settings = PrivacySettings.defaults();
    }

    if (_settings.noticeVersion != privacyNoticeVersion) {
      final analyticsWasEnabled = _settings.analyticsEnabled;
      _settings = PrivacySettings.defaults().copyWith(updatedAt: _now());
      await _telemetry.setCollectionEnabled(false);
      if (analyticsWasEnabled) await _telemetry.resetAnalyticsData();
      await _store.saveSettings(_settings);
    } else {
      await _telemetry.setCollectionEnabled(_settings.analyticsEnabled);
    }

    try {
      _history = await _store.loadHistory();
    } catch (_) {
      _history = [];
    }
    try {
      _favorites = await _store.loadFavorites();
    } catch (_) {
      _favorites = [];
    }

    await _pruneExpiredHistory();
  }

  Future<void> updateAnalyticsConsent(bool enabled) async {
    final timestamp = _now();
    final analyticsWasEnabled = _settings.analyticsEnabled;
    final nextSettings = _settings.copyWith(
      analyticsEnabled: enabled,
      analyticsGrantedAt: enabled ? timestamp : _settings.analyticsGrantedAt,
      noticeVersion: privacyNoticeVersion,
      updatedAt: timestamp,
    );

    if (enabled) {
      await _store.saveSettings(nextSettings);
      _settings = nextSettings;
      await _telemetry.setCollectionEnabled(true);
      return;
    }

    // Revoke the in-memory gate immediately, then attempt persistence and SDK
    // shutdown independently so either failure cannot skip the other safeguard.
    _settings = nextSettings;
    Object? failure;
    StackTrace? failureStack;
    try {
      await _store.saveSettings(nextSettings);
    } catch (error, stackTrace) {
      failure = error;
      failureStack = stackTrace;
    }
    try {
      await _telemetry.setCollectionEnabled(false);
      if (analyticsWasEnabled) await _telemetry.resetAnalyticsData();
    } catch (error, stackTrace) {
      failure ??= error;
      failureStack ??= stackTrace;
    }
    if (failure != null) {
      Error.throwWithStackTrace(failure, failureStack!);
    }
  }

  Future<void> updateHistoryConsent(bool enabled) async {
    final timestamp = _now();
    _settings = _settings.copyWith(
      historyEnabled: enabled,
      historyGrantedAt: enabled ? timestamp : _settings.historyGrantedAt,
      noticeVersion: privacyNoticeVersion,
      updatedAt: timestamp,
    );
    await _store.saveSettings(_settings);
  }

  Future<void> updateFavoritesConsent(bool enabled) async {
    final timestamp = _now();
    _settings = _settings.copyWith(
      favoritesEnabled: enabled,
      favoritesGrantedAt: enabled ? timestamp : _settings.favoritesGrantedAt,
      noticeVersion: privacyNoticeVersion,
      updatedAt: timestamp,
    );
    await _store.saveSettings(_settings);
  }

  Future<void> recordPlannedJourney(
    JourneyPlan plan, {
    int alternativeCount = 1,
  }) async {
    final timestamp = _now();
    if (_settings.historyEnabled) {
      _history = [
        StoredRoute.fromPlan(plan, createdAt: timestamp),
        ..._history,
      ];
      await _pruneExpiredHistory();
      if (_history.length > 100) {
        _history = _history.take(100).toList(growable: false);
      }
      await _store.saveHistory(_history);
    }

    if (_settings.analyticsEnabled) {
      final modes = plan.legs.map((leg) => leg.mode).toSet();
      await _telemetry.logEvent('route_planned', {
        'alternative_count': alternativeCount,
        'has_bus': modes.contains(JourneyMode.bus) ? 1 : 0,
        'has_rail':
            modes.any(
              (mode) =>
                  mode == JourneyMode.bts ||
                  mode == JourneyMode.mrt ||
                  mode == JourneyMode.srt,
            )
            ? 1
            : 0,
        'has_taxi':
            modes.any(
              (mode) =>
                  mode == JourneyMode.taxi || mode == JourneyMode.rideHailing,
            )
            ? 1
            : 0,
      });
    }
  }

  Future<bool> saveFavorite(JourneyPlan plan) async {
    if (!_settings.favoritesEnabled) return false;
    final route = StoredRoute.fromPlan(plan, createdAt: _now());
    _favorites = [
      route,
      ..._favorites.where(
        (saved) =>
            saved.origin.id != route.origin.id ||
            saved.destination.id != route.destination.id,
      ),
    ].take(50).toList(growable: false);
    await _store.saveFavorites(_favorites);
    return true;
  }

  Future<void> deleteRoute(String id, {required bool favorite}) async {
    if (favorite) {
      _favorites = _favorites.where((route) => route.id != id).toList();
      await _store.saveFavorites(_favorites);
    } else {
      _history = _history.where((route) => route.id != id).toList();
      await _store.saveHistory(_history);
    }
  }

  Future<void> deleteAllLocalData() async {
    _history = [];
    _favorites = [];
    await _store.clearRoutes();
  }

  String exportJson() => const JsonEncoder.withIndent('  ').convert({
    'noticeVersion': privacyNoticeVersion,
    'exportedAt': _now().toUtc().toIso8601String(),
    'consent': _settings.toJson(),
    'history': _history.map((route) => route.toJson()).toList(),
    'favorites': _favorites.map((route) => route.toJson()).toList(),
    'telemetryNote':
        'Firebase Analytics events are not included in this local export. '
        'Rot Duam does not send place names, search text, or trip coordinates '
        'in custom analytics events.',
  });

  Future<void> _pruneExpiredHistory() async {
    final now = _now();
    final cutoff = now.subtract(historyRetention);
    final retained = _history
        .where(
          (route) =>
              !route.createdAt.isBefore(cutoff) &&
              !route.createdAt.isAfter(now),
        )
        .toList(growable: false);
    if (retained.length != _history.length) {
      _history = retained;
      await _store.saveHistory(_history);
    }
  }
}
