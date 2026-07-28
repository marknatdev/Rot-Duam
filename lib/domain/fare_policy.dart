import 'models.dart';

class FarePolicy {
  const FarePolicy._({
    required this.base,
    required this.perStop,
    required this.cap,
  });

  static const bts = FarePolicy._(base: 17, perStop: 3, cap: 62);
  static const mrt = FarePolicy._(base: 17, perStop: 2, cap: 45);
  static const srt = FarePolicy._(base: 12, perStop: 3, cap: 42);

  final int base;
  final int perStop;
  final int cap;

  int fareForStops(int stops) {
    if (stops <= 0) return 0;
    return (base + (stops - 1) * perStop).clamp(base, cap);
  }

  static FarePolicy forOperator(RailOperator operator) => switch (operator) {
    RailOperator.bts => bts,
    RailOperator.mrt => mrt,
    RailOperator.srt => srt,
  };
}
