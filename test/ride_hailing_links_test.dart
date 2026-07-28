import 'package:flutter_test/flutter_test.dart';
import 'package:rot_duam/domain/journey.dart';
import 'package:rot_duam/services/ride_hailing_links.dart';

void main() {
  test('ride-hailing providers use official HTTPS launch links', () {
    expect(RideHailingLinks.providers.map((provider) => provider.name), [
      'Grab',
      'Bolt',
      'LINE MAN',
    ]);
    expect(
      RideHailingLinks.providers.every(
        (provider) => provider.url.scheme == 'https',
      ),
      isTrue,
    );
    expect(
      {
        for (final provider in RideHailingLinks.providers)
          provider.name: '${provider.url.host}${provider.url.path}',
      },
      {
        'Grab': 'www.grab.com/th/en/transport/',
        'Bolt': 'bolt.eu/th-th/cities/bangkok/',
        'LINE MAN': 'lineman.line.me/ride',
      },
    );
  });

  test('trip text contains coordinates for copying into provider apps', () {
    final text = RideHailingLinks.tripText(
      const GeoPlace(
        id: 'a',
        name: 'ต้นทาง',
        latitude: 13.75,
        longitude: 100.5,
      ),
      const GeoPlace(
        id: 'b',
        name: 'ปลายทาง',
        latitude: 13.76,
        longitude: 100.6,
      ),
    );

    expect(text, contains('13.750000,100.500000'));
    expect(text, contains('13.760000,100.600000'));
  });
}
