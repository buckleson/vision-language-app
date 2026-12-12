import 'dart:async';

import 'package:geocoding/geocoding.dart' as geo;
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

import 'contracts.dart';

/// A latitude/longitude pair.
typedef LatLon = ({double latitude, double longitude});

/// [LocationService] using `geolocator` and `geocoding`.
///
/// Never prompts for permission; returns null when unavailable or on error.
/// Plugin calls are injectable for tests.
class GeoLocationService implements LocationService {
  GeoLocationService({
    Future<bool> Function()? isServiceEnabled,
    Future<bool> Function()? isPermissionGranted,
    Future<LatLon> Function()? getPosition,
    Future<List<geo.Placemark>> Function(double lat, double lon)?
    reverseGeocode,
  }) : _isServiceEnabled =
           isServiceEnabled ?? Geolocator.isLocationServiceEnabled,
       _isPermissionGranted = isPermissionGranted ?? _defaultPermissionGranted,
       _getPosition = getPosition ?? _defaultGetPosition,
       _reverseGeocode =
           reverseGeocode ??
           ((lat, lon) => geo.Geocoding().placemarkFromCoordinates(lat, lon));

  final Future<bool> Function() _isServiceEnabled;
  final Future<bool> Function() _isPermissionGranted;
  final Future<LatLon> Function() _getPosition;
  final Future<List<geo.Placemark>> Function(double, double) _reverseGeocode;

  static Future<bool> _defaultPermissionGranted() async {
    final s = await ph.Permission.locationWhenInUse.status;
    return s.isGranted || s.isLimited;
  }

  static Future<LatLon> _defaultGetPosition() async {
    final p = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.low,
        timeLimit: Duration(seconds: 8),
      ),
    );
    return (latitude: p.latitude, longitude: p.longitude);
  }

  @override
  Future<String?> currentPlaceName() async {
    try {
      if (!await _isServiceEnabled() || !await _isPermissionGranted()) {
        return null;
      }
      final pos = await _getPosition().timeout(const Duration(seconds: 10));
      return await _name(pos);
    } catch (_) {
      return null;
    }
  }

  Future<String> _name(LatLon pos) async {
    try {
      final marks = await _reverseGeocode(pos.latitude, pos.longitude);
      for (final m in marks) {
        final place = _firstNonEmpty([
          m.locality,
          m.subAdministrativeArea,
          m.administrativeArea,
        ]);
        final country = _firstNonEmpty([m.country]);
        if (place != null && country != null) return '$place, $country';
        if (place != null) return place;
      }
    } catch (_) {
      // Fall through to coordinates.
    }
    return '${pos.latitude.toStringAsFixed(2)}, '
        '${pos.longitude.toStringAsFixed(2)}';
  }

  static String? _firstNonEmpty(List<String?> values) {
    for (final v in values) {
      if (v != null && v.trim().isNotEmpty) return v.trim();
    }
    return null;
  }
}
