import 'package:flutter_test/flutter_test.dart';
import 'package:rot_duam/data/bangkok_network.dart';
import 'package:rot_duam/domain/journey.dart';
import 'package:rot_duam/domain/multimodal_planner.dart';
import 'package:rot_duam/domain/taxi_fare.dart';

void main() {
  late MultimodalPlanner planner;

  setUp(() {
    planner = MultimodalPlanner(BangkokNetwork.create());
  });

  test('plans from arbitrary coordinates through SRT, MRT and BTS', () {
    final plans = planner.plan(
      const GeoPlace(
        id: 'home',
        name: 'บ้านใกล้รังสิต',
        latitude: 14.0390,
        longitude: 100.6170,
      ),
      const GeoPlace(
        id: 'mall',
        name: 'สยามพารากอน',
        latitude: 13.7463,
        longitude: 100.5347,
      ),
      drivingDistanceMeters: 35000,
      drivingMinutes: 58,
      drivingPoints: const [
        JourneyPoint(14.0390, 100.6170),
        JourneyPoint(13.9000, 100.5800),
        JourneyPoint(13.7463, 100.5347),
      ],
    );

    final transit = plans.firstWhere(
      (plan) => plan.kind == JourneyKind.publicTransit,
    );
    expect(transit.legs.first.mode, JourneyMode.walk);
    expect(transit.legs.last.mode, JourneyMode.walk);
    expect(
      transit.legs.map((leg) => leg.mode).toSet(),
      containsAll({JourneyMode.srt, JourneyMode.mrt, JourneyMode.bts}),
    );
    expect(transit.totalFare, greaterThan(60));
    final taxi = plans.firstWhere((plan) => plan.kind == JourneyKind.taxi);
    expect(taxi.legs.single.points, hasLength(3));
    expect(
      taxi.totalFare,
      BangkokTaxiFare.estimate(distanceKm: 35),
      reason: 'OSRM aggregate duration cannot identify <=6 km/h waiting time',
    );
    for (final plan in plans) {
      expect(
        plan.totalMinutes,
        plan.legs.fold(0, (sum, leg) => sum + leg.minutes),
        reason: '${plan.title} summary must equal its displayed leg times',
      );
    }
  });

  test('OSRM aggregate duration is not treated as meter waiting time', () {
    final plans = planner.plan(
      const GeoPlace(id: 'o', name: 'O', latitude: 13.75, longitude: 100.50),
      const GeoPlace(id: 'd', name: 'D', latitude: 13.76, longitude: 100.51),
      drivingDistanceMeters: 4200,
      drivingMinutes: 58,
    );

    final taxi = plans.firstWhere((plan) => plan.kind == JourneyKind.taxi);
    expect(
      taxi.totalFare,
      BangkokTaxiFare.estimate(distanceKm: 4.2),
      reason: 'OSRM cannot identify periods at or below 6 km/h',
    );
    expect(taxi.legs.single.instruction, 'แท็กซี่มิเตอร์');
    expect(taxi.title, 'แท็กซี่มิเตอร์');
    expect(taxi.note, contains('ราคามิเตอร์โดยประมาณ'));
  });

  test('uses taxi for a long first mile before boarding rail', () {
    final plans = planner.plan(
      const GeoPlace(
        id: 'origin',
        name: 'จุดไกลสถานี',
        latitude: 13.7800,
        longitude: 100.4200,
      ),
      const GeoPlace(
        id: 'destination',
        name: 'อโศก',
        latitude: 13.7370,
        longitude: 100.5600,
      ),
    );

    final transit = plans.firstWhere(
      (plan) => plan.kind == JourneyKind.publicTransit,
    );
    expect(transit.legs.first.mode, JourneyMode.taxi);
    expect(
      transit.legs.any(
        (leg) => leg.mode == JourneyMode.bts || leg.mode == JourneyMode.mrt,
      ),
      isTrue,
    );
  });
}
