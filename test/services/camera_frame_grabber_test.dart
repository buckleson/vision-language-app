import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mocktail/mocktail.dart';
import 'package:vision_live/services/camera_frame_grabber.dart';

class _MockCam extends Mock implements CameraController {}

late Directory _tmp;

Future<XFile> _jpegFile(int w, int h, String name) async {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(200, 100, 50));
  final f = File('${_tmp.path}/$name.jpg');
  await f.writeAsBytes(img.encodeJpg(image));
  return XFile(f.path);
}

bool _isJpeg(Uint8List b) =>
    b.length > 4 &&
    b[0] == 0xFF &&
    b[1] == 0xD8 &&
    b[b.length - 2] == 0xFF &&
    b[b.length - 1] == 0xD9;

void main() {
  late _MockCam cam;
  late CameraFrameGrabber grabber;

  setUpAll(() async {
    _tmp = await Directory.systemTemp.createTemp('frame_grabber_test');
  });

  tearDownAll(() async {
    await _tmp.delete(recursive: true);
  });

  setUp(() {
    cam = _MockCam();
    grabber = CameraFrameGrabber(cam);
  });

  group('downscaling', () {
    for (final (w, h) in [
      (2000, 1000),
      (1000, 3000),
      (maxImageSide + 1, maxImageSide + 1),
      (4032, 3024),
    ]) {
      test('${w}x$h -> longest side <= maxImageSide, valid JPEG', () async {
        final file = await _jpegFile(w, h, 'big_${w}x$h');
        when(() => cam.takePicture()).thenAnswer((_) async => file);
        final out = await grabber.captureFrame();
        expect(_isJpeg(out), isTrue);
        final decoded = img.decodeJpg(out);
        expect(decoded, isNotNull);
        final longest = decoded!.width > decoded.height
            ? decoded.width
            : decoded.height;
        expect(longest, lessThanOrEqualTo(maxImageSide));
        expect(longest, maxImageSide); // scaled to the cap, not further
        // Aspect ratio preserved (within rounding).
        expect(decoded.width / decoded.height, closeTo(w / h, 0.01));
      });
    }

    test('exactly maxImageSide px is not resized', () async {
      final file = await _jpegFile(maxImageSide, 300, 'exact');
      when(() => cam.takePicture()).thenAnswer((_) async => file);
      final decoded = img.decodeJpg(await grabber.captureFrame())!;
      expect(decoded.width, maxImageSide);
      expect(decoded.height, 300);
    });

    test('small image is not upscaled', () async {
      final file = await _jpegFile(320, 240, 'small');
      when(() => cam.takePicture()).thenAnswer((_) async => file);
      final out = await grabber.captureFrame();
      expect(_isJpeg(out), isTrue);
      final decoded = img.decodeJpg(out)!;
      expect(decoded.width, 320);
      expect(decoded.height, 240);
    });

    test('small portrait image is not upscaled', () async {
      final file = await _jpegFile(10, 400, 'small_portrait');
      when(() => cam.takePicture()).thenAnswer((_) async => file);
      final decoded = img.decodeJpg(await grabber.captureFrame())!;
      expect(decoded.width, 10);
      expect(decoded.height, 400);
    });

    test('PNG input becomes a JPEG', () async {
      final image = img.Image(width: 1500, height: 100);
      final f = File('${_tmp.path}/in.png');
      await f.writeAsBytes(img.encodePng(image));
      when(() => cam.takePicture()).thenAnswer((_) async => XFile(f.path));
      final out = await grabber.captureFrame();
      expect(_isJpeg(out), isTrue);
      expect(img.decodeJpg(out)!.width, maxImageSide);
    });

    test('undecodable bytes are returned unchanged', () async {
      final junk = Uint8List.fromList(List.generate(500, (i) => (i * 7) % 256));
      final f = File('${_tmp.path}/junk.jpg');
      await f.writeAsBytes(junk);
      when(() => cam.takePicture()).thenAnswer((_) async => XFile(f.path));
      final out = await grabber.captureFrame();
      expect(out, junk);
    });

    test('empty file is returned unchanged', () async {
      final f = File('${_tmp.path}/empty.jpg');
      await f.writeAsBytes(const []);
      when(() => cam.takePicture()).thenAnswer((_) async => XFile(f.path));
      expect(await grabber.captureFrame(), isEmpty);
    });
  });

  group('downscaleImage', () {
    Uint8List jpeg(int w, int h) {
      final image = img.Image(width: w, height: h);
      img.fill(image, color: img.ColorRgb8(10, 120, 240));
      return img.encodeJpg(image);
    }

    test('bound is 512 px', () {
      expect(maxImageSide, 512);
    });

    for (final (label, w, h) in [
      ('landscape', 2000, 1000),
      ('portrait', 900, 1800),
      ('square', 1500, 1500),
      ('wide strip', 3000, 30),
      ('tall strip', 30, 3000),
      ('just over', maxImageSide + 1, maxImageSide),
    ]) {
      test('$label ${w}x$h -> longest == maxImageSide, aspect kept', () {
        final out = downscaleImage(jpeg(w, h));
        expect(_isJpeg(out), isTrue);
        final d = img.decodeJpg(out)!;
        final longest = d.width > d.height ? d.width : d.height;
        final shortest = d.width > d.height ? d.height : d.width;
        expect(longest, maxImageSide);
        expect(shortest, greaterThanOrEqualTo(1));
        final expectedShort = (w < h ? w : h) * maxImageSide / (w > h ? w : h);
        expect(shortest, closeTo(expectedShort, 1.0));
        expect(d.width >= d.height, w >= h, reason: 'orientation kept');
      });
    }

    for (final (label, w, h) in [
      ('landscape', 400, 300),
      ('portrait', 300, 400),
      ('square', 200, 200),
      ('square at bound', maxImageSide, maxImageSide),
      ('1x1', 1, 1),
    ]) {
      test('$label ${w}x$h is never upscaled', () {
        final out = downscaleImage(jpeg(w, h));
        expect(_isJpeg(out), isTrue);
        final d = img.decodeJpg(out)!;
        expect(d.width, w);
        expect(d.height, h);
      });
    }

    test('PNG input is re-encoded as JPEG', () {
      final png = img.encodePng(img.Image(width: 50, height: 40));
      final out = downscaleImage(png);
      expect(_isJpeg(out), isTrue);
      expect(img.decodeJpg(out)!.width, 50);
    });

    test('undecodable bytes are returned unchanged', () {
      final junk = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
      expect(downscaleImage(junk), same(junk));
    });

    test('truncated JPEG is returned unchanged or as a valid JPEG', () {
      final truncated = Uint8List.sublistView(jpeg(800, 600), 0, 20);
      final out = downscaleImage(truncated);
      expect(out, anyOf(equals(truncated), predicate<Uint8List>(_isJpeg)));
    });

    test('empty input is returned unchanged', () {
      expect(downscaleImage(Uint8List(0)), isEmpty);
    });
  });

  group('serialization', () {
    test('second takePicture starts only after the first completes', () async {
      final small = await _jpegFile(16, 16, 'ser');
      final first = Completer<XFile>();
      final second = Completer<XFile>();
      final pending = [first, second];
      var calls = 0;
      when(() => cam.takePicture()).thenAnswer((_) {
        return pending[calls++].future;
      });

      final f1 = grabber.captureFrame();
      final f2 = grabber.captureFrame();
      await pumpEventQueue();
      expect(calls, 1, reason: 'second call must wait for the first');

      first.complete(small);
      await f1;
      await pumpEventQueue();
      expect(calls, 2);
      second.complete(small);
      await f2;
    });

    test('three concurrent calls run strictly one at a time', () async {
      final small = await _jpegFile(16, 16, 'ser3');
      var active = 0;
      var maxActive = 0;
      var calls = 0;
      when(() => cam.takePicture()).thenAnswer((_) async {
        calls++;
        active++;
        if (active > maxActive) maxActive = active;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        active--;
        return small;
      });
      final results = await Future.wait([
        grabber.captureFrame(),
        grabber.captureFrame(),
        grabber.captureFrame(),
      ]);
      expect(calls, 3);
      expect(maxActive, 1);
      for (final r in results) {
        expect(_isJpeg(r), isTrue);
      }
    });

    test('failure of one call does not block the next', () async {
      final small = await _jpegFile(16, 16, 'fail');
      var calls = 0;
      when(() => cam.takePicture()).thenAnswer((_) async {
        if (calls++ == 0) throw CameraException('busy', 'in progress');
        return small;
      });
      final f1 = grabber.captureFrame();
      final f2 = grabber.captureFrame();
      await expectLater(f1, throwsA(isA<CameraException>()));
      final out = await f2.timeout(const Duration(seconds: 10));
      expect(_isJpeg(out), isTrue);
      // And a later, non-concurrent call also works.
      expect(_isJpeg(await grabber.captureFrame()), isTrue);
      expect(calls, 3);
    });

    test('failure while reading the file does not block the next', () async {
      final small = await _jpegFile(16, 16, 'readfail');
      var calls = 0;
      when(() => cam.takePicture()).thenAnswer((_) async {
        if (calls++ == 0) return XFile('${_tmp.path}/does_not_exist.jpg');
        return small;
      });
      final f1 = grabber.captureFrame();
      final f2 = grabber.captureFrame();
      await expectLater(f1, throwsA(anything));
      expect(_isJpeg(await f2.timeout(const Duration(seconds: 10))), isTrue);
    });

    test(
      'a failed call that was awaited by nobody does not leak an error',
      () async {
        final small = await _jpegFile(16, 16, 'unawaited');
        var calls = 0;
        when(() => cam.takePicture()).thenAnswer((_) async {
          if (calls++ == 0) throw CameraException('x', 'y');
          return small;
        });
        // Swallow the first error explicitly; the internal chain must not
        // produce an extra unhandled error.
        unawaited(grabber.captureFrame().catchError((_) => Uint8List(0)));
        expect(_isJpeg(await grabber.captureFrame()), isTrue);
      },
    );
  });
}
