import 'dart:math' as math;

enum JourneyMode { walk, bus, bts, mrt, srt, taxi, rideHailing }

enum JourneyKind { fastest, publicTransit, bus, taxi }

class GeoPlace {
  const GeoPlace({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.subtitle,
  });

  final String id;
  final String name;
  final String? subtitle;
  final double latitude;
  final double longitude;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'subtitle': subtitle,
    'lat': latitude,
    'lon': longitude,
  };
}

class JourneyPoint {
  const JourneyPoint(this.latitude, this.longitude);
  final double latitude;
  final double longitude;
}

class JourneyLeg {
  const JourneyLeg({
    required this.mode,
    required this.from,
    required this.to,
    required this.minutes,
    required this.distanceMeters,
    required this.fare,
    required this.points,
    this.serviceId,
    this.serviceName,
    this.instruction,
    this.colorValue = 0xFF0071E3,
  });

  final JourneyMode mode;
  final GeoPlace from;
  final GeoPlace to;
  final int minutes;
  final double distanceMeters;
  final int fare;
  final List<JourneyPoint> points;
  final String? serviceId;
  final String? serviceName;
  final String? instruction;
  final int colorValue;
}

class JourneyPlan {
  const JourneyPlan({
    required this.kind,
    required this.title,
    required this.origin,
    required this.destination,
    required this.legs,
    required this.totalMinutes,
    required this.totalFare,
    this.note,
  });

  final JourneyKind kind;
  final String title;
  final GeoPlace origin;
  final GeoPlace destination;
  final List<JourneyLeg> legs;
  final int totalMinutes;
  final int totalFare;
  final String? note;

  int get transferCount {
    final services = legs.where(
      (leg) =>
          leg.mode == JourneyMode.bus ||
          leg.mode == JourneyMode.bts ||
          leg.mode == JourneyMode.mrt ||
          leg.mode == JourneyMode.srt,
    );
    return math.max(0, services.length - 1);
  }

  double get totalDistanceMeters =>
      legs.fold(0, (sum, leg) => sum + leg.distanceMeters);
}

double geoDistanceMeters(
  double latitudeA,
  double longitudeA,
  double latitudeB,
  double longitudeB,
) {
  const earthRadius = 6371000.0;
  final lat1 = latitudeA * math.pi / 180;
  final lat2 = latitudeB * math.pi / 180;
  final dLat = (latitudeB - latitudeA) * math.pi / 180;
  final dLon = (longitudeB - longitudeA) * math.pi / 180;
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1) * math.cos(lat2) * math.sin(dLon / 2) * math.sin(dLon / 2);
  return earthRadius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}
