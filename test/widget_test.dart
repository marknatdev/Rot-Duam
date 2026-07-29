import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:rot_duam/app.dart';
import 'package:rot_duam/domain/bus_planner.dart';
import 'package:rot_duam/domain/journey.dart';
import 'package:rot_duam/presentation/home_screen.dart';
import 'package:rot_duam/services/nominatim_service.dart';
import 'package:rot_duam/services/osrm_service.dart';
import 'package:rot_duam/services/privacy_controller.dart';
import 'package:rot_duam/services/user_data_store.dart';

void main() {
  testWidgets(
    'bottom tab bar groups route saved history and privacy features',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            externalServicesAccepted: true,
            busNetworkLoader: _emptyBusNetwork,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('เส้นทาง'), findsOneWidget);
      expect(find.text('บันทึก'), findsOneWidget);
      expect(find.text('ประวัติ'), findsOneWidget);
      expect(find.text('ข้อมูล'), findsOneWidget);

      await tester.tap(find.text('บันทึก'));
      await tester.pump();
      expect(find.text('เส้นทางที่บันทึก'), findsOneWidget);

      await tester.tap(find.text('ข้อมูล'));
      await tester.pump();
      expect(find.text('ศูนย์ความเป็นส่วนตัว'), findsOneWidget);
    },
  );

  testWidgets('privacy center asks separate informed consent for telemetry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final telemetry = _RecordingTelemetryClient();
    final privacy = PrivacyController(
      store: MemoryUserDataStore(),
      telemetry: telemetry,
      now: () => DateTime.utc(2026, 7, 28),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          busNetworkLoader: _emptyBusNetwork,
          privacyController: privacy,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ข้อมูล'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('analytics-consent-switch')), findsOneWidget);
    expect(find.byKey(const Key('history-consent-switch')), findsOneWidget);
    expect(find.byKey(const Key('favorites-consent-switch')), findsOneWidget);
    expect(find.textContaining('Firebase Analytics'), findsOneWidget);
    expect(find.textContaining('พิกัด'), findsWidgets);

    await tester.tap(find.byKey(const Key('analytics-consent-switch')));
    await tester.pumpAndSettle();

    expect(find.text('อนุญาตสถิติการใช้งาน'), findsOneWidget);
    expect(find.textContaining('IP'), findsWidgets);
    expect(find.textContaining('2 เดือน'), findsOneWidget);
    expect(find.text('อนุญาตเฉพาะวัตถุประสงค์นี้'), findsOneWidget);

    await tester.tap(find.text('อนุญาตเฉพาะวัตถุประสงค์นี้'));
    await tester.pumpAndSettle();

    expect(privacy.settings.analyticsEnabled, isTrue);
    expect(telemetry.enabledChanges, [false, true]);
    expect(privacy.settings.historyEnabled, isFalse);
    expect(privacy.settings.favoritesEnabled, isFalse);
  });

  testWidgets('accepted history purpose records a route only on search', (
    tester,
  ) async {
    final store = MemoryUserDataStore(
      settings: PrivacySettings.defaults().copyWith(historyEnabled: true),
    );
    final privacy = PrivacyController(
      store: store,
      telemetry: _RecordingTelemetryClient(),
      now: () => DateTime.utc(2026, 7, 28),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          busNetworkLoader: _emptyBusNetwork,
          roadRouter: _StaticRoadRouter(),
          privacyController: privacy,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    expect(privacy.history, isEmpty);
    await tester.tap(find.text('ค้นหาเส้นทาง'));
    await tester.pumpAndSettle();

    expect(privacy.history, hasLength(1));
    await tester.tap(find.text('ประวัติ'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('อนุสาวรีย์ชัยสมรภูมิ → สยามพารากอน'),
      findsOneWidget,
    );
  });

  testWidgets('results sheet can be dragged down to minimize the map overlay', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    final sheet = find.byKey(const Key('route-bottom-sheet'));
    final expandedHeight = tester.getSize(sheet).height;
    await tester.drag(sheet, const Offset(0, 240));
    await tester.pumpAndSettle();

    final minimizedHeight = tester.getSize(sheet).height;
    expect(minimizedHeight, lessThan(expandedHeight - 100));
    expect(find.text('ปัดขึ้นเพื่อดูรายละเอียด'), findsOneWidget);

    await tester.drag(sheet, const Offset(0, -320));
    await tester.pumpAndSettle();

    expect(tester.getSize(sheet).height, greaterThan(minimizedHeight + 100));
    expect(find.text('ปัดขึ้นเพื่อดูรายละเอียด'), findsNothing);
  });

  testWidgets('home uses a compact map-first directions layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const Key('directions-panel')), findsOneWidget);
    expect(find.byKey(const Key('route-bottom-sheet')), findsOneWidget);
    expect(find.text('วางแผนเส้นทาง'), findsOneWidget);
    expect(find.byTooltip('จัดกึ่งกลางเส้นทาง'), findsOneWidget);
  });

  testWidgets('compact viewport keeps route panels separated', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    final directions = tester.getRect(
      find.byKey(const Key('directions-panel')),
    );
    final routes = tester.getRect(find.byKey(const Key('route-bottom-sheet')));
    expect(directions.bottom, lessThanOrEqualTo(routes.top));
    expect(find.byTooltip('จัดกึ่งกลางเส้นทาง'), findsNothing);
    expect(find.text('ปัดขึ้นเพื่อดูรายละเอียด'), findsOneWidget);
  });

  testWidgets('landscape viewport keeps route panels separated', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    final directions = tester.getRect(
      find.byKey(const Key('directions-panel')),
    );
    final routes = tester.getRect(find.byKey(const Key('route-bottom-sheet')));
    expect(directions.bottom, lessThanOrEqualTo(routes.top));
    expect(find.byTooltip('จัดกึ่งกลางเส้นทาง'), findsNothing);
    expect(find.text('ปัดขึ้นเพื่อดูรายละเอียด'), findsOneWidget);
  });

  testWidgets('home presents a door-to-door Bangkok journey planner', (
    tester,
  ) async {
    await tester.pumpWidget(const RotDuamApp());
    await _acceptExternalServices(tester);

    expect(find.text('รถด่วน'), findsOneWidget);
    expect(find.text('ปักจุดบนแผนที่'), findsOneWidget);
    expect(find.text('ขนส่งสาธารณะ'), findsWidgets);
    expect(find.text('Taxi / เรียกรถ'), findsWidgets);
    expect(find.text('สยามพารากอน'), findsOneWidget);
    expect(find.textContaining('แตะแผนที่ค้างไว้'), findsOneWidget);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
  });

  testWidgets('a long press lets the rider use any map point', (tester) async {
    await tester.pumpWidget(const RotDuamApp());
    await _acceptExternalServices(tester);

    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    map.options.onLongPress!(
      const TapPosition(Offset(190, 420), Offset(190, 420)),
      const LatLng(13.7000, 100.5000),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('ใช้จุดนี้เป็น…'), findsOneWidget);
    await tester.tap(find.text('ต้นทาง'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('จุดบนแผนที่'), findsOneWidget);
    expect(find.textContaining('13.70000'), findsOneWidget);
  });

  testWidgets('tapping a place opens Bangkok place search with disclosure', (
    tester,
  ) async {
    await tester.pumpWidget(const RotDuamApp());
    await _acceptExternalServices(tester);

    await tester.tap(find.text('สยามพารากอน'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('ค้นหาสถานที่ในกรุงเทพฯ'), findsOneWidget);
    expect(find.text('ชื่อสถานที่ ถนน หรือย่าน'), findsOneWidget);
    expect(find.textContaining('ข้อความค้นหาจะถูกส่ง'), findsOneWidget);
    expect(find.text('นโยบาย'), findsOneWidget);
  });

  testWidgets('older place-search responses cannot overwrite newer results', (
    tester,
  ) async {
    final geocoder = _DeferredGeocoder();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          geocoder: geocoder,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('สยามพารากอน'));
    await tester.pump(const Duration(milliseconds: 350));

    final field = find.byType(TextField);
    await tester.enterText(field, 'old query');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.enterText(field, 'new query');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();

    geocoder.complete('new query', const [
      GeoPlace(
        id: 'new',
        name: 'New result',
        latitude: 13.75,
        longitude: 100.50,
      ),
    ]);
    await tester.pump();
    geocoder.complete('old query', const [
      GeoPlace(
        id: 'old',
        name: 'Old result',
        latitude: 13.76,
        longitude: 100.51,
      ),
    ]);
    await tester.pump();

    expect(find.text('New result'), findsOneWidget);
    expect(find.text('Old result'), findsNothing);
  });

  testWidgets('a stale road response is ignored after endpoints change', (
    tester,
  ) async {
    final roadRouter = _DeferredRoadRouter();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          roadRouter: roadRouter,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.text('ค้นหาเส้นทาง'));
    await tester.pump();
    await tester.tap(find.byTooltip('สลับต้นทางและปลายทาง'));
    await tester.pump();

    roadRouter.complete(_roadRoute(999));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Taxi / เรียกรถ'));
    await tester.pump();

    expect(find.text('999 นาที'), findsNothing);
  });

  testWidgets('bus loading preserves accepted road distance and time', (
    tester,
  ) async {
    final roadRouter = _DeferredRoadRouter();
    final busLoad = Completer<BusNetwork>();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          roadRouter: roadRouter,
          busNetworkLoader: () => busLoad.future,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.text('ค้นหาเส้นทาง'));
    await tester.pump();
    roadRouter.complete(_roadRoute(777));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Taxi / เรียกรถ'));
    await tester.pump();
    expect(find.text('777 นาที'), findsWidgets);

    busLoad.complete(BusNetwork(stops: const {}, routes: const {}));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Taxi / เรียกรถ'));
    await tester.pump();
    expect(find.text('777 นาที'), findsWidgets);
  });

  testWidgets('OSRM null response shows a visible estimate warning', (
    tester,
  ) async {
    final roadRouter = _DeferredRoadRouter();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          roadRouter: roadRouter,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('ค้นหาเส้นทาง'));
    await tester.pump();
    roadRouter.complete(null);
    await tester.pump();

    expect(find.textContaining('OSRM ไม่พบเส้นทางถนน'), findsOneWidget);
  });

  testWidgets('bus asset load failure is visible to the rider', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          busNetworkLoader: () => Future<BusNetwork>.error(
            const FormatException('broken bus asset'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('โหลดข้อมูลรถเมล์ไม่สำเร็จ'), findsOneWidget);
  });

  testWidgets('provider copies only the selected taxi leg endpoints', (
    tester,
  ) async {
    String? copiedTrip;
    const airport = GeoPlace(
      id: 'airport',
      name: 'Airport edge',
      latitude: 13.6900,
      longitude: 100.7500,
    );
    const destination = GeoPlace(
      id: 'siam',
      name: 'Siam',
      latitude: 13.7463,
      longitude: 100.5347,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          initialOrigin: airport,
          initialDestination: destination,
          providerLauncher: (_) async => false,
          clipboardWriter: (text) async => copiedTrip = text,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.widgetWithText(ChoiceChip, 'ขนส่งสาธารณะ'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Grab').first);
    await tester.pump();

    expect(copiedTrip, contains('13.690000,100.750000'));
    expect(copiedTrip, isNot(contains('13.746300,100.534700')));
  });
}

Future<void> _acceptExternalServices(WidgetTester tester) async {
  await tester.pump();
  expect(find.text('ข้อมูลและบริการแผนที่ภายนอก'), findsOneWidget);
  expect(find.byType(TileLayer), findsNothing);
  await tester.tap(find.text('ยอมรับและเปิดแผนที่'));
  await tester.pump(const Duration(seconds: 1));
  expect(find.byType(TileLayer), findsOneWidget);
}

Future<BusNetwork> _emptyBusNetwork() async =>
    BusNetwork(stops: const {}, routes: const {});

RoadRoute _roadRoute(int minutes) => RoadRoute(
  distanceMeters: 4200,
  minutes: minutes,
  points: const [
    JourneyPoint(13.7649, 100.5383),
    JourneyPoint(13.7463, 100.5347),
  ],
);

class _DeferredGeocoder extends NominatimService {
  _DeferredGeocoder() : super(minimumInterval: Duration.zero);

  final Map<String, Completer<List<GeoPlace>>> _requests = {};

  @override
  Future<List<GeoPlace>> search(String query) =>
      (_requests[query] ??= Completer<List<GeoPlace>>()).future;

  void complete(String query, List<GeoPlace> results) {
    _requests[query]!.complete(results);
  }
}

class _DeferredRoadRouter extends OsrmService {
  final Completer<RoadRoute?> _response = Completer<RoadRoute?>();

  @override
  Future<RoadRoute?> drivingRoute(GeoPlace origin, GeoPlace destination) =>
      _response.future;

  void complete(RoadRoute? road) => _response.complete(road);
}

class _StaticRoadRouter extends OsrmService {
  @override
  Future<RoadRoute?> drivingRoute(
    GeoPlace origin,
    GeoPlace destination,
  ) async => _roadRoute(24);
}

class _RecordingTelemetryClient implements TelemetryClient {
  final List<bool> enabledChanges = [];

  @override
  Future<void> logEvent(String name, Map<String, Object> parameters) async {}

  @override
  Future<void> resetAnalyticsData() async {}

  @override
  Future<void> setCollectionEnabled(bool enabled) async {
    enabledChanges.add(enabled);
  }
}
