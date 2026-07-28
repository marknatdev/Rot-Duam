import '../domain/journey.dart';

class RideProvider {
  const RideProvider({
    required this.name,
    required this.url,
    required this.colorValue,
  });

  final String name;
  final Uri url;
  final int colorValue;
}

abstract final class RideHailingLinks {
  static final providers = <RideProvider>[
    RideProvider(
      name: 'Grab',
      url: Uri.parse('https://www.grab.com/th/en/transport/'),
      colorValue: 0xFF00B14F,
    ),
    RideProvider(
      name: 'Bolt',
      url: Uri.parse('https://bolt.eu/th-th/cities/bangkok/'),
      colorValue: 0xFF2F8B57,
    ),
    RideProvider(
      name: 'LINE MAN',
      url: Uri.parse('https://lineman.line.me/ride'),
      colorValue: 0xFF00C300,
    ),
  ];

  static String tripText(GeoPlace origin, GeoPlace destination) =>
      'ต้นทาง: ${origin.name} '
      '(${origin.latitude.toStringAsFixed(6)},${origin.longitude.toStringAsFixed(6)})\n'
      'ปลายทาง: ${destination.name} '
      '(${destination.latitude.toStringAsFixed(6)},${destination.longitude.toStringAsFixed(6)})';
}
