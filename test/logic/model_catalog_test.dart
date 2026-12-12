import 'package:flutter_test/flutter_test.dart';
import 'package:vision_live/domain/models.dart';
import 'package:vision_live/logic/model_catalog.dart';
import 'package:vision_live/services/contracts.dart';

void main() {
  const all = [
    ModelCatalog.vlm,
    ModelCatalog.qwenAsr,
    ModelCatalog.whisper,
    ModelCatalog.vad,
  ];

  test('asset ids are unique and non-empty', () {
    final ids = all.map((a) => a.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
    for (final id in ids) {
      expect(id.trim(), isNotEmpty);
    }
  });

  test('display names are non-empty', () {
    for (final a in all) {
      expect(a.displayName.trim(), isNotEmpty, reason: a.id);
    }
  });

  test('every asset has at least one file', () {
    for (final a in all) {
      expect(a.files, isNotEmpty, reason: a.id);
    }
  });

  test('every file has an https URL with a host and a positive size', () {
    for (final a in all) {
      for (final f in a.files) {
        final uri = Uri.parse(f.url);
        expect(uri.scheme, 'https', reason: f.url);
        expect(uri.host, isNotEmpty, reason: f.url);
        expect(f.url, isNot(contains(' ')), reason: f.url);
        expect(f.sizeBytes, greaterThan(0), reason: f.url);
        expect(f.fileName, isNotEmpty, reason: f.url);
        expect(f.fileName, isNot(contains('/')), reason: f.fileName);
      }
    }
  });

  test('file names are unique within an asset', () {
    for (final a in all) {
      final names = a.files.map((f) => f.fileName).toList();
      expect(names.toSet(), hasLength(names.length), reason: a.id);
    }
  });

  test('whisper is a single tar.bz2 archive extracted to whisperDir', () {
    final f = ModelCatalog.whisper.files.single;
    expect(f.extractTarBz2, isTrue);
    expect(f.url, endsWith('.tar.bz2'));
    expect(f.fileName, ModelCatalog.whisperDir);
  });

  test('only whisper is extracted', () {
    for (final a in [
      ModelCatalog.vlm,
      ModelCatalog.qwenAsr,
      ModelCatalog.vad,
    ]) {
      for (final f in a.files) {
        expect(f.extractTarBz2, isFalse, reason: f.fileName);
      }
    }
  });

  test('named file constants match the asset files', () {
    expect(ModelCatalog.vlm.files.map((f) => f.fileName), [
      ModelCatalog.vlmModelFile,
      ModelCatalog.vlmMmprojFile,
    ]);
    expect(ModelCatalog.qwenAsr.files.map((f) => f.fileName), [
      ModelCatalog.qwenModelFile,
      ModelCatalog.qwenMmprojFile,
    ]);
    expect(ModelCatalog.vad.files.single.fileName, ModelCatalog.vadFile);
    for (final a in all) {
      for (final f in a.files.where((f) => !f.extractTarBz2)) {
        expect(f.url, endsWith('/${f.fileName}'), reason: f.url);
      }
    }
  });

  group('requiredFor', () {
    const sttFor = {
      SttEngine.qwen3Asr: ModelCatalog.qwenAsr,
      SttEngine.whisper: ModelCatalog.whisper,
    };

    test('covers every engine', () {
      expect(sttFor.keys.toSet(), SttEngine.values.toSet());
    });

    for (final engine in SttEngine.values) {
      test('$engine needs vlm, vad and only its own STT model', () {
        final ids = ModelCatalog.requiredFor(engine).map((a) => a.id).toList();
        final own = sttFor[engine]!;
        final other = sttFor.entries.firstWhere((e) => e.key != engine).value;
        expect(ids, contains(ModelCatalog.vlm.id));
        expect(ids, contains(ModelCatalog.vad.id));
        expect(ids, contains(own.id));
        expect(ids, isNot(contains(other.id)));
        expect(ids, hasLength(3));
        expect(ids.toSet(), hasLength(ids.length));
      });
    }
  });

  group('totalBytes', () {
    test('is the sum of file sizes for every asset', () {
      for (final a in all) {
        final sum = a.files.fold<int>(0, (s, f) => s + f.sizeBytes);
        expect(a.totalBytes, sum, reason: a.id);
        expect(a.totalBytes, greaterThan(0));
      }
    });

    test('of a multi-file asset exceeds each file', () {
      final vlm = ModelCatalog.vlm;
      expect(vlm.files.length, greaterThan(1));
      for (final f in vlm.files) {
        expect(vlm.totalBytes, greaterThan(f.sizeBytes));
      }
    });

    test('is zero for an asset with no files', () {
      const empty = ModelAsset(id: 'e', displayName: 'E', files: []);
      expect(empty.totalBytes, 0);
    });

    test('handles sizes above 32 bits', () {
      const big = ModelAsset(
        id: 'b',
        displayName: 'B',
        files: [
          ModelFile(url: 'https://x/a', fileName: 'a', sizeBytes: 3000000000),
          ModelFile(url: 'https://x/b', fileName: 'b', sizeBytes: 3000000000),
        ],
      );
      expect(big.totalBytes, 6000000000);
    });
  });
}
