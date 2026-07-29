import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/journey.dart';

const privacyNoticeVersion = '2026-07-28-v1';
const historyRetention = Duration(days: 90);

class PrivacySettings {
  const PrivacySettings({
    required this.analyticsEnabled,
    required this.historyEnabled,
    required this.favoritesEnabled,
    required this.noticeVersion,
    this.analyticsGrantedAt,
    this.historyGrantedAt,
    this.favoritesGrantedAt,
    this.updatedAt,
  });

  factory PrivacySettings.defaults() => const PrivacySettings(
    analyticsEnabled: false,
    historyEnabled: false,
    favoritesEnabled: false,
    noticeVersion: privacyNoticeVersion,
  );

  final bool analyticsEnabled;
  final bool historyEnabled;
  final bool favoritesEnabled;
  final String noticeVersion;
  final DateTime? analyticsGrantedAt;
  final DateTime? historyGrantedAt;
  final DateTime? favoritesGrantedAt;
  final DateTime? updatedAt;

  PrivacySettings copyWith({
    bool? analyticsEnabled,
    bool? historyEnabled,
    bool? favoritesEnabled,
    String? noticeVersion,
    DateTime? analyticsGrantedAt,
    DateTime? historyGrantedAt,
    DateTime? favoritesGrantedAt,
    DateTime? updatedAt,
  }) => PrivacySettings(
    analyticsEnabled: analyticsEnabled ?? this.analyticsEnabled,
    historyEnabled: historyEnabled ?? this.historyEnabled,
    favoritesEnabled: favoritesEnabled ?? this.favoritesEnabled,
    noticeVersion: noticeVersion ?? this.noticeVersion,
    analyticsGrantedAt: analyticsGrantedAt ?? this.analyticsGrantedAt,
    historyGrantedAt: historyGrantedAt ?? this.historyGrantedAt,
    favoritesGrantedAt: favoritesGrantedAt ?? this.favoritesGrantedAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'analyticsEnabled': analyticsEnabled,
    'historyEnabled': historyEnabled,
    'favoritesEnabled': favoritesEnabled,
    'noticeVersion': noticeVersion,
    'analyticsGrantedAt': analyticsGrantedAt?.toIso8601String(),
    'historyGrantedAt': historyGrantedAt?.toIso8601String(),
    'favoritesGrantedAt': favoritesGrantedAt?.toIso8601String(),
    'updatedAt': updatedAt?.toIso8601String(),
  };

  factory PrivacySettings.fromJson(Map<String, Object?> json) =>
      PrivacySettings(
        analyticsEnabled: json['analyticsEnabled'] == true,
        historyEnabled: json['historyEnabled'] == true,
        favoritesEnabled: json['favoritesEnabled'] == true,
        // Missing/invalid notice metadata must require fresh consent.
        noticeVersion: json['noticeVersion'] as String? ?? 'missing',
        analyticsGrantedAt: _date(json['analyticsGrantedAt']),
        historyGrantedAt: _date(json['historyGrantedAt']),
        favoritesGrantedAt: _date(json['favoritesGrantedAt']),
        updatedAt: _date(json['updatedAt']),
      );
}

class StoredRoute {
  const StoredRoute({
    required this.id,
    required this.origin,
    required this.destination,
    required this.title,
    required this.totalMinutes,
    required this.totalFare,
    required this.createdAt,
  });

  factory StoredRoute.fromPlan(
    JourneyPlan plan, {
    required DateTime createdAt,
  }) => StoredRoute(
    id: '${createdAt.microsecondsSinceEpoch}-${plan.origin.id}-${plan.destination.id}',
    origin: plan.origin,
    destination: plan.destination,
    title: plan.title,
    totalMinutes: plan.totalMinutes,
    totalFare: plan.totalFare,
    createdAt: createdAt,
  );

  final String id;
  final GeoPlace origin;
  final GeoPlace destination;
  final String title;
  final int totalMinutes;
  final int totalFare;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'origin': origin.toJson(),
    'destination': destination.toJson(),
    'title': title,
    'totalMinutes': totalMinutes,
    'totalFare': totalFare,
    'createdAt': createdAt.toIso8601String(),
  };

  factory StoredRoute.fromJson(Map<String, Object?> json) => StoredRoute(
    id: json['id']! as String,
    origin: _place(json['origin']! as Map<String, Object?>),
    destination: _place(json['destination']! as Map<String, Object?>),
    title: json['title']! as String,
    totalMinutes: json['totalMinutes']! as int,
    totalFare: json['totalFare']! as int,
    createdAt: DateTime.parse(json['createdAt']! as String),
  );
}

