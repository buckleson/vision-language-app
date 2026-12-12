import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:record/record.dart';
import 'package:vision_live/services/audio_capture_impl.dart';

class _MockRecorder extends Mock implements AudioRecorder {}

/// Reference decoder: little-endian int16 / 32768.
List<double> _reference(Uint8List bytes) {
  final bd = ByteData.sublistView(bytes);
  return [
    for (var i = 0; i + 1 < bytes.length; i += 2)
      bd.getInt16(i, Endian.little) / 32768.0,
  ];
}

/// Accepts either /32768 or /32767 scaling.
Matcher _sample(int raw) =>
    anyOf(closeTo(raw / 32768.0, 1e-6), closeTo(raw / 32767.0, 1e-6));

void _expectInRange(Float32List out) {
  for (final v in out) {
    expect(v, inInclusiveRange(-1.0, 1.0));
  }
}

void main() {
  group('Pcm16Decoder', () {
    test('decodes little-endian int16 to [-1, 1]', () {
      final d = Pcm16Decoder();
      final out = d.add(
        Uint8List.fromList([0x00, 0x00, 0x00, 0x40, 0x00, 0x80, 0xFF, 0x7F]),
      );
      expect(out.length, 4);
      expect(out[0], 0);
      expect(out[1], closeTo(0.5, 1e-6));
      expect(out[2], -1.0);
      expect(out[3], closeTo(32767 / 32768, 1e-6));
    });

    test('carries odd trailing byte to the next chunk', () {
      final d = Pcm16Decoder();
      final a = d.add(Uint8List.fromList([0x00, 0x40, 0x00]));
      expect(a.length, 1);
      final b = d.add(Uint8List.fromList([0x40, 0x00, 0x80]));
      expect(b.length, 2);
      expect(b[0], closeTo(0.5, 1e-6));
      expect(b[1], -1.0);
    });

    test('single byte chunks and empty chunks', () {
      final d = Pcm16Decoder();
      expect(d.add(Uint8List(0)), isEmpty);
      expect(d.add(Uint8List.fromList([0x00])), isEmpty);
      final out = d.add(Uint8List.fromList([0x40]));
      expect(out.length, 1);
      expect(out[0], closeTo(0.5, 1e-6));
    });

    test('empty input on a fresh decoder returns an empty Float32List', () {
      final out = Pcm16Decoder().add(Uint8List(0));
      expect(out, isA<Float32List>());
      expect(out, isEmpty);
    });

    test('empty chunk does not drop a pending carry byte', () {
      final d = Pcm16Decoder();
      expect(d.add(Uint8List.fromList([0xFF])), isEmpty);
      expect(d.add(Uint8List(0)), isEmpty);
      expect(d.add(Uint8List(0)), isEmpty);
      final out = d.add(Uint8List.fromList([0x7F]));
      expect(out.length, 1);
      expect(out[0], _sample(32767));
    });

    test('single byte then a long chunk completes the carried sample', () {
      final d = Pcm16Decoder();
      expect(d.add(Uint8List.fromList([0x00])), isEmpty);
      // 0x00 + 0x80 -> -32768, then 0x00,0x40 -> 16384, trailing 0x01 carried.
      final out = d.add(Uint8List.fromList([0x80, 0x00, 0x40, 0x01]));
      expect(out.length, 2);
      expect(out[0], -1.0);
      expect(out[1], _sample(16384));
      // 0x01 + 0x00 -> 1
      final tail = d.add(Uint8List.fromList([0x00]));
      expect(tail.length, 1);
      expect(tail[0], _sample(1));
    });

    test('extremes: 0x7FFF, 0x8000 and 0', () {
      final out = Pcm16Decoder().add(
        Uint8List.fromList([0xFF, 0x7F, 0x00, 0x80, 0x00, 0x00]),
      );
      expect(out.length, 3);
      expect(out[0], _sample(32767));
      expect(out[0], lessThanOrEqualTo(1.0));
      expect(out[1], -1.0);
      expect(out[2], 0.0);
      _expectInRange(out);
    });

    test('-1 (0xFFFF) and +1 (0x0001) are tiny values of correct sign', () {
      final out = Pcm16Decoder().add(
        Uint8List.fromList([0xFF, 0xFF, 0x01, 0x00]),
      );
      expect(out[0], _sample(-1));
      expect(out[0], lessThan(0));
      expect(out[1], _sample(1));
      expect(out[1], greaterThan(0));
    });

    test('every 16-bit value decodes to [-1, 1] and matches reference', () {
      final bytes = Uint8List(65536 * 2);
      final bd = ByteData.sublistView(bytes);
      for (var v = 0; v < 65536; v++) {
        bd.setUint16(v * 2, v, Endian.little);
      }
      final out = Pcm16Decoder().add(bytes);
      expect(out.length, 65536);
      _expectInRange(out);
      final ref = _reference(bytes);
      for (var i = 0; i < out.length; i++) {
        final raw = bd.getInt16(i * 2, Endian.little);
        expect(out[i], _sample(raw), reason: 'value $raw');
        expect(out[i], closeTo(ref[i], 1e-4));
      }
    });

    test('long buffer (1 MB) decodes fully and matches reference', () {
      final rnd = Random(42);
      final bytes = Uint8List.fromList(
        List.generate(1 << 20, (_) => rnd.nextInt(256)),
      );
      final out = Pcm16Decoder().add(bytes);
      expect(out.length, bytes.length ~/ 2);
      final ref = _reference(bytes);
      for (var i = 0; i < out.length; i++) {
        expect(out[i], closeTo(ref[i], 1e-4));
      }
      _expectInRange(out);
    });

    test('odd-length chunks across many calls equal one-shot decode', () {
      final rnd = Random(7);
      final bytes = Uint8List.fromList(
        List.generate(10001, (_) => rnd.nextInt(256)),
      );
      final d = Pcm16Decoder();
      final collected = <double>[];
      var pos = 0;
      var calls = 0;
      while (pos < bytes.length) {
        // Mostly odd sizes, including 0 and 1.
        final size = min(
          rnd.nextInt(8) * 2 + 1 - (calls % 5 == 0 ? 1 : 0),
          bytes.length - pos,
        );
        collected.addAll(d.add(Uint8List.sublistView(bytes, pos, pos + size)));
        pos += size;
        calls++;
      }
      expect(calls, greaterThan(100));
      final ref = _reference(bytes);
      expect(collected.length, ref.length);
      expect(collected.length, 5000); // last byte still carried
      for (var i = 0; i < ref.length; i++) {
        expect(collected[i], closeTo(ref[i], 1e-4), reason: 'sample $i');
      }
    });

    test('one byte at a time', () {
      final bytes = Uint8List.fromList([0x00, 0x40, 0x00, 0x80, 0xFF, 0x7F]);
      final d = Pcm16Decoder();
      final lengths = <int>[];
      final collected = <double>[];
      for (final b in bytes) {
        final out = d.add(Uint8List.fromList([b]));
        lengths.add(out.length);
        collected.addAll(out);
      }
      expect(lengths, [0, 1, 0, 1, 0, 1]);
      expect(collected[0], closeTo(0.5, 1e-6));
      expect(collected[1], -1.0);
      expect(collected[2], _sample(32767));
    });

    test('Uint8List view with nonzero offsetInBytes (sublistView)', () {
      // Backing buffer with junk around the payload.
      final backing = Uint8List.fromList([
        0xAA, 0xBB, 0xCC, // junk (odd offset => misaligned for int16)
        0x00, 0x40, 0x00, 0x80, 0xFF, 0x7F, //payload
        0xDD, 0xEE, // junk
      ]);
      final view = Uint8List.sublistView(backing, 3, 9);
      expect(view.offsetInBytes, 3);
      final out = Pcm16Decoder().add(view);
      expect(out.length, 3);
      expect(out[0], closeTo(0.5, 1e-6));
      expect(out[1], -1.0);
      expect(out[2], _sample(32767));
    });

    test('Uint8List view with even nonzero offset', () {
      final backing = Uint8List.fromList([0x11, 0x22, 0x00, 0x40, 0x33, 0x44]);
      final view = Uint8List.view(backing.buffer, 2, 2);
      expect(view.offsetInBytes, 2);
      final out = Pcm16Decoder().add(view);
      expect(out.length, 1);
      expect(out[0], closeTo(0.5, 1e-6));
    });

    test('odd-length views with offsets carry correctly', () {
      final backing = Uint8List.fromList([0x99, 0x00, 0x40, 0x00, 0x80, 0x99]);
      final d = Pcm16Decoder();
      final a = d.add(Uint8List.sublistView(backing, 1, 4)); // 00 40 00
      expect(a.length, 1);
      expect(a[0], closeTo(0.5, 1e-6));
      final b = d.add(Uint8List.sublistView(backing, 4, 5)); // 80
      expect(b.length, 1);
      expect(b[0], -1.0);
    });

    test('does not mutate the input buffer', () {
      final bytes = Uint8List.fromList([1, 2, 3, 4, 5]);
      Pcm16Decoder().add(bytes);
      expect(bytes, [1, 2, 3, 4, 5]);
    });
  });

  group('MicAudioCapture', () {
    late _MockRecorder rec;
    late StreamController<Uint8List> raw;

    setUpAll(() {
      registerFallbackValue(const RecordConfig());
    });

    setUp(() {
      rec = _MockRecorder();
      raw = StreamController<Uint8List>();
      when(() => rec.startStream(any())).thenAnswer((_) async => raw.stream);
      when(() => rec.stop()).thenAnswer((_) async => null);
    });

    test(
      'start() emits decoded floats from the recorder byte stream',
      () async {
        final cap = MicAudioCapture(recorder: rec);
        final received = <Float32List>[];
        final sub = cap.start().listen(received.add);
        await pumpEventQueue();
        raw.add(Uint8List.fromList([0x00, 0x40, 0x00]));
        raw.add(Uint8List.fromList([0x80]));
        raw.add(Uint8List.fromList([0xFF])); // incomplete: no emission
        await pumpEventQueue();
        expect(received.length, 2);
        expect(received[0].single, closeTo(0.5, 1e-6));
        expect(received[1].single, -1.0);
        await cap.stop();
        await sub.cancel();
      },
    );

    test('requests mono 16 kHz pcm16 stream', () async {
      final cap = MicAudioCapture(recorder: rec);
      final sub = cap.start().listen((_) {});
      await pumpEventQueue();
      final cfg =
          verify(() => rec.startStream(captureAny())).captured.single
              as RecordConfig;
      expect(cfg.encoder, AudioEncoder.pcm16bits);
      expect(cfg.sampleRate, 16000);
      expect(cfg.numChannels, 1);
      await cap.stop();
      await sub.cancel();
    });

    test('second start() while running throws StateError', () async {
      final cap = MicAudioCapture(recorder: rec);
      final sub = cap.start().listen((_) {});
      expect(() => cap.start(), throwsStateError);
      await pumpEventQueue();
      expect(() => cap.start(), throwsStateError);
      await cap.stop();
      await sub.cancel();
    });

    test('stop() stops the recorder and closes the stream', () async {
      final cap = MicAudioCapture(recorder: rec);
      final done = Completer<void>();
      cap.start().listen((_) {}, onDone: done.complete);
      await pumpEventQueue();
      await cap.stop();
      verify(() => rec.stop()).called(1);
      await done.future.timeout(const Duration(seconds: 2));
    });

    test('start after stop works and emits again', () async {
      final cap = MicAudioCapture(recorder: rec);
      final s1 = cap.start().listen((_) {});
      await pumpEventQueue();
      await cap.stop();
      await s1.cancel();

      final raw2 = StreamController<Uint8List>();
      when(() => rec.startStream(any())).thenAnswer((_) async => raw2.stream);
      final received = <Float32List>[];
      final s2 = cap.start().listen(received.add);
      await pumpEventQueue();
      raw2.add(Uint8List.fromList([0x00, 0x40]));
      await pumpEventQueue();
      expect(received.single.single, closeTo(0.5, 1e-6));
      verify(() => rec.startStream(any())).called(2);
      await cap.stop();
      await s2.cancel();
    });

    test(
      'new session uses a fresh decoder (no carry from previous run)',
      () async {
        final cap = MicAudioCapture(recorder: rec);
        final s1 = cap.start().listen((_) {});
        await pumpEventQueue();
        raw.add(Uint8List.fromList([0xFF])); // dangling byte
        await pumpEventQueue();
        await cap.stop();
        await s1.cancel();

        final raw2 = StreamController<Uint8List>();
        when(() => rec.startStream(any())).thenAnswer((_) async => raw2.stream);
        final received = <Float32List>[];
        final s2 = cap.start().listen(received.add);
        await pumpEventQueue();
        raw2.add(Uint8List.fromList([0x00, 0x40]));
        await pumpEventQueue();
        expect(received.single.single, closeTo(0.5, 1e-6));
        await cap.stop();
        await s2.cancel();
      },
    );

    test(
      'stop() before recorder comes up still stops and allows restart',
      () async {
        final started = Completer<Stream<Uint8List>>();
        when(() => rec.startStream(any())).thenAnswer((_) => started.future);
        final cap = MicAudioCapture(recorder: rec);
        final done = Completer<void>();
        cap.start().listen((_) {}, onDone: done.complete);
        await cap.stop();
        verify(() => rec.stop()).called(1);
        started.complete(raw.stream);
        await pumpEventQueue();
        expect(raw.hasListener, isFalse);
        await done.future.timeout(const Duration(seconds: 2));
        // Not stuck in "running" state.
        when(() => rec.startStream(any())).thenAnswer((_) async => raw.stream);
        final s = cap.start().listen((_) {});
        await cap.stop();
        await s.cancel();
      },
    );

    test('recorder startStream error is forwarded and stream closes', () async {
      when(() => rec.startStream(any())).thenThrow(Exception('no mic'));
      final cap = MicAudioCapture(recorder: rec);
      final errors = <Object>[];
      final done = Completer<void>();
      cap.start().listen((_) {}, onError: errors.add, onDone: done.complete);
      await done.future.timeout(const Duration(seconds: 2));
      expect(errors, hasLength(1));
      await cap.stop();
    });

    test('stop() without start is safe', () async {
      final cap = MicAudioCapture(recorder: rec);
      await cap.stop();
    });
  });
}
