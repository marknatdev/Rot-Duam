import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native Firebase Analytics collection defaults to denied', () {
    final androidManifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final iosPlist = File('ios/Runner/Info.plist').readAsStringSync();

    expect(androidManifest, contains('firebase_analytics_collection_enabled'));
    expect(
      androidManifest,
      contains('google_analytics_default_allow_analytics_storage'),
    );
    expect(
      androidManifest,
      contains('google_analytics_adid_collection_enabled'),
    );
    expect(
      androidManifest,
      contains('com.google.android.gms.permission.AD_ID'),
    );
    expect(androidManifest, contains('tools:node="remove"'));

    expect(iosPlist, contains('FIREBASE_ANALYTICS_COLLECTION_ENABLED'));
    expect(
      iosPlist,
      contains('GOOGLE_ANALYTICS_DEFAULT_ALLOW_ANALYTICS_STORAGE'),
    );
    expect(iosPlist, contains('GOOGLE_ANALYTICS_IDFV_COLLECTION_ENABLED'));

    final telemetrySource = File(
      'lib/services/firebase_telemetry_client.dart',
    ).readAsStringSync();
    expect(
      telemetrySource,
      contains('!enabled && _analytics == null && kIsWeb'),
      reason:
          'Web must avoid loading Analytics before opt-in while native startup '
          'reapplies a persisted denied state.',
    );
    expect(
      telemetrySource,
      contains('if (kIsWeb) return;'),
      reason: 'Firebase Web does not implement resetAnalyticsData().',
    );

    final falseCount = RegExp('<false/>').allMatches(iosPlist).length;
    expect(falseCount, greaterThanOrEqualTo(6));
  });

  test('privacy notice documents telemetry limits and data rights', () {
    final notice = File('PRIVACY.md').readAsStringSync();

    expect(notice, contains('2026-07-28-v1'));
    expect(notice, contains('Firebase Analytics'));
    expect(notice, contains('90 วัน'));
    expect(notice, contains('ถอนความยินยอม'));
    expect(notice, contains('ส่งออก'));
    expect(notice, contains('ลบ'));
    expect(notice, contains('PDPA'));
    expect(notice, contains('GDPR'));
  });

  test('mobile platforms request foreground location only', () {
    final androidManifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final iosPlist = File('ios/Runner/Info.plist').readAsStringSync();
    final iosPodfile = File('ios/Podfile').readAsStringSync();

    expect(
      androidManifest,
      contains('android.permission.ACCESS_COARSE_LOCATION'),
    );
    expect(
      androidManifest,
      contains('android.permission.ACCESS_FINE_LOCATION'),
    );
    expect(androidManifest, isNot(contains('ACCESS_BACKGROUND_LOCATION')));
    expect(iosPlist, contains('NSLocationWhenInUseUsageDescription'));
    expect(iosPlist, isNot(contains('NSLocationAlwaysUsageDescription')));
    expect(iosPodfile, contains("platform :ios, '15.0'"));
    expect(iosPodfile, contains("target 'RunnerTests' do"));
    expect(iosPodfile, contains('inherit! :search_paths'));
    expect(
      iosPodfile,
      contains('flutter_additional_ios_build_settings(target)'),
    );
    expect(
      RegExp(
        "if target\\.name == 'geolocator_apple'[\\s\\S]*"
        'BYPASS_PERMISSION_LOCATION_ALWAYS=1',
      ).hasMatch(iosPodfile),
      isTrue,
    );
    expect(
      RegExp('BYPASS_PERMISSION_LOCATION_ALWAYS=1').allMatches(iosPodfile),
      hasLength(1),
    );
  });
}
