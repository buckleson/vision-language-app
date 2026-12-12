/// HTTP downloader for on-device model files (see [ModelManager]).
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'contracts.dart';

/// Downloads each [ModelAsset] into `<root>/<asset.id>/`.
///
/// * A file is complete when its final file (or, for archives, the extracted
///   directory named [ModelFile.fileName]) exists.
/// * In-flight data lives in `<name>.part` (`<fileName>.tar.bz2.part` for
///   archives) and is resumed with an HTTP `Range` request.
/// * Redirects (Hugging Face, GitHub releases) are followed by the HTTP client.
///   `dart:io` re-sends non-sensitive headers such as `Range` on a same-method
///   redirect, so resuming works through them.
class HttpModelManager implements ModelManager {
  HttpModelManager({required this.rootDir, http.Client? client})
    : _client = client ?? http.Client();

  /// Where all models live (resolved lazily, e.g. app support directory).
  final Future<Directory> Function() rootDir;
  final http.Client _client;

  /// Minimum bytes between two progress events while streaming a file.
  static const _progressStep = 256 * 1024;

  Future<Directory> _assetDir(ModelAsset asset) async =>
      Directory(p.join((await rootDir()).path, asset.id));

  bool _isComplete(Directory dir, ModelFile f) {
    final path = p.join(dir.path, f.fileName);
    return f.extractTarBz2
        ? Directory(path).existsSync()
        : File(path).existsSync();
  }

  @override
  Future<bool> isInstalled(ModelAsset asset) async {
    final dir = await _assetDir(asset);
    return asset.files.every((f) => _isComplete(dir, f));
  }

  @override
  Future<String> pathFor(ModelAsset asset, String fileName) async =>
      p.join((await _assetDir(asset)).path, fileName);

  @override
  Future<void> remove(ModelAsset asset) async {
    final dir = await _assetDir(asset);
    if (dir.existsSync()) await dir.delete(recursive: true);
  }

  @override
  Stream<DownloadProgress> install(ModelAsset asset) async* {
    final dir = await _assetDir(asset);
    await dir.create(recursive: true);

    // Per-file sizes; refined from Content-Length once a response arrives.
    final totals = [for (final f in asset.files) f.sizeBytes];
    final received = List<int>.filled(asset.files.length, 0);
    DownloadProgress snapshot() => DownloadProgress(
      receivedBytes: received.fold(0, (a, b) => a + b),
      totalBytes: totals.fold(0, (a, b) => a + b),
    );

    for (var i = 0; i < asset.files.length; i++) {
      final f = asset.files[i];
      if (_isComplete(dir, f)) {
        if (!f.extractTarBz2) {
          totals[i] = File(p.join(dir.path, f.fileName)).lengthSync();
        }
        received[i] = totals[i];
      }
    }
    yield snapshot();

    for (var i = 0; i < asset.files.length; i++) {
      final f = asset.files[i];
      if (_isComplete(dir, f)) continue;
      final partName = f.extractTarBz2
          ? '${f.fileName}.tar.bz2.part'
          : '${f.fileName}.part';
      final part = File(p.join(dir.path, partName));
      await for (final (got, total) in _download(f, part)) {
        received[i] = got;
        totals[i] = total;
        yield snapshot();
      }
      if (f.extractTarBz2) {
        await _extract(part, dir, f.fileName);
      } else {
        await part.rename(p.join(dir.path, f.fileName));
      }
    }
  }

  /// Streams `(receivedBytes, totalBytes)` while filling [part]. Resumes from
  /// the existing bytes; restarts from zero when the server ignores `Range`.
  Stream<(int, int)> _download(ModelFile f, File part) async* {
    var resumeFrom = part.existsSync() ? part.lengthSync() : 0;
    for (var attempt = 0; ; attempt++) {
      final request = http.Request('GET', Uri.parse(f.url));
      if (resumeFrom > 0) request.headers['Range'] = 'bytes=$resumeFrom-';
      final response = await _client.send(request);

      // 416: our .part is stale or already complete. Start over once.
      if (response.statusCode == 416 && resumeFrom > 0 && attempt == 0) {
        await response.stream.drain<void>();
        resumeFrom = 0;
        if (part.existsSync()) await part.delete();
        continue;
      }
      if (response.statusCode < 200 || response.statusCode > 299) {
        await response.stream.drain<void>();
        throw HttpException(
          'Download of ${f.fileName} failed: HTTP ${response.statusCode}',
          uri: Uri.parse(f.url),
        );
      }

      final resumed = response.statusCode == 206 && resumeFrom > 0;
      final base = resumed ? resumeFrom : 0;
      final length = response.contentLength;
      final total = length != null ? base + length : f.sizeBytes;

      final sink = part.openWrite(
        mode: resumed ? FileMode.append : FileMode.write,
      );
      var got = base;
      var lastEmit = got;
      try {
        yield (got, total);
        await for (final chunk in response.stream) {
          sink.add(chunk);
          got += chunk.length;
          if (got - lastEmit >= _progressStep) {
            lastEmit = got;
            yield (got, got > total ? got : total);
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      yield (got, got);
      return;
    }
  }

  /// Extracts [archive] into `<dir>/<fileName>` off the UI isolate, then
  /// deletes it. Extracts to a scratch directory first so a crash never leaves
  /// a half-extracted directory that [_isComplete] would accept.
  Future<void> _extract(File archive, Directory dir, String fileName) async {
    final scratch = Directory(p.join(dir.path, '.extracting'));
    if (scratch.existsSync()) await scratch.delete(recursive: true);
    await scratch.create(recursive: true);
    final archivePath = archive.path;
    final scratchPath = scratch.path;
    try {
      await Isolate.run(() => extractTarBz2(archivePath, scratchPath));
      await Directory(p.join(scratchPath, fileName))
          .rename(p.join(dir.path, fileName));
    } finally {
      if (scratch.existsSync()) await scratch.delete(recursive: true);
    }
    await archive.delete();
  }
}

/// Synchronously extracts the `.tar.bz2` at [archivePath] into [outDir].
///
/// Exposed for the isolate and tests. Entries that would escape [outDir]
/// (absolute paths, `..`) are rejected.
void extractTarBz2(String archivePath, String outDir) {
  final bytes = File(archivePath).readAsBytesSync();
  final tar = BZip2Decoder().decodeBytes(bytes);
  final entries = TarDecoder().decodeBytes(tar);
  for (final e in entries) {
    final target = p.normalize(p.join(outDir, e.name));
    if (!p.isWithin(outDir, target)) {
      throw FormatException('Unsafe path in archive: ${e.name}');
    }
    if (e.isFile) {
      File(target)
        ..createSync(recursive: true)
        ..writeAsBytesSync(e.readBytes() ?? Uint8List(0));
    } else {
      Directory(target).createSync(recursive: true);
    }
  }
}
