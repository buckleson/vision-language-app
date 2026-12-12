import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vision_live/features/model_setup/model_setup_controller.dart';
import 'package:vision_live/services/contracts.dart';

const a1 = ModelAsset(
  id: 'a1',
  displayName: 'Model A',
  files: [ModelFile(url: 'u', fileName: 'a', sizeBytes: 1300000000)],
);
const a2 = ModelAsset(
  id: 'a2',
  displayName: 'Model B',
  files: [ModelFile(url: 'u', fileName: 'b', sizeBytes: 200000000)],
);

class FakeModels implements ModelManager {
  final installed = <String>{};
  final installOrder = <String>[];
  Object? failOn; // asset id that throws once
  Completer<void>? gate;

  @override
  Future<bool> isInstalled(ModelAsset a) async => installed.contains(a.id);

  @override
  Stream<DownloadProgress> install(ModelAsset a) async* {
    installOrder.add(a.id);
    yield DownloadProgress(
      receivedBytes: a.totalBytes ~/ 2,
      totalBytes: a.totalBytes,
    );
    if (gate != null) await gate!.future;
    if (failOn == a.id) {
      failOn = null;
      throw Exception('network down');
    }
    yield DownloadProgress(
      receivedBytes: a.totalBytes,
      totalBytes: a.totalBytes,
    );
    installed.add(a.id);
  }

  @override
  Future<String> pathFor(ModelAsset asset, String fileName) async => fileName;
  @override
  Future<void> remove(ModelAsset asset) async => installed.remove(asset.id);
}

void main() {
  test('formatBytes', () {
    expect(formatBytes(1300000000), '1.3 GB');
    expect(formatBytes(207557382), '208 MB');
    expect(formatBytes(643854), '644 KB');
    expect(formatBytes(12), '12 B');
  });

  test('ready immediately when all installed', () async {
    final m = FakeModels()..installed.addAll(['a1', 'a2']);
    final c = ModelSetupController(models: m, assets: [a1, a2]);
    await c.refresh();
    expect(c.phase, ModelSetupPhase.ready);
    expect(c.totalBytes, 1500000000);
  });

  test('downloads missing assets sequentially with progress', () async {
    final m = FakeModels()..installed.add('a2');
    final c = ModelSetupController(models: m, assets: [a1, a2]);
    await c.refresh();
    expect(c.phase, ModelSetupPhase.needsDownload);
    final progress = <double>[];
    c.addListener(() => progress.add(c.progress));
    await c.start();
    expect(m.installOrder, ['a1']);
    expect(c.phase, ModelSetupPhase.ready);
    expect(c.progress, 1);
    expect(progress, contains(0.5));
    expect(c.statusOf(a1), AssetStatus.installed);
  });

  test('error then retry resumes', () async {
    final m = FakeModels()..failOn = 'a2';
    final c = ModelSetupController(models: m, assets: [a1, a2]);
    await c.refresh();
    await c.start();
    expect(c.phase, ModelSetupPhase.error);
    expect(c.error, contains('network down'));
    expect(c.statusOf(a1), AssetStatus.installed);
    expect(c.statusOf(a2), AssetStatus.pending);

    m.installOrder.clear();
    await c.start();
    expect(m.installOrder, ['a2']);
    expect(c.phase, ModelSetupPhase.ready);
  });
}
