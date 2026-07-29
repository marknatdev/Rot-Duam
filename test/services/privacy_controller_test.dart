import 'package:flutter_test/flutter_test.dart';
import 'package:rot_duam/domain/journey.dart';
import 'package:rot_duam/services/privacy_controller.dart';
import 'package:rot_duam/services/user_data_store.dart';

void main() {
  group('PrivacyController', () {
    test(
      'keeps every optional purpose off until separately accepted',
      () async {
        final store = MemoryUserDataStore();
        final telemetry = RecordingTelemetryClient();
        final controller = PrivacyController(
          store: store,
          telemetry: telemetry,
          now: () => DateTime.utc(2026, 7, 28),
        );

        await controller.initialize();
        await controller.recordPlannedJourney(_plan());
        final favoriteSaved = await controller.saveFavorite(_plan());

        expect(controller.settings.analyticsEnabled, isFalse);
        expect(controller.settings.historyEnabled, isFalse);
        expect(controller.settings.favoritesEnabled, isFalse);
        expect(telemetry.enabledChanges, [false]);
        expect(telemetry.events, isEmpty);
        expect(store.history, isEmpty);
        expect(store.favorites, isEmpty);
        expect(favoriteSaved, isFalse);
      },
    );

    test(
      'records each consent purpose independently and supports withdrawal',
      () async {
        final store = MemoryUserDataStore();
        final telemetry = RecordingTelemetryClient();
        final now = DateTime.utc(2026, 7, 28, 12, 30);
        final controller = PrivacyController(
          store: store,
          telemetry: telemetry,
          now: () => now,
        );

        await controller.initialize();
        await controller.updateHistoryConsent(true);
        await controller.recordPlannedJourney(_plan());

        expect(store.history, hasLength(1));
        expect(store.favorites, isEmpty);
        expect(telemetry.events, isEmpty);
        expect(controller.settings.historyGrantedAt, now);
        expect(controller.settings.noticeVersion, privacyNoticeVersion);

        await controller.updateAnalyticsConsent(true);
        await controller.recordPlannedJourney(_plan());

        expect(telemetry.enabledChanges, [false, true]);
        expect(telemetry.events, hasLength(1));
        expect(telemetry.events.single.name, 'route_planned');
        expect(
          telemetry.events.single.parameters.keys,
          containsAll(<String>[
            'alternative_count',
            'has_bus',
            'has_rail',
            'has_taxi',
          ]),
        );
        expect(
          telemetry.events.single.parameters.keys,
          isNot(
            contains(anyOf('latitude', 'longitude', 'origin', 'destination')),
          ),
        );

        await controller.updateAnalyticsConsent(false);

        expect(telemetry.enabledChanges, [false, true, false]);
        expect(telemetry.resetCount, 1);
        expect(controller.settings.analyticsEnabled, isFalse);
        expect(controller.settings.historyEnabled, isTrue);
      },
    );

    test(
      'keeps favorites until deletion and prunes history after 90 days',
      () async {
        final now = DateTime.utc(2026, 7, 28);
        final old = StoredRoute.fromPlan(
          _plan(),
          createdAt: now.subtract(const Duration(days: 91)),
        );
        final recent = StoredRoute.fromPlan(
          _plan(),
          createdAt: now.subtract(const Duration(days: 4)),
        );
        final future = StoredRoute.fromPlan(
          _plan(),
          createdAt: now.add(const Duration(days: 1)),
        );
        final store = MemoryUserDataStore(
          settings: PrivacySettings.defaults().copyWith(
            historyEnabled: true,
            historyGrantedAt: now.subtract(const Duration(days: 100)),
            favoritesEnabled: true,
            favoritesGrantedAt: now.subtract(const Duration(days: 100)),
          ),
          history: [old, recent, future],
          favorites: [old],
        );
        final controller = PrivacyController(
          store: store,
          telemetry: RecordingTelemetryClient(),
          now: () => now,
        );

        await controller.initialize();

        expect(controller.history, [recent]);
        expect(controller.favorites, [old]);

        await controller.deleteAllLocalData();

        expect(controller.history, isEmpty);
        expect(controller.favorites, isEmpty);
        expect(controller.settings.historyEnabled, isTrue);
        expect(controller.settings.favoritesEnabled, isTrue);
      },
    );
  });

  test('material notice changes require fresh consent', () async {
    final store = MemoryUserDataStore(
      settings: PrivacySettings.defaults().copyWith(
        analyticsEnabled: true,
        historyEnabled: true,
        favoritesEnabled: true,
        noticeVersion: 'old-notice',
      ),
    );
    final telemetry = RecordingTelemetryClient();
    final controller = PrivacyController(
      store: store,
      telemetry: telemetry,
      now: () => DateTime.utc(2026, 7, 28),
    );

    await controller.initialize();

    expect(controller.settings.analyticsEnabled, isFalse);
    expect(controller.settings.historyEnabled, isFalse);
    expect(controller.settings.favoritesEnabled, isFalse);
    expect(controller.settings.noticeVersion, privacyNoticeVersion);
    expect(telemetry.enabledChanges, [false]);
    expect(telemetry.resetCount, 1);
  });

  test(
    'does not initialize analytics reset for previously denied notice',
    () async {
      final store = MemoryUserDataStore(
        settings: PrivacySettings.defaults().copyWith(
          noticeVersion: 'old-notice',
        ),
      );
      final telemetry = RecordingTelemetryClient();
      final controller = PrivacyController(
        store: store,
        telemetry: telemetry,
        now: () => DateTime.utc(2026, 7, 28),
      );

      await controller.initialize();

      expect(telemetry.enabledChanges, [false]);
      expect(telemetry.resetCount, 0);
    },
  );

  test('withdrawal persists even when the SDK reset fails', () async {
    final store = MemoryUserDataStore(
      settings: PrivacySettings.defaults().copyWith(analyticsEnabled: true),
    );
    final telemetry = ThrowingResetTelemetryClient();
    final controller = PrivacyController(store: store, telemetry: telemetry);
    await controller.initialize();

    await expectLater(
      controller.updateAnalyticsConsent(false),
      throwsUnsupportedError,
    );

    expect(controller.settings.analyticsEnabled, isFalse);
    expect(store.settings.analyticsEnabled, isFalse);
    expect(telemetry.enabledChanges, [true, false]);
  });

  test('initialization errors revoke every in-app purpose', () async {
    final store = MemoryUserDataStore(
      settings: PrivacySettings.defaults().copyWith(
        analyticsEnabled: true,
        historyEnabled: true,
        favoritesEnabled: true,
      ),
    );
    final telemetry = ThrowingEnableTelemetryClient();
    final controller = PrivacyController(store: store, telemetry: telemetry);

    await expectLater(controller.initialize(), throwsStateError);

    expect(controller.settings.analyticsEnabled, isFalse);
    expect(controller.settings.historyEnabled, isFalse);
    expect(controller.settings.favoritesEnabled, isFalse);
    expect(telemetry.enabledChanges, [true, false]);
  });

  test('missing notice metadata requires fresh consent', () {
    final settings = PrivacySettings.fromJson({
      'analyticsEnabled': true,
      'historyEnabled': true,
      'favoritesEnabled': true,
    });

    expect(settings.noticeVersion, isNot(privacyNoticeVersion));
  });
}

