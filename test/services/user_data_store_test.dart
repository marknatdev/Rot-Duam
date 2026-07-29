import 'package:flutter_test/flutter_test.dart';
import 'package:rot_duam/domain/journey.dart';
import 'package:rot_duam/services/user_data_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'SharedPreferencesUserDataStore round-trips consent and routes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SharedPreferencesUserDataStore();
      final consentAt = DateTime.utc(2026, 7, 28, 14);
      final settings = PrivacySettings.defaults().copyWith(
        analyticsEnabled: true,
        analyticsGrantedAt: consentAt,
        historyEnabled: true,
        historyGrantedAt: consentAt,
      );
      final route = StoredRoute.fromPlan(_plan(), createdAt: consentAt);

      await store.saveSettings(settings);
      await store.saveHistory([route]);
      await store.saveFavorites([route]);

      final restoredSettings = await store.loadSettings();
      final restoredHistory = await store.loadHistory();
      final restoredFavorites = await store.loadFavorites();

      expect(restoredSettings.analyticsEnabled, isTrue);
      expect(restoredSettings.analyticsGrantedAt, consentAt);
      expect(restoredSettings.historyEnabled, isTrue);
      expect(restoredHistory.single.origin.name, 'ต้นทาง');
      expect(restoredHistory.single.destination.latitude, 13.74);
      expect(restoredFavorites.single.id, route.id);

      await store.clearRoutes();
      expect(await store.loadHistory(), isEmpty);
      expect(await store.loadFavorites(), isEmpty);
      expect((await store.loadSettings()).analyticsEnabled, isTrue);
    },
  );
}

JourneyPlan _plan() {
  const origin = GeoPlace(
    id: 'origin',
    name: 'ต้นทาง',
    latitude: 13.75,
    longitude: 100.52,
  );
  const destination = GeoPlace(
    id: 'destination',
    name: 'ปลายทาง',
    latitude: 13.74,
    longitude: 100.56,
  );
  return const JourneyPlan(
    kind: JourneyKind.fastest,
    title: 'เร็วที่สุด',
    origin: origin,
    destination: destination,
    legs: [],
    totalMinutes: 20,
    totalFare: 45,
  );
}
