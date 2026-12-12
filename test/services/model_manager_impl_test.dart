import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:vision_live/services/contracts.dart';
import 'package:vision_live/services/model_manager_impl.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('mm_test'));
  tearDown(() => root.deleteSync(recursive: true));

  HttpModelManager manager(http.Client c) =>
      HttpModelManager(rootDir: () async => root, client: c);

  final body = utf8.encode('0123456789abcdefghij'); // 20 bytes
  ModelAsset asset({int size = 20}) => ModelAsset(
    id: 'm1',
    displayName: 'M1',
    files: [
      ModelFile(url: 'https://h/a.bin', fileName: 'a.bin', sizeBytes: size),
    ],
  );

  http.StreamedResponse ok(List<int> b, {int status = 200}) =>
      http.StreamedResponse(Stream.value(b), status, contentLength: b.length);

  test('downloads, reports progress, renames and reports installed', () async {
    final m = manager(MockClient.streaming((r, _) async => ok(body)));
    expect(await m.isInstalled(asset()), isFalse);
    final events = await m.install(asset()).toList();
    expect(events.last.receivedBytes, 20);
    expect(events.last.totalBytes, 20);
    expect(events.last.fraction, 1);
    for (var i = 1; i < events.length; i++) {
      expect(
        events[i].receivedBytes,
        greaterThanOrEqualTo(events[i - 1].receivedBytes),
      );
    }
    final path = await m.pathFor(asset(), 'a.bin');
    expect(path, p.join(root.path, 'm1', 'a.bin'));
    expect(File(path).readAsBytesSync(), body);
    expect(File('$path.part').existsSync(), isFalse);
    expect(await m.isInstalled(asset()), isTrue);
  });

  test('skips files that are already complete', () async {
    var calls = 0;
    final m = manager(
      MockClient.streaming((r, _) async {
        calls++;
        return ok(body);
      }),
    );
    await m.install(asset()).drain<void>();
    await m.install(asset()).drain<void>();
    expect(calls, 1);
  });

  test('resumes a .part file with a Range header (206)', () async {
    final dir = Directory(p.join(root.path, 'm1'))..createSync();
    File(p.join(dir.path, 'a.bin.part')).writeAsBytesSync(body.sublist(0, 8));
    String? range;
    final m = manager(
      MockClient.streaming((r, _) async {
        range = r.headers['Range'];
        return ok(body.sublist(8), status: 206);
      }),
    );
    final events = await m.install(asset()).toList();
    expect(range, 'bytes=8-');
    expect(File(p.join(dir.path, 'a.bin')).readAsBytesSync(), body);
    expect(events.first.receivedBytes, 0); // initial snapshot, before resume
    expect(events.last.receivedBytes, 20);
    expect(events.last.totalBytes, 20);
  });

  test('restarts from zero when the server answers 200 to a Range', () async {
    final dir = Directory(p.join(root.path, 'm1'))..createSync();
    File(p.join(dir.path, 'a.bin.part')).writeAsBytesSync([9, 9, 9, 9]);
    final m = manager(MockClient.streaming((r, _) async => ok(body)));
    await m.install(asset()).drain<void>();
    expect(File(p.join(dir.path, 'a.bin')).readAsBytesSync(), body);
  });

  test('throws HttpException on non-2xx', () async {
    final m = manager(
      MockClient.streaming((r, _) async => ok([], status: 404)),
    );
    expect(m.install(asset()).drain<void>(), throwsA(isA<HttpException>()));
  });

  test('aggregates progress over several files', () async {
    final a = ModelAsset(
      id: 'multi',
      displayName: 'multi',
      files: const [
        ModelFile(url: 'https://h/one', fileName: 'one', sizeBytes: 10),
        ModelFile(url: 'https://h/two', fileName: 'two', sizeBytes: 10),
      ],
    );
    final m = manager(
      MockClient.streaming((r, _) async => ok(List.filled(10, 1))),
    );
    final events = await m.install(a).toList();
    expect(events.first.receivedBytes, 0);
    expect(events.first.totalBytes, 20);
    expect(events.any((e) => e.receivedBytes == 10), isTrue);
    expect(events.last.receivedBytes, 20);
    expect(events.last.totalBytes, 20);
  });

  test('uses Content-Length over sizeBytes when present', () async {
    final m = manager(MockClient.streaming((r, _) async => ok(body)));
    final events = await m.install(asset(size: 999)).toList();
    expect(events.first.totalBytes, 999);
    expect(events.last.totalBytes, 20);
  });

  test('extracts tar.bz2 into the asset dir and deletes the archive', () async {
    final tar = TarEncoder().encodeBytes(
      Archive()
        ..addFile(ArchiveFile.bytes('pkg/model.onnx', [1, 2, 3]))
        ..addFile(ArchiveFile.bytes('pkg/tokens.txt', utf8.encode('t'))),
    );
    final bz = BZip2Encoder().encodeBytes(tar);
    final a = ModelAsset(
      id: 'w',
      displayName: 'w',
      files: [
        ModelFile(
          url: 'https://h/pkg.tar.bz2',
          fileName: 'pkg',
          sizeBytes: bz.length,
          extractTarBz2: true,
        ),
      ],
    );
    final m = manager(MockClient.streaming((r, _) async => ok(bz)));
    expect(await m.isInstalled(a), isFalse);
    await m.install(a).drain<void>();
    final dir = await m.pathFor(a, 'pkg');
    expect(File(p.join(dir, 'model.onnx')).readAsBytesSync(), [1, 2, 3]);
    expect(File(p.join(dir, 'tokens.txt')).readAsStringSync(), 't');
    expect(
      File(p.join(root.path, 'w', 'pkg.tar.bz2.part')).existsSync(),
      false,
    );
    expect(await m.isInstalled(a), isTrue);
  });

  test('remove deletes the asset directory', () async {
    final m = manager(MockClient.streaming((r, _) async => ok(body)));
    await m.install(asset()).drain<void>();
    await m.remove(asset());
    expect(Directory(p.join(root.path, 'm1')).existsSync(), isFalse);
    expect(await m.isInstalled(asset()), isFalse);
  });

  // ---------------------------------------------------------------------------
  // Edge cases (test engineer).
  // ---------------------------------------------------------------------------

  group('edge cases', () {
    Directory assetDir(String id) => Directory(p.join(root.path, id));

    /// Bytes 0..n-1 (mod 256) so offsets are recognisable.
    List<int> seqBytes(int n) => [for (var i = 0; i < n; i++) i % 256];

    /// Splits [b] into [chunk]-sized pieces.
    Stream<List<int>> chunked(List<int> b, int chunk) async* {
      for (var i = 0; i < b.length; i += chunk) {
        yield b.sublist(i, i + chunk > b.length ? b.length : i + chunk);
      }
    }

    ModelAsset archiveAsset(List<int> bz, {String fileName = 'pkg'}) =>
        ModelAsset(
          id: 'w',
          displayName: 'w',
          files: [
            ModelFile(
              url: 'https://h/$fileName.tar.bz2',
              fileName: fileName,
              sizeBytes: bz.length,
              extractTarBz2: true,
            ),
          ],
        );

    List<int> tarBz2(Map<String, List<int>> files) {
      final archive = Archive();
      files.forEach(
        (name, data) => archive.addFile(ArchiveFile.bytes(name, data)),
      );
      return BZip2Encoder().encodeBytes(TarEncoder().encodeBytes(archive));
    }

    void expectMonotonic(List<DownloadProgress> events) {
      for (var i = 1; i < events.length; i++) {
        expect(
          events[i].receivedBytes,
          greaterThanOrEqualTo(events[i - 1].receivedBytes),
          reason: 'event $i went backwards',
        );
      }
    }

    group('isInstalled / pathFor', () {
      test('fresh root: not installed and no asset dir is created', () async {
        final m = manager(MockClient((_) async => fail('no request expected')));
        expect(await m.isInstalled(asset()), isFalse);
        expect(assetDir('m1').existsSync(), isFalse);
      });

      test('pathFor is <root>/<id>/<fileName>, even before install', () async {
        final m = manager(MockClient((_) async => fail('no request expected')));
        expect(
          await m.pathFor(asset(), 'a.bin'),
          p.join(root.path, 'm1', 'a.bin'),
        );
        expect(await m.pathFor(asset(), 'pkg'), p.join(root.path, 'm1', 'pkg'));
      });

      test('a leftover .part alone does not count as installed', () async {
        assetDir('m1').createSync();
        File(p.join(assetDir('m1').path, 'a.bin.part')).writeAsBytesSync(body);
        final m = manager(MockClient((_) async => fail('no request expected')));
        expect(await m.isInstalled(asset()), isFalse);
      });

      test('multi-file asset is installed only when every file is', () async {
        final a = ModelAsset(
          id: 'multi',
          displayName: 'multi',
          files: const [
            ModelFile(url: 'https://h/one', fileName: 'one', sizeBytes: 1),
            ModelFile(url: 'https://h/two', fileName: 'two', sizeBytes: 1),
          ],
        );
        assetDir('multi').createSync();
        File(p.join(assetDir('multi').path, 'one')).writeAsBytesSync([1]);
        final m = manager(MockClient((_) async => fail('no request expected')));
        expect(await m.isInstalled(a), isFalse);
        File(p.join(assetDir('multi').path, 'two')).writeAsBytesSync([2]);
        expect(await m.isInstalled(a), isTrue);
      });
    });

    group('progress', () {
      test('multi-file, chunked bodies: monotonic, ends at 1.0, content '
          'correct', () async {
        final one = seqBytes(700 * 1024);
        final two = seqBytes(300 * 1024).reversed.toList();
        final a = ModelAsset(
          id: 'multi',
          displayName: 'multi',
          files: [
            ModelFile(
              url: 'https://h/one',
              fileName: 'one',
              sizeBytes: one.length,
            ),
            ModelFile(
              url: 'https://h/two',
              fileName: 'two',
              sizeBytes: two.length,
            ),
          ],
        );
        final m = manager(
          MockClient.streaming((r, _) async {
            final b = r.url.path == '/one' ? one : two;
            return http.StreamedResponse(
              chunked(b, 64 * 1024),
              200,
              contentLength: b.length,
            );
          }),
        );
        final events = await m.install(a).toList();
        expectMonotonic(events);
        // 700 KiB in 64 KiB chunks crosses the 256 KiB step: intermediate
        // events exist between start and end.
        expect(
          events.where(
            (e) => e.receivedBytes > 0 && e.receivedBytes < one.length,
          ),
          isNotEmpty,
        );
        for (var i = 1; i < events.length; i++) {
          expect(
            events[i].fraction,
            greaterThanOrEqualTo(events[i - 1].fraction),
          );
        }
        expect(events.last.fraction, 1.0);
        expect(events.last.receivedBytes, one.length + two.length);
        expect(events.last.totalBytes, one.length + two.length);
        expect(
          File(p.join(assetDir('multi').path, 'one')).readAsBytesSync(),
          one,
        );
        expect(
          File(p.join(assetDir('multi').path, 'two')).readAsBytesSync(),
          two,
        );
      });

      test('no Content-Length: totalBytes falls back to sizeBytes, ends at '
          '1.0', () async {
        final m = manager(
          MockClient.streaming(
            (r, _) async => http.StreamedResponse(Stream.value(body), 200),
          ),
        );
        final events = await m.install(asset(size: 50)).toList();
        expectMonotonic(events);
        // Every event before the final one is based on sizeBytes.
        for (final e in events.take(events.length - 1)) {
          expect(e.totalBytes, 50);
        }
        expect(events.last.receivedBytes, 20);
        expect(events.last.fraction, 1.0);
      });

      test('Content-Length on a 206 is added to the resume offset', () async {
        assetDir('m1').createSync();
        File(p.join(assetDir('m1').path, 'a.bin.part'))
            .writeAsBytesSync(body.sublist(0, 5));
        final m = manager(
          MockClient.streaming(
            (r, _) async => ok(body.sublist(5), status: 206),
          ),
        );
        final events = await m.install(asset(size: 999)).toList();
        expect(events.first.totalBytes, 999);
        // Once the response is in, total = 5 + 15 = 20.
        expect(events.skip(1).every((e) => e.totalBytes == 20), isTrue);
        expect(events.skip(1).first.receivedBytes, 5);
        expectMonotonic(events);
        expect(events.last.fraction, 1.0);
      });

      test('already-installed file reports its real on-disk length', () async {
        assetDir('m1').createSync();
        File(p.join(assetDir('m1').path, 'a.bin')).writeAsBytesSync([1, 2, 3]);
        final m = manager(MockClient((_) async => fail('no request expected')));
        final events = await m.install(asset(size: 999)).toList();
        expect(events, hasLength(1));
        expect(events.single.receivedBytes, 3);
        expect(events.single.totalBytes, 3);
        expect(events.single.fraction, 1.0);
      });
    });

    group('resume', () {
      test(
        '206 resume over a chunked stream reproduces the original bytes',
        () async {
          final original = seqBytes(600 * 1024);
          const n = 123457;
          assetDir('m1').createSync();
          File(p.join(assetDir('m1').path, 'a.bin.part'))
              .writeAsBytesSync(original.sublist(0, n));
          final ranges = <String?>[];
          final m = manager(
            MockClient.streaming((r, _) async {
              ranges.add(r.headers['Range']);
              final rest = original.sublist(n);
              return http.StreamedResponse(
                chunked(rest, 50000),
                206,
                contentLength: rest.length,
              );
            }),
          );
          final a = asset(size: original.length);
          final events = await m.install(a).toList();
          expect(ranges, ['bytes=$n-']);
          expectMonotonic(events);
          expect(events.last.fraction, 1.0);
          expect(
            File(p.join(assetDir('m1').path, 'a.bin')).readAsBytesSync(),
            original,
          );
          expect(
            File(p.join(assetDir('m1').path, 'a.bin.part')).existsSync(),
            isFalse,
          );
        },
      );

      test('empty .part sends no Range header', () async {
        assetDir('m1').createSync();
        File(p.join(assetDir('m1').path, 'a.bin.part')).writeAsBytesSync([]);
        final ranges = <String?>[];
        final m = manager(
          MockClient.streaming((r, _) async {
            ranges.add(r.headers['Range']);
            return ok(body);
          }),
        );
        await m.install(asset()).drain<void>();
        expect(ranges, [null]);
        expect(
          File(p.join(assetDir('m1').path, 'a.bin')).readAsBytesSync(),
          body,
        );
      });

      test(
        'server ignores Range (200): restart from zero, no duplication',
        () async {
          assetDir('m1').createSync();
          // A .part that is a real prefix: duplication would be detectable.
          File(p.join(assetDir('m1').path, 'a.bin.part'))
              .writeAsBytesSync(body.sublist(0, 12));
          String? range;
          final m = manager(
            MockClient.streaming((r, _) async {
              range = r.headers['Range'];
              return ok(body);
            }),
          );
          final events = await m.install(asset()).toList();
          expect(range, 'bytes=12-');
          final out = File(p.join(assetDir('m1').path, 'a.bin'))
              .readAsBytesSync();
          expect(out, body);
          expect(out.length, 20);
          expect(events.last.receivedBytes, 20);
          expect(events.last.totalBytes, 20);
          expectMonotonic(events);
        },
      );

      test('a .part longer than the new body is truncated on a 200', () async {
        assetDir('m1').createSync();
        File(p.join(assetDir('m1').path, 'a.bin.part'))
            .writeAsBytesSync(List.filled(100, 7));
        final m = manager(MockClient.streaming((r, _) async => ok(body)));
        await m.install(asset()).drain<void>();
        expect(
          File(p.join(assetDir('m1').path, 'a.bin')).readAsBytesSync(),
          body,
        );
      });
    });

    group('416', () {
      test('416 on a resume: deletes the .part and restarts once without '
          'Range', () async {
        assetDir('m1').createSync();
        File(p.join(assetDir('m1').path, 'a.bin.part'))
            .writeAsBytesSync(List.filled(30, 1)); // stale: longer than remote
        final ranges = <String?>[];
        final m = manager(
          MockClient.streaming((r, _) async {
            ranges.add(r.headers['Range']);
            if (r.headers['Range'] != null) return ok([], status: 416);
            return ok(body);
          }),
        );
        final events = await m.install(asset()).toList();
        expect(ranges, ['bytes=30-', null]);
        expect(
          File(p.join(assetDir('m1').path, 'a.bin')).readAsBytesSync(),
          body,
        );
        expect(events.last.fraction, 1.0);
      });

      test(
        '416 twice: HttpException, no final file, no infinite loop',
        () async {
          assetDir('m1').createSync();
          File(p.join(assetDir('m1').path, 'a.bin.part')).writeAsBytesSync([1]);
          var calls = 0;
          final m = manager(
            MockClient.streaming((r, _) async {
              calls++;
              return ok([], status: 416);
            }),
          );
          await expectLater(
            m.install(asset()).drain<void>(),
            throwsA(isA<HttpException>()),
          );
          expect(calls, 2);
          expect(
            File(p.join(assetDir('m1').path, 'a.bin')).existsSync(),
            isFalse,
          );
        },
      );

      test('416 without a .part (no Range sent) is an HttpException', () async {
        var calls = 0;
        final m = manager(
          MockClient.streaming((r, _) async {
            calls++;
            return ok([], status: 416);
          }),
        );
        await expectLater(
          m.install(asset()).drain<void>(),
          throwsA(isA<HttpException>()),
        );
        expect(calls, 1);
        expect(
          File(p.join(assetDir('m1').path, 'a.bin')).existsSync(),
          isFalse,
        );
      });
    });

    group('HTTP errors', () {
      for (final status in [400, 401, 403, 404, 410, 429, 500, 502, 503]) {
        test('HTTP $status → HttpException, no final file, no .part', () async {
          final m = manager(
            MockClient.streaming(
              (r, _) async => ok(utf8.encode('error page'), status: status),
            ),
          );
          await expectLater(
            m.install(asset()).drain<void>(),
            throwsA(
              isA<HttpException>()
                  .having((e) => e.message, 'message', contains('$status'))
                  .having((e) => e.uri, 'uri', Uri.parse('https://h/a.bin')),
            ),
          );
          expect(
            File(p.join(assetDir('m1').path, 'a.bin')).existsSync(),
            isFalse,
          );
          // The error page body must not be written anywhere.
          expect(
            File(p.join(assetDir('m1').path, 'a.bin.part')).existsSync(),
            isFalse,
          );
          expect(await m.isInstalled(asset()), isFalse);
        });
      }

      test('HTTP 503 on a resume keeps the existing .part intact', () async {
        assetDir('m1').createSync();
        final part = File(p.join(assetDir('m1').path, 'a.bin.part'))
          ..writeAsBytesSync(body.sublist(0, 8));
        final m = manager(
          MockClient.streaming((r, _) async => ok([1, 2, 3], status: 503)),
        );
        await expectLater(
          m.install(asset()).drain<void>(),
          throwsA(isA<HttpException>()),
        );
        expect(part.readAsBytesSync(), body.sublist(0, 8));
        expect(
          File(p.join(assetDir('m1').path, 'a.bin')).existsSync(),
          isFalse,
        );
      });

      test('3xx that the client did not follow is an error', () async {
        final m = manager(
          MockClient.streaming((r, _) async => ok([], status: 302)),
        );
        await expectLater(
          m.install(asset()).drain<void>(),
          throwsA(isA<HttpException>()),
        );
        expect(
          File(p.join(assetDir('m1').path, 'a.bin')).existsSync(),
          isFalse,
        );
      });

      test('failure on the 2nd file keeps the 1st and a retry fetches only '
          'the 2nd', () async {
        final a = ModelAsset(
          id: 'multi',
          displayName: 'multi',
          files: const [
            ModelFile(url: 'https://h/one', fileName: 'one', sizeBytes: 3),
            ModelFile(url: 'https://h/two', fileName: 'two', sizeBytes: 3),
          ],
        );
        final requested = <String>[];
        var failTwo = true;
        final m = manager(
          MockClient.streaming((r, _) async {
            requested.add(r.url.path);
            if (r.url.path == '/two' && failTwo) return ok([], status: 500);
            return ok([1, 2, 3]);
          }),
        );
        await expectLater(
          m.install(a).drain<void>(),
          throwsA(isA<HttpException>()),
        );
        expect(
          File(p.join(assetDir('multi').path, 'one')).existsSync(),
          isTrue,
        );
        expect(await m.isInstalled(a), isFalse);
        failTwo = false;
        requested.clear();
        await m.install(a).drain<void>();
        expect(requested, ['/two']);
        expect(await m.isInstalled(a), isTrue);
      });
    });

    group('skip complete files', () {
      test('second install of an installed asset makes no requests', () async {
        var calls = 0;
        final m = manager(
          MockClient.streaming((r, _) async {
            calls++;
            return ok(body);
          }),
        );
        await m.install(asset()).drain<void>();
        expect(calls, 1);
        final again = await m.install(asset()).toList();
        expect(calls, 1);
        expect(again.last.fraction, 1.0);
      });

      test('a complete file on disk is skipped; only missing ones are '
          'fetched', () async {
        final a = ModelAsset(
          id: 'multi',
          displayName: 'multi',
          files: const [
            ModelFile(url: 'https://h/one', fileName: 'one', sizeBytes: 4),
            ModelFile(url: 'https://h/two', fileName: 'two', sizeBytes: 4),
          ],
        );
        assetDir('multi').createSync();
        File(p.join(assetDir('multi').path, 'one'))
            .writeAsBytesSync([9, 9, 9, 9]);
        final requested = <String>[];
        final m = manager(
          MockClient.streaming((r, _) async {
            requested.add(r.url.path);
            return ok([1, 2, 3, 4]);
          }),
        );
        final events = await m.install(a).toList();
        expect(requested, ['/two']);
        expect(events.first.receivedBytes, 4); // file one counted up front
        expectMonotonic(events);
        expect(events.last.fraction, 1.0);
        // The pre-existing file is left untouched.
        expect(File(p.join(assetDir('multi').path, 'one')).readAsBytesSync(), [
          9,
          9,
          9,
          9,
        ]);
      });

      test('an already-extracted archive dir is skipped', () async {
        Directory(p.join(root.path, 'w', 'pkg')).createSync(recursive: true);
        final m = manager(MockClient((_) async => fail('no request expected')));
        final a = archiveAsset(List.filled(10, 0));
        expect(await m.isInstalled(a), isTrue);
        final events = await m.install(a).toList();
        expect(events.last.fraction, 1.0);
      });
    });

    group('connection drop', () {
      test('mid-stream error propagates, .part keeps partial bytes, retry '
          'resumes', () async {
        final original = seqBytes(1000);
        var call = 0;
        final ranges = <String?>[];
        final m = manager(
          MockClient.streaming((r, _) async {
            call++;
            ranges.add(r.headers['Range']);
            if (call == 1) {
              final c = StreamController<List<int>>();
              () async {
                c.add(original.sublist(0, 300));
                await Future<void>.delayed(Duration.zero);
                c.add(original.sublist(300, 400));
                await Future<void>.delayed(Duration.zero);
                c.addError(const SocketException('Connection reset by peer'));
                await c.close();
              }();
              return http.StreamedResponse(
                c.stream,
                200,
                contentLength: original.length,
              );
            }
            final from = int.parse(
              RegExp(r'bytes=(\d+)-')
                  .firstMatch(r.headers['Range']!)!
                  .group(1)!,
            );
            final rest = original.sublist(from);
            return http.StreamedResponse(
              Stream.value(rest),
              206,
              contentLength: rest.length,
            );
          }),
        );
        final a = asset(size: original.length);
        await expectLater(
          m.install(a).drain<void>(),
          throwsA(isA<SocketException>()),
        );
        final part = File(p.join(assetDir('m1').path, 'a.bin.part'));
        expect(part.readAsBytesSync(), original.sublist(0, 400));
        expect(
          File(p.join(assetDir('m1').path, 'a.bin')).existsSync(),
          isFalse,
        );
        expect(await m.isInstalled(a), isFalse);

        final events = await m.install(a).toList();
        expect(ranges, [null, 'bytes=400-']);
        expect(
          File(p.join(assetDir('m1').path, 'a.bin')).readAsBytesSync(),
          original,
        );
        expect(part.existsSync(), isFalse);
        expectMonotonic(events);
        expect(events.last.fraction, 1.0);
      });

      test(
        'send() itself throwing propagates and leaves nothing behind',
        () async {
          final m = manager(
            MockClient.streaming(
              (r, _) async => throw http.ClientException('no route', r.url),
            ),
          );
          await expectLater(
            m.install(asset()).drain<void>(),
            throwsA(isA<http.ClientException>()),
          );
          expect(
            File(p.join(assetDir('m1').path, 'a.bin')).existsSync(),
            isFalse,
          );
          expect(
            File(p.join(assetDir('m1').path, 'a.bin.part')).existsSync(),
            isFalse,
          );
        },
      );
    });

    group('tar.bz2', () {
      test('nested files under top dir == fileName are extracted', () async {
        final bz = tarBz2({
          'pkg/model.onnx': [1, 2, 3],
          'pkg/sub/deeper/tokens.txt': utf8.encode('tok'),
          'pkg/empty.bin': [],
        });
        final a = archiveAsset(bz);
        final m = manager(MockClient.streaming((r, _) async => ok(bz)));
        final events = await m.install(a).toList();
        final dir = await m.pathFor(a, 'pkg');
        expect(dir, p.join(root.path, 'w', 'pkg'));
        expect(File(p.join(dir, 'model.onnx')).readAsBytesSync(), [1, 2, 3]);
        expect(
          File(p.join(dir, 'sub', 'deeper', 'tokens.txt')).readAsStringSync(),
          'tok',
        );
        expect(File(p.join(dir, 'empty.bin')).lengthSync(), 0);
        // Archive and scratch dir are gone; only the extracted dir remains.
        expect(
          assetDir('w').listSync().map((e) => p.basename(e.path)).toList(),
          ['pkg'],
        );
        expect(await m.isInstalled(a), isTrue);
        expect(events.last.fraction, 1.0);
      });

      test(
        'second install of an extracted archive makes no requests',
        () async {
          final bz = tarBz2({
            'pkg/x': [1],
          });
          var calls = 0;
          final m = manager(
            MockClient.streaming((r, _) async {
              calls++;
              return ok(bz);
            }),
          );
          await m.install(archiveAsset(bz)).drain<void>();
          await m.install(archiveAsset(bz)).drain<void>();
          expect(calls, 1);
        },
      );

      test('archive resume uses <fileName>.tar.bz2.part', () async {
        final bz = tarBz2({
          'pkg/x': [4, 5, 6],
        });
        assetDir('w').createSync();
        File(p.join(assetDir('w').path, 'pkg.tar.bz2.part'))
            .writeAsBytesSync(bz.sublist(0, 10));
        String? range;
        final m = manager(
          MockClient.streaming((r, _) async {
            range = r.headers['Range'];
            return ok(bz.sublist(10), status: 206);
          }),
        );
        await m.install(archiveAsset(bz)).drain<void>();
        expect(range, 'bytes=10-');
        expect(File(p.join(root.path, 'w', 'pkg', 'x')).readAsBytesSync(), [
          4,
          5,
          6,
        ]);
      });

      test('path traversal entry (../evil) is rejected, nothing written '
          'outside', () async {
        final bz = tarBz2({
          'pkg/ok.txt': utf8.encode('ok'),
          '../evil': utf8.encode('pwned'),
        });
        final a = archiveAsset(bz);
        final m = manager(MockClient.streaming((r, _) async => ok(bz)));
        await expectLater(m.install(a).drain<void>(), throwsA(anything));
        expect(File(p.join(root.path, 'evil')).existsSync(), isFalse);
        expect(File(p.join(root.path, 'w', 'evil')).existsSync(), isFalse);
        expect(File(p.join(root.parent.path, 'evil')).existsSync(), isFalse);
        expect(Directory(p.join(root.path, 'w', 'pkg')).existsSync(), isFalse);
        expect(
          Directory(p.join(root.path, 'w', '.extracting')).existsSync(),
          isFalse,
        );
        expect(await m.isInstalled(a), isFalse);
      });

      test('nested traversal (pkg/../../evil) is rejected', () async {
        final bz = tarBz2({'pkg/../../evil': utf8.encode('pwned')});
        final m = manager(MockClient.streaming((r, _) async => ok(bz)));
        await expectLater(
          m.install(archiveAsset(bz)).drain<void>(),
          throwsA(anything),
        );
        expect(File(p.join(root.path, 'w', 'evil')).existsSync(), isFalse);
        expect(File(p.join(root.path, 'evil')).existsSync(), isFalse);
        expect(await m.isInstalled(archiveAsset(bz)), isFalse);
      });

      test('extractTarBz2 rejects ../ and absolute entries with '
          'FormatException', () {
        final out = Directory(p.join(root.path, 'out'))..createSync();
        for (final name in ['../evil', 'a/../../evil', '/tmp/evil_abs']) {
          final f = File(p.join(root.path, 'bad.tar.bz2'))
            ..writeAsBytesSync(
              tarBz2({
                name: [1],
              }),
            );
          expect(
            () => extractTarBz2(f.path, out.path),
            throwsA(isA<FormatException>()),
            reason: name,
          );
        }
        expect(File(p.join(root.path, 'evil')).existsSync(), isFalse);
      });

      test('extractTarBz2 writes nested entries into outDir', () {
        final out = Directory(p.join(root.path, 'out'))..createSync();
        final f = File(p.join(root.path, 'ok.tar.bz2'))
          ..writeAsBytesSync(
            tarBz2({
              'pkg/a': [1],
              'pkg/b/c': [2, 3],
            }),
          );
        extractTarBz2(f.path, out.path);
        expect(File(p.join(out.path, 'pkg', 'a')).readAsBytesSync(), [1]);
        expect(File(p.join(out.path, 'pkg', 'b', 'c')).readAsBytesSync(), [
          2,
          3,
        ]);
      });

      test(
        'archive whose top dir != fileName → error, not installed',
        () async {
          final bz = tarBz2({
            'other/x': [1],
          });
          final a = archiveAsset(bz);
          final m = manager(MockClient.streaming((r, _) async => ok(bz)));
          await expectLater(m.install(a).drain<void>(), throwsA(anything));
          expect(
            Directory(p.join(root.path, 'w', 'pkg')).existsSync(),
            isFalse,
          );
          expect(
            Directory(p.join(root.path, 'w', 'other')).existsSync(),
            isFalse,
          );
          expect(await m.isInstalled(a), isFalse);
        },
      );

      test('corrupt archive → error, no completed dir left behind', () async {
        final garbage = utf8.encode('this is definitely not bzip2 data!!');
        final a = archiveAsset(garbage);
        final m = manager(MockClient.streaming((r, _) async => ok(garbage)));
        await expectLater(m.install(a).drain<void>(), throwsA(anything));
        expect(Directory(p.join(root.path, 'w', 'pkg')).existsSync(), isFalse);
        expect(
          Directory(p.join(root.path, 'w', '.extracting')).existsSync(),
          isFalse,
        );
        expect(await m.isInstalled(a), isFalse);
      });

      test('truncated bz2 → error, no completed dir left behind', () async {
        final bz = tarBz2({'pkg/model': seqBytes(5000)});
        final cut = bz.sublist(0, bz.length ~/ 2);
        final a = archiveAsset(cut);
        final m = manager(MockClient.streaming((r, _) async => ok(cut)));
        await expectLater(m.install(a).drain<void>(), throwsA(anything));
        expect(Directory(p.join(root.path, 'w', 'pkg')).existsSync(), isFalse);
        expect(await m.isInstalled(a), isFalse);
      });
    });

    group('remove', () {
      test('remove on a never-installed asset does not throw', () async {
        final m = manager(MockClient((_) async => fail('no request expected')));
        await m.remove(asset());
        expect(await m.isInstalled(asset()), isFalse);
      });

      test('remove twice does not throw', () async {
        final m = manager(MockClient.streaming((r, _) async => ok(body)));
        await m.install(asset()).drain<void>();
        await m.remove(asset());
        await m.remove(asset());
        expect(assetDir('m1').existsSync(), isFalse);
      });

      test('remove deletes extracted dirs and .part files, leaves other '
          'assets', () async {
        final bz = tarBz2({
          'pkg/x': [1],
        });
        final m = manager(MockClient.streaming((r, _) async => ok(bz)));
        await m.install(archiveAsset(bz)).drain<void>();
        File(p.join(assetDir('w').path, 'junk.part')).writeAsBytesSync([1]);
        final other = assetDir('other')..createSync();
        File(p.join(other.path, 'keep')).writeAsBytesSync([1]);
        await m.remove(archiveAsset(bz));
        expect(assetDir('w').existsSync(), isFalse);
        expect(await m.isInstalled(archiveAsset(bz)), isFalse);
        expect(File(p.join(other.path, 'keep')).existsSync(), isTrue);
      });

      test('after remove, install downloads again', () async {
        var calls = 0;
        final m = manager(
          MockClient.streaming((r, _) async {
            calls++;
            return ok(body);
          }),
        );
        await m.install(asset()).drain<void>();
        await m.remove(asset());
        await m.install(asset()).drain<void>();
        expect(calls, 2);
        expect(await m.isInstalled(asset()), isTrue);
      });
    });

    group('zero-byte files', () {
      test('zero-byte file downloads, exists and is installed', () async {
        final m = manager(MockClient.streaming((r, _) async => ok([])));
        final a = asset(size: 0);
        final events = await m.install(a).toList();
        final f = File(p.join(assetDir('m1').path, 'a.bin'));
        expect(f.existsSync(), isTrue);
        expect(f.lengthSync(), 0);
        expect(await m.isInstalled(a), isTrue);
        expect(events.last.receivedBytes, 0);
        expect(events.last.totalBytes, 0);
      });

      test('zero-byte file with a non-zero sizeBytes hint', () async {
        final m = manager(MockClient.streaming((r, _) async => ok([])));
        final events = await m.install(asset(size: 100)).toList();
        expect(File(p.join(assetDir('m1').path, 'a.bin')).lengthSync(), 0);
        expect(events.last.receivedBytes, 0);
        expect(await m.isInstalled(asset(size: 100)), isTrue);
      });

      test('zero-byte file among others: progress ends at 1.0', () async {
        final a = ModelAsset(
          id: 'multi',
          displayName: 'multi',
          files: const [
            ModelFile(url: 'https://h/empty', fileName: 'empty', sizeBytes: 0),
            ModelFile(url: 'https://h/full', fileName: 'full', sizeBytes: 5),
          ],
        );
        final m = manager(
          MockClient.streaming(
            (r, _) async => ok(r.url.path == '/empty' ? [] : [1, 2, 3, 4, 5]),
          ),
        );
        final events = await m.install(a).toList();
        expectMonotonic(events);
        expect(events.last.fraction, 1.0);
        expect(File(p.join(assetDir('multi').path, 'empty')).lengthSync(), 0);
        expect(await m.isInstalled(a), isTrue);
      });

      test(
        'a pre-existing zero-byte final file is accepted (no request)',
        () async {
          assetDir('m1').createSync();
          File(p.join(assetDir('m1').path, 'a.bin')).writeAsBytesSync([]);
          final m = manager(
            MockClient((_) async => fail('no request expected')),
          );
          expect(await m.isInstalled(asset(size: 0)), isTrue);
          await m.install(asset(size: 0)).drain<void>();
        },
      );
    });
  });
}
