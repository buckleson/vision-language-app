import 'package:flutter/foundation.dart';

import '../../services/contracts.dart';

enum ModelSetupPhase { checking, needsDownload, downloading, error, ready }

enum AssetStatus { pending, downloading, installed }

/// "1.3 GB", "208 MB", "630 KB".
String formatBytes(int bytes) {
  if (bytes >= 1000000000) return '${(bytes / 1e9).toStringAsFixed(1)} GB';
  if (bytes >= 1000000) return '${(bytes / 1e6).round()} MB';
  if (bytes >= 1000) return '${(bytes / 1e3).round()} KB';
  return '$bytes B';
}

/// Downloads missing model assets one after another.
class ModelSetupController extends ChangeNotifier {
  ModelSetupController({required this.models, required this.assets});

  final ModelManager models;
  final List<ModelAsset> assets;
  final Map<String, AssetStatus> _status = {};
  bool _disposed = false;

  ModelSetupPhase phase = ModelSetupPhase.checking;
  String? error;

  /// Overall download progress in 0..1 over the assets being downloaded.
  double progress = 0;

  int get totalBytes => assets.fold(0, (s, a) => s + a.totalBytes);
  AssetStatus statusOf(ModelAsset a) => _status[a.id] ?? AssetStatus.pending;

  /// Checks what is already installed. Ends in [ModelSetupPhase.ready] if
  /// nothing is missing, otherwise [ModelSetupPhase.needsDownload].
  Future<void> refresh() async {
    for (final a in assets) {
      _status[a.id] = await models.isInstalled(a)
          ? AssetStatus.installed
          : AssetStatus.pending;
    }
    phase = _missing.isEmpty
        ? ModelSetupPhase.ready
        : ModelSetupPhase.needsDownload;
    _notify();
  }

  List<ModelAsset> get _missing => [
    for (final a in assets)
      if (statusOf(a) != AssetStatus.installed) a,
  ];

  /// Downloads all missing assets sequentially. Also used to retry.
  Future<void> start() async {
    if (phase == ModelSetupPhase.downloading) return;
    final missing = _missing;
    final total = missing.fold<int>(0, (s, a) => s + a.totalBytes);
    var done = 0;
    phase = ModelSetupPhase.downloading;
    error = null;
    progress = 0;
    _notify();
    try {
      for (final a in missing) {
        _status[a.id] = AssetStatus.downloading;
        _notify();
        await for (final p in models.install(a)) {
          if (_disposed) return;
          progress = total == 0
              ? 0
              : (done + p.fraction * a.totalBytes) / total;
          _notify();
        }
        done += a.totalBytes;
        _status[a.id] = AssetStatus.installed;
      }
      progress = 1;
      phase = ModelSetupPhase.ready;
    } catch (e) {
      error = e.toString();
      phase = ModelSetupPhase.error;
      for (final a in missing) {
        if (statusOf(a) == AssetStatus.downloading) {
          _status[a.id] = AssetStatus.pending;
        }
      }
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