abstract class UserDataStore {
  Future<PrivacySettings> loadSettings();

  Future<void> saveSettings(PrivacySettings settings);

  Future<List<StoredRoute>> loadHistory();

  Future<void> saveHistory(List<StoredRoute> history);

  Future<List<StoredRoute>> loadFavorites();

  Future<void> saveFavorites(List<StoredRoute> favorites);

  Future<void> clearRoutes();
}

class MemoryUserDataStore implements UserDataStore {
  MemoryUserDataStore({
    PrivacySettings? settings,
    List<StoredRoute>? history,
    List<StoredRoute>? favorites,
  }) : settings = settings ?? PrivacySettings.defaults(),
       history = [...?history],
       favorites = [...?favorites];

  PrivacySettings settings;
  List<StoredRoute> history;
  List<StoredRoute> favorites;

  @override
  Future<void> clearRoutes() async {
    history = [];
    favorites = [];
  }

  @override
  Future<List<StoredRoute>> loadFavorites() async => [...favorites];

  @override
  Future<List<StoredRoute>> loadHistory() async => [...history];

  @override
  Future<PrivacySettings> loadSettings() async => settings;

  @override
  Future<void> saveFavorites(List<StoredRoute> favorites) async {
    this.favorites = [...favorites];
  }

  @override
  Future<void> saveHistory(List<StoredRoute> history) async {
    this.history = [...history];
  }

  @override
  Future<void> saveSettings(PrivacySettings settings) async {
    this.settings = settings;
  }
}

class SharedPreferencesUserDataStore implements UserDataStore {
  static const _settingsKey = 'privacy.settings.v1';
  static const _historyKey = 'privacy.history.v1';
  static const _favoritesKey = 'privacy.favorites.v1';

  Future<SharedPreferences> get _preferences => SharedPreferences.getInstance();

  @override
  Future<void> clearRoutes() async {
    final preferences = await _preferences;
    final historyRemoved = await preferences.remove(_historyKey);
    final favoritesRemoved = await preferences.remove(_favoritesKey);
    if (!historyRemoved || !favoritesRemoved) {
      throw StateError('Could not clear all locally stored routes.');
    }
  }

  @override
  Future<List<StoredRoute>> loadFavorites() => _loadRoutes(_favoritesKey);

  @override
  Future<List<StoredRoute>> loadHistory() => _loadRoutes(_historyKey);

  @override
  Future<PrivacySettings> loadSettings() async {
    final raw = (await _preferences).getString(_settingsKey);
    if (raw == null) return PrivacySettings.defaults();
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return PrivacySettings.defaults();
      return PrivacySettings.fromJson(json.cast<String, Object?>());
    } on FormatException {
      return PrivacySettings.defaults();
    } on TypeError {
      return PrivacySettings.defaults();
    }
  }

  @override
  Future<void> saveFavorites(List<StoredRoute> favorites) =>
      _saveRoutes(_favoritesKey, favorites);

  @override
  Future<void> saveHistory(List<StoredRoute> history) =>
      _saveRoutes(_historyKey, history);

  @override
  Future<void> saveSettings(PrivacySettings settings) async {
    final saved = await (await _preferences).setString(
      _settingsKey,
      jsonEncode(settings.toJson()),
    );
    if (!saved) throw StateError('Could not persist privacy settings.');
  }

  Future<List<StoredRoute>> _loadRoutes(String key) async {
    final raw = (await _preferences).getString(key);
    if (raw == null) return [];
    try {
      final json = jsonDecode(raw);
      if (json is! List) return [];
      return json
          .whereType<Map>()
          .map((item) => StoredRoute.fromJson(item.cast<String, Object?>()))
          .toList(growable: false);
    } on FormatException {
      return [];
    } on TypeError {
      return [];
    }
  }

  Future<void> _saveRoutes(String key, List<StoredRoute> routes) async {
    final saved = await (await _preferences).setString(
      key,
      jsonEncode(routes.map((route) => route.toJson()).toList()),
    );
    if (!saved) throw StateError('Could not persist locally stored routes.');
  }
}

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

GeoPlace _place(Map<String, Object?> json) => GeoPlace(
  id: json['id']! as String,
  name: json['name']! as String,
  subtitle: json['subtitle'] as String?,
  latitude: (json['lat']! as num).toDouble(),
  longitude: (json['lon']! as num).toDouble(),
);
