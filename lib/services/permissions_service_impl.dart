import 'package:permission_handler/permission_handler.dart' as ph;

import 'contracts.dart';

/// Maps a plugin [ph.PermissionStatus] to the app's [PermissionState].
PermissionState mapPermissionStatus(ph.PermissionStatus status) {
  switch (status) {
    case ph.PermissionStatus.granted:
    case ph.PermissionStatus.limited:
      return PermissionState.granted;
    case ph.PermissionStatus.permanentlyDenied:
    case ph.PermissionStatus.restricted:
      return PermissionState.permanentlyDenied;
    case ph.PermissionStatus.denied:
    case ph.PermissionStatus.provisional:
      return PermissionState.denied;
  }
}

/// [PermissionsService] backed by `permission_handler`.
class PluginPermissionsService implements PermissionsService {
  const PluginPermissionsService();

  Future<PermissionState> _status(ph.Permission p) async =>
      mapPermissionStatus(await p.status);

  Future<PermissionState> _request(ph.Permission p) async =>
      mapPermissionStatus(await p.request());

  @override
  Future<PermissionState> camera() => _status(ph.Permission.camera);

  @override
  Future<PermissionState> microphone() => _status(ph.Permission.microphone);

  @override
  Future<PermissionState> location() =>
      _status(ph.Permission.locationWhenInUse);

  @override
  Future<PermissionState> requestCamera() => _request(ph.Permission.camera);

  @override
  Future<PermissionState> requestMicrophone() =>
      _request(ph.Permission.microphone);

  @override
  Future<PermissionState> requestLocation() =>
      _request(ph.Permission.locationWhenInUse);

  @override
  Future<void> openAppSettings() async {
    await ph.openAppSettings();
  }
}
