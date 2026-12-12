import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:vision_live/services/location_service_impl.dart';

GeoLocationService make({
  bool enabled = true,
  bool granted = true,
  Future<LatLon> Function()? pos,
  Future<List<Placemark>> Function(double, double)? geocode,
}) => GeoLocationService(
  isServiceEnabled: () async => enabled,
  isPermissionGranted: () async => granted,
  getPosition: pos ?? () async => (latitude: 18.5204, longitude: 73.8567),
  reverseGeocode: geocode ?? (a, b) async => [],
);

GeoLocationService withMark(
  Placemark m, {
  double lat = 18.5204,
  double lon = 73.8567,
}) => make(
  pos: () async => (latitude: lat, longitude: lon),
  geocode: (a, b) async => [m],
);

void main() {
  test('null when services off', () async {
    expect(await make(enabled: false).currentPlaceName(), isNull);
  });

  test('null when permission missing', () async {
    expect(await make(granted: false).currentPlaceName(), isNull);
  });

  test('locality, country', () async {
    final s = make(
      geocode: (a, b) async => [
        const Placemark(locality: 'Pune', country: 'India'),
      ],
    );
    expect(await s.currentPlaceName(), 'Pune, India');
  });

  test('falls back to subAdministrativeArea then administrativeArea', () async {
    final s = make(
      geocode: (a, b) async => [
        const Placemark(
          locality: '',
          subAdministrativeArea: 'Pune District',
          administrativeArea: 'MH',
          country: 'India',
        ),
      ],
    );
    expect(await s.currentPlaceName(), 'Pune District, India');
    final s2 = make(
      geocode: (a, b) async => [
        const Placemark(administrativeArea: 'MH', country: 'India'),
      ],
    );
    expect(await s2.currentPlaceName(), 'MH, India');
  });

  test('coordinates when geocoding fails or is empty', () async {
    expect(
      await make(geocode: (a, b) async => throw Exception('x'))
          .currentPlaceName(),
      '18.52, 73.86',
    );
    expect(await make().currentPlaceName(), '18.52, 73.86');
  });

  test('null when position throws', () async {
    final s = make(pos: () async => throw Exception('timeout'));
    expect(await s.currentPlaceName(), isNull);
  });

  group('gating', () {
    for (final (enabled, granted) in [
      (false, true),
      (true, false),
      (false, false),
    ]) {
      test(
        'enabled=$enabled granted=$granted -> null, no getPosition',
        () async {
          var posCalls = 0;
          var geoCalls = 0;
          final s = GeoLocationService(
            isServiceEnabled: () async => enabled,
            isPermissionGranted: () async => granted,
            getPosition: () async {
              posCalls++;
              return (latitude: 1.0, longitude: 2.0);
            },
            reverseGeocode: (a, b) async {
              geoCalls++;
              return [];
            },
          );
          expect(await s.currentPlaceName(), isNull);
          expect(posCalls, 0);
          expect(geoCalls, 0);
        },
      );
    }

    test('isServiceEnabled throwing -> null', () async {
      final s = GeoLocationService(
        isServiceEnabled: () async => throw Exception('plugin'),
        isPermissionGranted: () async => true,
        getPosition: () async => (latitude: 1.0, longitude: 2.0),
        reverseGeocode: (a, b) async => [],
      );
      expect(await s.currentPlaceName(), isNull);
    });

    test('isPermissionGranted throwing -> null', () async {
      final s = GeoLocationService(
        isServiceEnabled: () async => true,
        isPermissionGranted: () async => throw Exception('plugin'),
        getPosition: () async => (latitude: 1.0, longitude: 2.0),
        reverseGeocode: (a, b) async => [],
      );
      expect(await s.currentPlaceName(), isNull);
    });
  });

  group('naming', () {
    test('geocoder receives the position coordinates', () async {
      double? gotLat;
      double? gotLon;
      final s = make(
        pos: () async => (latitude: -33.8688, longitude: 151.2093),
        geocode: (a, b) async {
          gotLat = a;
          gotLon = b;
          return [const Placemark(locality: 'Sydney', country: 'Australia')];
        },
      );
      expect(await s.currentPlaceName(), 'Sydney, Australia');
      expect(gotLat, -33.8688);
      expect(gotLon, 151.2093);
    });

    test('null locality -> subAdministrativeArea', () async {
      final s = withMark(
        const Placemark(
          subAdministrativeArea: 'Haveli',
          administrativeArea: 'Maharashtra',
          country: 'India',
        ),
      );
      expect(await s.currentPlaceName(), 'Haveli, India');
    });

    test('empty locality and empty subAdmin -> administrativeArea', () async {
      final s = withMark(
        const Placemark(
          locality: '',
          subAdministrativeArea: '',
          administrativeArea: 'Maharashtra',
          country: 'India',
        ),
      );
      expect(await s.currentPlaceName(), 'Maharashtra, India');
    });

    test('whitespace-only locality is treated as empty', () async {
      final s = withMark(
        const Placemark(
          locality: '   ',
          subAdministrativeArea: '\t',
          administrativeArea: 'Maharashtra',
          country: 'India',
        ),
      );
      expect(await s.currentPlaceName(), 'Maharashtra, India');
    });

    test('whitespace-only country is not rendered', () async {
      final s = withMark(const Placemark(locality: 'Pune', country: '  '));
      final name = await s.currentPlaceName();
      expect(name, isNot(contains(', ')));
      expect(name, isNot(endsWith(' ')));
      expect(name, 'Pune');
    });

    test('surrounding whitespace is trimmed', () async {
      final s = withMark(
        const Placemark(locality: ' Pune ', country: ' India'),
      );
      expect(await s.currentPlaceName(), 'Pune, India');
    });

    test('place with no country gives just the place', () async {
      final s = withMark(const Placemark(locality: 'Pune'));
      expect(await s.currentPlaceName(), 'Pune');
    });

    test('placemark with all fields empty -> coordinates', () async {
      final s = withMark(
        const Placemark(
          locality: '',
          subAdministrativeArea: ' ',
          administrativeArea: '',
          country: 'India',
        ),
      );
      final name = await s.currentPlaceName();
      expect(name, '18.52, 73.86');
    });

    test('later placemark used when the first is empty', () async {
      final s = make(
        geocode: (a, b) async => [
          const Placemark(),
          const Placemark(locality: 'Pune', country: 'India'),
        ],
      );
      expect(await s.currentPlaceName(), 'Pune, India');
    });
  });

  group('coordinate fallback', () {
    test('empty list -> "lat, lon" to 2 dp', () async {
      final s = make(pos: () async => (latitude: 12.3456, longitude: 7.891));
      expect(await s.currentPlaceName(), '12.35, 7.89');
    });

    test('negative coordinates', () async {
      final s = make(
        pos: () async => (latitude: -33.8688, longitude: -70.6693),
        geocode: (a, b) async => throw Exception('offline'),
      );
      expect(await s.currentPlaceName(), '-33.87, -70.67');
    });

    test('zero coordinates', () async {
      final s = make(pos: () async => (latitude: 0.0, longitude: 0.0));
      expect(await s.currentPlaceName(), '0.00, 0.00');
    });

    test('pads to exactly 2 decimals', () async {
      final s = make(pos: () async => (latitude: 5.0, longitude: -120.5));
      expect(await s.currentPlaceName(), '5.00, -120.50');
    });

    test('geocoder throwing synchronously -> coordinates', () async {
      final s = make(
        pos: () async => (latitude: 1.234, longitude: 5.678),
        geocode: (a, b) => throw StateError('sync'),
      );
      expect(await s.currentPlaceName(), '1.23, 5.68');
    });
  });

  group('position failures', () {
    test('getPosition throws TimeoutException -> null', () async {
      final s = make(pos: () async => throw TimeoutException('gps'));
      expect(await s.currentPlaceName(), isNull);
    });

    test('getPosition throwing synchronously -> null', () async {
      final s = make(pos: () => throw StateError('sync'));
      expect(await s.currentPlaceName(), isNull);
    });

    testWidgets('getPosition that never completes yields null after a '
        'timeout', (tester) async {
      String? result = 'pending';
      var completed = false;
      make(pos: () => Completer<LatLon>().future).currentPlaceName().then((v) {
        result = v;
        completed = true;
      });
      // Advance the fake clock well past any sane GPS timeout.
      await tester.pump(const Duration(minutes: 1));
      expect(
        completed,
        isTrue,
        reason: 'currentPlaceName should time out a hung getPosition',
      );
      expect(result, isNull);
    });
  });
}
