import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../firebase_options.dart';
import 'privacy_controller.dart';

class FirebaseTelemetryClient implements TelemetryClient {
  FirebaseAnalytics? _analytics;

  @override
  Future<void> setCollectionEnabled(bool enabled) async {
    // Web does not load Analytics before opt-in. Native platforms must still
    // apply the denied state because the SDK persists runtime overrides.
    if (!enabled && _analytics == null && kIsWeb) return;
    final analytics = await _analyticsInstance();
    if (analytics == null) return;
    await analytics.setConsent(
      analyticsStorageConsentGranted: enabled,
      adStorageConsentGranted: false,
      adUserDataConsentGranted: false,
      adPersonalizationSignalsConsentGranted: false,
      personalizationStorageConsentGranted: false,
    );
    await analytics.setUserId(id: null);
    await analytics.setAnalyticsCollectionEnabled(enabled);
  }

  @override
  Future<void> logEvent(String name, Map<String, Object> parameters) async {
    final analytics = await _analyticsInstance();
    if (analytics == null) return;
    await analytics.logEvent(name: name, parameters: parameters);
  }

  @override
  Future<void> resetAnalyticsData() async {
    // The Firebase Web SDK does not implement resetAnalyticsData(). Collection
    // has already been denied before this method is called.
    if (kIsWeb) return;
    final analytics = await _analyticsInstance();
    if (analytics == null) return;
    await analytics.resetAnalyticsData();
  }

  Future<FirebaseAnalytics?> _analyticsInstance() async {
    if (_analytics != null) return _analytics;
    try {
      final app = Firebase.apps.isEmpty
          ? await Firebase.initializeApp(
              options: DefaultFirebaseOptions.currentPlatform,
            )
          : Firebase.app();
      _analytics = FirebaseAnalytics.instanceFor(app: app);
      return _analytics;
    } on MissingPluginException {
      return null;
    } on UnsupportedError {
      return null;
    } on FirebaseException {
      return null;
    }
  }
}
