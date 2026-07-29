import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:rot_duam/app.dart';
import 'package:rot_duam/domain/bus_planner.dart';
import 'package:rot_duam/domain/journey.dart';
import 'package:rot_duam/domain/taxi_fare.dart';
import 'package:rot_duam/presentation/home_screen.dart';
import 'package:rot_duam/services/device_location_service.dart';
import 'package:rot_duam/services/nominatim_service.dart';
import 'package:rot_duam/services/osrm_service.dart';
import 'package:rot_duam/services/privacy_controller.dart';
import 'package:rot_duam/services/user_data_store.dart';

void main() {
  testWidgets('shows only a destination search bar before selection', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          currentLocationLoader: _testCurrentLocation,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('destination-search-bar')), findsOneWidget);
    expect(find.byKey(const Key('directions-panel')), findsNothing);
    expect(find.byKey(const Key('route-bottom-sheet')), findsNothing);
    expect(find.text('สยามพารากอน'), findsNothing);
  });

  testWidgets('shows the directions frame after selecting a search result', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          currentLocationLoader: _testCurrentLocation,
          geocoder: _StaticGeocoder(),
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('destination-search-bar')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'ปลายทางทดสอบ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ปลายทางทดสอบ').last);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('destination-search-bar')), findsNothing);
    expect(find.byKey(const Key('directions-panel')), findsOneWidget);
    expect(find.byKey(const Key('route-bottom-sheet')), findsOneWidget);
    expect(find.text('ปลายทางทดสอบ'), findsOneWidget);
  });

  testWidgets('clearing a selected destination returns to the search bar', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('destination-clear')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('destination-search-bar')), findsOneWidget);
    expect(find.byKey(const Key('directions-panel')), findsNothing);
    expect(find.byKey(const Key('route-bottom-sheet')), findsNothing);
  });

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
            initialDestination: _testDestination,
            currentLocationLoader: _testCurrentLocation,
            busNetworkLoader: _emptyBusNetwork,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('ค้นหา'), findsOneWidget);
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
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
      find.textContaining('ตำแหน่งปัจจุบัน → สยามพารากอน'),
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const Key('directions-panel')), findsOneWidget);
    expect(find.byKey(const Key('route-bottom-sheet')), findsOneWidget);
    expect(find.text('ค้นหาปลายทาง'), findsOneWidget);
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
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
    await tester.pumpWidget(
      RotDuamApp(currentLocationLoader: _testCurrentLocation),
    );
    await _acceptExternalServices(tester);
    await _pinDestinationOnMap(tester);

    expect(find.text('ค้นหาปลายทาง'), findsOneWidget);
    expect(find.text('ปักจุดบนแผนที่'), findsOneWidget);
    expect(find.text('ขนส่งสาธารณะ'), findsWidgets);
    expect(find.text('แท็กซี่มิเตอร์'), findsWidgets);
    expect(find.text('จุดหมายที่ปัก'), findsOneWidget);
    expect(find.textContaining('แตะแผนที่เพื่อปักปลายทาง'), findsOneWidget);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
  });

  testWidgets('uses the device location as the origin before searching', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          busNetworkLoader: _emptyBusNetwork,
          currentLocationLoader: () async => const GeoPlace(
            id: 'current-location',
            name: 'ตำแหน่งปัจจุบัน',
            subtitle: '13.75630, 100.50180',
            latitude: 13.7563,
            longitude: 100.5018,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _pinDestinationOnMap(tester);

    expect(find.text('ค้นหาปลายทาง'), findsOneWidget);
    expect(find.text('ตำแหน่งปัจจุบัน'), findsOneWidget);
    expect(find.text('13.75630, 100.50180'), findsOneWidget);
    expect(find.byKey(const Key('current-location-progress')), findsNothing);
  });

  testWidgets('a map tap pins any coordinate as the destination', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          busNetworkLoader: _emptyBusNetwork,
          currentLocationLoader: _testCurrentLocation,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('destination-search-bar')), findsOneWidget);
    expect(find.byKey(const Key('directions-panel')), findsNothing);
    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    map.options.onTap!(
      const TapPosition(Offset(190, 420), Offset(190, 420)),
      const LatLng(13.7000, 100.5000),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const Key('destination-search-bar')), findsNothing);
    expect(find.byKey(const Key('directions-panel')), findsOneWidget);
    expect(find.byKey(const Key('route-bottom-sheet')), findsOneWidget);
    expect(find.text('จุดหมายที่ปัก'), findsOneWidget);
    expect(find.textContaining('13.70000'), findsOneWidget);
    expect(find.text('ใช้จุดนี้เป็น…'), findsNothing);
  });

  testWidgets('location denial keeps a usable fallback and supports retry', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          busNetworkLoader: _emptyBusNetwork,
          currentLocationLoader: () async {
            attempts += 1;
            if (attempts == 1) {
              throw const DeviceLocationException(
                DeviceLocationFailure.permissionDenied,
              );
            }
            return _testCurrentLocation();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _pinDestinationOnMap(tester);

    expect(find.text('อนุสาวรีย์ชัยสมรภูมิ'), findsOneWidget);
    expect(find.byKey(const Key('current-location-error')), findsOneWidget);
    expect(find.textContaining('ไม่ได้รับสิทธิ์ตำแหน่ง'), findsWidgets);

    await tester.tap(find.text('อนุสาวรีย์ชัยสมรภูมิ'));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.text('ตำแหน่งปัจจุบัน'), findsOneWidget);
    expect(find.byKey(const Key('current-location-error')), findsNothing);
  });

  for (final testCase in <(DeviceLocationFailure, String)>[
    (DeviceLocationFailure.serviceDisabled, 'บริการตำแหน่งปิดอยู่'),
    (DeviceLocationFailure.permissionDeniedForever, 'ถูกปิดในการตั้งค่าระบบ'),
    (DeviceLocationFailure.timedOut, 'ไม่ทันเวลา'),
    (DeviceLocationFailure.unavailable, 'ใช้งานตำแหน่งปัจจุบันไม่ได้'),
  ]) {
    testWidgets('location ${testCase.$1.name} exits loading with a fallback', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            externalServicesAccepted: true,
            busNetworkLoader: _emptyBusNetwork,
            currentLocationLoader: () async {
              throw DeviceLocationException(testCase.$1);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _pinDestinationOnMap(tester);

      expect(find.byKey(const Key('current-location-progress')), findsNothing);
      expect(find.byKey(const Key('current-location-error')), findsOneWidget);
      expect(find.textContaining(testCase.$2), findsWidgets);
      final search = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'ค้นหาเส้นทาง'),
      );
      expect(search.onPressed, isNotNull);
    });
  }

  testWidgets('tapping a place opens Bangkok place search with disclosure', (
    tester,
  ) async {
    await tester.pumpWidget(
      RotDuamApp(currentLocationLoader: _testCurrentLocation),
    );
    await _acceptExternalServices(tester);

    await tester.tap(find.byKey(const Key('destination-search-bar')));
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
          roadRouter: roadRouter,
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.text('ค้นหาเส้นทาง'));
    await tester.pump();
    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    map.options.onTap!(
      const TapPosition(Offset(190, 420), Offset(190, 420)),
      const LatLng(13.7200, 100.5200),
    );
    await tester.pump();

    roadRouter.complete(_roadRoute(999));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'แท็กซี่มิเตอร์'));
    await tester.pump();

    expect(find.text('999 นาที'), findsNothing);
  });

  testWidgets('origin refresh immediately rejects an in-flight road response', (
    tester,
  ) async {
    final roadRouter = _DeferredRoadRouter();
    final locationRefresh = Completer<GeoPlace>();
    final store = MemoryUserDataStore(
      settings: PrivacySettings.defaults().copyWith(historyEnabled: true),
    );
    final privacy = PrivacyController(
      store: store,
      telemetry: _RecordingTelemetryClient(),
      now: () => DateTime.utc(2026, 7, 29),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          externalServicesAccepted: true,
          initialOrigin: const GeoPlace(
            id: 'old-current-location',
            name: 'ตำแหน่งปัจจุบัน',
            latitude: 13.7649,
            longitude: 100.5383,
          ),
          initialDestination: _testDestination,
          currentLocationLoader: () => locationRefresh.future,
          roadRouter: roadRouter,
          busNetworkLoader: _emptyBusNetwork,
          privacyController: privacy,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.text('ค้นหาเส้นทาง'));
    await tester.pump();
    await tester.tap(find.text('ตำแหน่งปัจจุบัน'));
    await tester.pump();

    expect(find.byType(ChoiceChip), findsNothing);

    roadRouter.complete(_roadRoute(999));
    await tester.pump();

    expect(find.text('999 นาที'), findsNothing);
    expect(privacy.history, isEmpty);
    expect(store.history, isEmpty);

    locationRefresh.complete(
      const GeoPlace(
        id: 'refreshed-current-location',
        name: 'ตำแหน่งปัจจุบันใหม่',
        latitude: 13.7800,
        longitude: 100.5500,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('999 นาที'), findsNothing);
    expect(privacy.history, isEmpty);
    expect(store.history, isEmpty);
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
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
    await tester.tap(find.widgetWithText(ChoiceChip, 'แท็กซี่มิเตอร์'));
    await tester.pump();
    expect(find.text('777 นาที'), findsWidgets);

    busLoad.complete(BusNetwork(stops: const {}, routes: const {}));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'แท็กซี่มิเตอร์'));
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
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
          initialDestination: _testDestination,
          currentLocationLoader: _testCurrentLocation,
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

  testWidgets('taxi leg shows its dynamic metered fare', (tester) async {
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
          roadRouter: _StaticRoadRouter(),
          busNetworkLoader: _emptyBusNetwork,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.widgetWithText(FilledButton, 'ค้นหาเส้นทาง'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.widgetWithText(ChoiceChip, 'แท็กซี่มิเตอร์'));
    await tester.pump(const Duration(milliseconds: 250));

    final expectedFare = BangkokTaxiFare.estimate(distanceKm: 4.2);
    expect(find.text('ค่าแท็กซี่ช่วงนี้ประมาณ ฿$expectedFare'), findsOneWidget);
    expect(find.text('4.2 กม. • 24 นาที'), findsOneWidget);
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

Future<void> _pinDestinationOnMap(
  WidgetTester tester, {
  LatLng point = const LatLng(13.7000, 100.5000),
}) async {
  final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
  map.options.onTap!(
    const TapPosition(Offset(190, 420), Offset(190, 420)),
    point,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

const _testDestination = GeoPlace(
  id: 'siam-test-destination',
  name: 'สยามพารากอน',
  subtitle: 'ปทุมวัน กรุงเทพมหานคร',
  latitude: 13.7463,
  longitude: 100.5347,
);

Future<GeoPlace> _testCurrentLocation() async => const GeoPlace(
  id: 'current-location',
  name: 'ตำแหน่งปัจจุบัน',
  subtitle: '13.76490, 100.53830',
  latitude: 13.7649,
  longitude: 100.5383,
);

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

class _StaticGeocoder extends NominatimService {
  _StaticGeocoder() : super(minimumInterval: Duration.zero);

  @override
  Future<List<GeoPlace>> search(String query) async => const [
    GeoPlace(
      id: 'search-destination',
      name: 'ปลายทางทดสอบ',
      subtitle: 'กรุงเทพมหานคร',
      latitude: 13.745,
      longitude: 100.535,
    ),
  ];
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