JourneyPlan _plan() {
  const origin = GeoPlace(
    id: 'origin',
    name: 'อนุสาวรีย์ชัยสมรภูมิ',
    latitude: 13.7649,
    longitude: 100.5383,
  );
  const destination = GeoPlace(
    id: 'destination',
    name: 'สถานีอโศก',
    latitude: 13.7370,
    longitude: 100.5604,
  );
  return const JourneyPlan(
    kind: JourneyKind.fastest,
    title: 'เร็วที่สุด',
    origin: origin,
    destination: destination,
    legs: [
      JourneyLeg(
        mode: JourneyMode.bts,
        from: origin,
        to: destination,
        minutes: 18,
        distanceMeters: 5200,
        fare: 47,
        points: [],
      ),
      JourneyLeg(
        mode: JourneyMode.taxi,
        from: origin,
        to: destination,
        minutes: 15,
        distanceMeters: 4800,
        fare: 85,
        points: [],
      ),
    ],
    totalMinutes: 18,
    totalFare: 47,
  );
}

class RecordingTelemetryClient implements TelemetryClient {
  final List<bool> enabledChanges = [];
  final List<RecordedTelemetryEvent> events = [];
  int resetCount = 0;

  @override
  Future<void> setCollectionEnabled(bool enabled) async {
    enabledChanges.add(enabled);
  }

  @override
  Future<void> logEvent(String name, Map<String, Object> parameters) async {
    events.add(RecordedTelemetryEvent(name, parameters));
  }

  @override
  Future<void> resetAnalyticsData() async {
    resetCount++;
  }
}

class ThrowingResetTelemetryClient extends RecordingTelemetryClient {
  @override
  Future<void> resetAnalyticsData() async {
    await super.resetAnalyticsData();
    throw UnsupportedError('reset unavailable');
  }
}

class ThrowingEnableTelemetryClient extends RecordingTelemetryClient {
  @override
  Future<void> setCollectionEnabled(bool enabled) async {
    await super.setCollectionEnabled(enabled);
    if (enabled) throw StateError('enable failed');
  }
}

class RecordedTelemetryEvent {
  const RecordedTelemetryEvent(this.name, this.parameters);

  final String name;
  final Map<String, Object> parameters;
}
