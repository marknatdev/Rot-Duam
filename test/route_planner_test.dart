import 'package:flutter_test/flutter_test.dart';
import 'package:rot_duam/data/bangkok_network.dart';
import 'package:rot_duam/domain/fare_policy.dart';
import 'package:rot_duam/domain/route_planner.dart';

void main() {
  late RoutePlanner planner;

  setUp(() {
    planner = RoutePlanner(BangkokNetwork.create());
  });

  test(
    'search finds stations by Thai name, English name, and station code',
    () {
      final network = BangkokNetwork.create();

      expect(network.searchStations('สยาม').single.id, 'siam');
      expect(network.searchStations('Siam').single.id, 'siam');
      expect(network.searchStations('CEN').single.id, 'siam');
    },
  );

  test('fastest route stays on BTS for Siam to Asok', () {
    final route = planner.findFastestRoute('siam', 'asok-sukhumvit');

    expect(route, isNotNull);
    expect(route!.legs, hasLength(1));
    expect(route.legs.single.line.id, 'bts-sukhumvit');
    expect(route.legs.single.stopCount, 4);
    expect(route.transferCount, 0);
    expect(route.totalFare, FarePolicy.bts.fareForStops(4));
  });

  test('fastest route combines SRT, MRT and BTS from Rangsit to Siam', () {
    final route = planner.findFastestRoute('rangsit', 'siam');

    expect(route, isNotNull);
    expect(
      route!.legs.map((leg) => leg.line.operator).toSet(),
      containsAll({RailOperator.srt, RailOperator.mrt, RailOperator.bts}),
    );
    expect(route.transferCount, 2);
    expect(route.totalFare, greaterThan(60));
    expect(route.totalMinutes, greaterThan(30));
  });

  test('origin equal to destination returns a zero-cost route', () {
    final route = planner.findFastestRoute('siam', 'siam');

    expect(route, isNotNull);
    expect(route!.totalMinutes, 0);
    expect(route.totalFare, 0);
    expect(route.legs, isEmpty);
  });

  test('unknown station returns no route instead of throwing', () {
    expect(planner.findFastestRoute('not-a-station', 'siam'), isNull);
  });
}
