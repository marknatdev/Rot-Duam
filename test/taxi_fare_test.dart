import 'package:flutter_test/flutter_test.dart';
import 'package:rot_duam/domain/taxi_fare.dart';

void main() {
  group('BangkokTaxiFare', () {
    test('uses the official distance bands after the first kilometre', () {
      expect(BangkokTaxiFare.estimate(distanceKm: 5), 61);
      expect(BangkokTaxiFare.estimate(distanceKm: 15), 129);
    });

    test('adds slow-traffic time and app booking surcharge', () {
      expect(
        BangkokTaxiFare.estimate(
          distanceKm: 5,
          slowTrafficMinutes: 10,
          appBooking: true,
        ),
        111,
      );
    });
  });
}
