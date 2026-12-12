import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:vision_live/services/contracts.dart';
import 'package:vision_live/services/permissions_service_impl.dart';

PermissionState _expected(PermissionStatus s) {
  if (s == PermissionStatus.granted || s == PermissionStatus.limited) {
    return PermissionState.granted;
  }
  if (s == PermissionStatus.permanentlyDenied ||
      s == PermissionStatus.restricted) {
    return PermissionState.permanentlyDenied;
  }
  return PermissionState.denied;
}

void main() {
  test('maps plugin statuses', () {
    expect(
      mapPermissionStatus(PermissionStatus.granted),
      PermissionState.granted,
    );
    expect(
      mapPermissionStatus(PermissionStatus.limited),
      PermissionState.granted,
    );
    expect(
      mapPermissionStatus(PermissionStatus.denied),
      PermissionState.denied,
    );
    expect(
      mapPermissionStatus(PermissionStatus.provisional),
      PermissionState.denied,
    );
    expect(
      mapPermissionStatus(PermissionStatus.permanentlyDenied),
      PermissionState.permanentlyDenied,
    );
    expect(
      mapPermissionStatus(PermissionStatus.restricted),
      PermissionState.permanentlyDenied,
    );
  });

  group('every PermissionStatus value', () {
    for (final s in PermissionStatus.values) {
      test('$s -> ${_expected(s)}', () {
        expect(mapPermissionStatus(s), _expected(s));
      });
    }
  });

  test('all PermissionState values are reachable', () {
    final results = PermissionStatus.values.map(mapPermissionStatus).toSet();
    expect(results, PermissionState.values.toSet());
  });
}
