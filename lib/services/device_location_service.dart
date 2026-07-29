import 'dart:async';

import 'package:geolocator/geolocator.dart';

import '../domain/journey.dart';

enum DeviceLocationFailure {
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  timedOut,
  unavailable,
}

class DeviceLocationException implements Exception {
  const DeviceLocationException(this.failure);

  final DeviceLocationFailure failure;
}

class DeviceLocationService {
  const DeviceLocationService();

  Future<GeoPlace> currentPlace() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const DeviceLocationException(
          DeviceLocationFailure.serviceDisabled,
        );
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied) {
        throw const DeviceLocationException(
          DeviceLocationFailure.permissionDenied,
        );
      }
      if (permission == LocationPermission.deniedForever) {
        throw const DeviceLocationException(
          DeviceLocationFailure.permissionDeniedForever,
        );
      }
      if (permission == LocationPermission.unableToDetermine) {
        throw const DeviceLocationException(DeviceLocationFailure.unavailable);
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (!position.latitude.isFinite ||
          !position.longitude.isFinite ||
          position.latitude < -90 ||
          position.latitude > 90 ||
          position.longitude < -180 ||
          position.longitude > 180) {
        throw const DeviceLocationException(DeviceLocationFailure.unavailable);
      }
      final accuracyLabel = position.accuracy.isFinite && position.accuracy > 0
          ? ' • ±${position.accuracy.round()} ม.'
          : '';
      return GeoPlace(
        id: 'current-location',
        name: 'ตำแหน่งปัจจุบัน',
        subtitle:
            '${position.latitude.toStringAsFixed(5)}, '
            '${position.longitude.toStringAsFixed(5)}$accuracyLabel',
        latitude: position.latitude,
        longitude: position.longitude,
      );
    } on DeviceLocationException {
      rethrow;
    } on TimeoutException {
      throw const DeviceLocationException(DeviceLocationFailure.timedOut);
    } on LocationServiceDisabledException {
      throw const DeviceLocationException(
        DeviceLocationFailure.serviceDisabled,
      );
    } catch (_) {
      throw const DeviceLocationException(DeviceLocationFailure.unavailable);
    }
  }
}
