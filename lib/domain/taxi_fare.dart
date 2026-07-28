import 'dart:math' as math;

/// Bangkok metered-taxi estimate using the distance bands announced in 2023.
///
/// The result is planning guidance only. Actual meters may also include
/// airport, tollway, traffic and other legally permitted charges.
abstract final class BangkokTaxiFare {
  static int estimate({
    required double distanceKm,
    double slowTrafficMinutes = 0,
    bool appBooking = false,
  }) {
    double remaining = math.max(0.0, distanceKm - 1);
    var fare = 35.0;

    fare += _band(remaining, 9, 6.5);
    remaining = math.max(0.0, remaining - 9);
    fare += _band(remaining, 10, 7);
    remaining = math.max(0.0, remaining - 10);
    fare += _band(remaining, 20, 8);
    remaining = math.max(0.0, remaining - 20);
    fare += _band(remaining, 20, 8.5);
    remaining = math.max(0.0, remaining - 20);
    fare += _band(remaining, 20, 9);
    remaining = math.max(0.0, remaining - 20);
    fare += remaining * 10.5;

    fare += math.max(0, slowTrafficMinutes) * 3;
    if (appBooking) fare += 20;
    return fare.round();
  }

  static double _band(double remaining, double size, double rate) =>
      math.min(remaining, size) * rate;
}
