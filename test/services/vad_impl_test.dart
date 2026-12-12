import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vision_live/services/vad_impl.dart';

Float32List _seq(int from, int n) =>
    Float32List.fromList([for (var i = 0; i < n; i++) (from + i).toDouble()]);

void main() {
  group('FrameChunker', () {
    test('buffers until a full frame is available', () {
      final c = FrameChunker(4);
      expect(c.add(_seq(0, 3)), isEmpty);
      expect(c.pending, 3);
      final frames = c.add(_seq(3, 2));
      expect(frames, hasLength(1));
      expect(frames.single, [0, 1, 2, 3]);
      expect(c.pending, 1);
    });

    test('splits one large chunk into many frames, keeps remainder', () {
      final c = FrameChunker(3);
      final frames = c.add(_seq(0, 10));
      expect(frames.map((f) => f.toList()), [
        [0, 1, 2],
        [3, 4, 5],
        [6, 7, 8],
      ]);
      expect(c.pending, 1);
      expect(c.add(_seq(10, 2)).single, [9, 10, 11]);
    });

    test('emitted frames are independent copies', () {
      final c = FrameChunker(2);
      final a = c.add(_seq(0, 2)).single;
      c.add(_seq(5, 2));
      expect(a, [0, 1]);
    });

    test('handles empty chunks and reset', () {
      final c = FrameChunker(2);
      expect(c.add(Float32List(0)), isEmpty);
      c.add(_seq(0, 1));
      c.reset();
      expect(c.pending, 0);
    });
  });

  group('FrameChunker edge cases', () {
    test('a chunk of exactly frameSize yields one frame, no remainder', () {
      final c = FrameChunker(512);
      final frames = c.add(_seq(0, 512));
      expect(frames, hasLength(1));
      expect(frames.single, hasLength(512));
      expect(frames.single, _seq(0, 512));
      expect(c.pending, 0);
    });

    test('exact multiples yield k frames and no remainder', () {
      final c = FrameChunker(4);
      final frames = c.add(_seq(0, 12));
      expect(frames, hasLength(3));
      expect(c.pending, 0);
      expect(frames.expand((f) => f).toList(), _seq(0, 12));
    });

    test('repeated exact-size chunks each yield exactly one frame', () {
      final c = FrameChunker(5);
      for (var k = 0; k < 10; k++) {
        final frames = c.add(_seq(k * 5, 5));
        expect(frames, hasLength(1));
        expect(frames.single, _seq(k * 5, 5));
        expect(c.pending, 0);
      }
    });

    test('remainder is carried across many small calls', () {
      final c = FrameChunker(4);
      final out = <double>[];
      for (var i = 0; i < 11; i++) {
        for (final f in c.add(_seq(i, 1))) {
          out.addAll(f);
        }
        expect(c.pending, (i + 1) % 4);
      }
      expect(out, _seq(0, 8));
      // Remainder [8, 9, 10] completes with the next chunk.
      expect(c.add(_seq(11, 1)).single, [8, 9, 10, 11]);
      expect(c.pending, 0);
    });

    test('remainder then a large chunk: first frame stitches both', () {
      final c = FrameChunker(4);
      expect(c.add(_seq(0, 3)), isEmpty);
      final frames = c.add(_seq(3, 10)); // 13 total → 3 frames, 1 left
      expect(frames.map((f) => f.toList()), [
        [0, 1, 2, 3],
        [4, 5, 6, 7],
        [8, 9, 10, 11],
      ]);
      expect(c.pending, 1);
    });

    test('empty chunk does not disturb the pending remainder', () {
      final c = FrameChunker(4);
      c.add(_seq(0, 3));
      expect(c.add(Float32List(0)), isEmpty);
      expect(c.pending, 3);
      expect(c.add(_seq(3, 1)).single, [0, 1, 2, 3]);
    });

    test('empty chunk on a fresh chunker yields nothing', () {
      final c = FrameChunker(1);
      expect(c.add(Float32List(0)), isEmpty);
      expect(c.pending, 0);
    });

    test('chunk far larger than frameSize (many frames)', () {
      final c = FrameChunker(512);
      const n = 512 * 37 + 100;
      final frames = c.add(_seq(0, n));
      expect(frames, hasLength(37));
      expect(frames.every((f) => f.length == 512), isTrue);
      expect(c.pending, 100);
      expect(frames.expand((f) => f).toList(), _seq(0, 512 * 37));
    });

    test('frameSize 1: every sample is its own frame, nothing pending', () {
      final c = FrameChunker(1);
      final frames = c.add(_seq(0, 7));
      expect(frames, hasLength(7));
      for (var i = 0; i < 7; i++) {
        expect(frames[i], [i.toDouble()]);
      }
      expect(c.pending, 0);
      expect(c.add(_seq(7, 1)).single, [7]);
    });

    test('reset drops the remainder: next frame starts fresh', () {
      final c = FrameChunker(3);
      c.add(_seq(100, 2));
      c.reset();
      expect(c.add(_seq(0, 3)).single, [0, 1, 2]);
    });

    test('frames are not views of the caller\'s input buffer', () {
      final c = FrameChunker(3);
      final input = _seq(0, 3);
      final frame = c.add(input).single;
      input[0] = 99;
      expect(frame[0], 0);
    });

    test('pending stays < frameSize after any add', () {
      final rnd = Random(7);
      final c = FrameChunker(13);
      for (var i = 0; i < 500; i++) {
        c.add(Float32List(rnd.nextInt(60)));
        expect(c.pending, inInclusiveRange(0, 12));
      }
    });

    test('property: random chunking conserves samples and order (seeded)', () {
      final rnd = Random(42);
      for (var trial = 0; trial < 200; trial++) {
        final frameSize = 1 + rnd.nextInt(600);
        final c = FrameChunker(frameSize);
        var produced = 0;
        var sent = 0;
        final out = <double>[];
        final chunks = rnd.nextInt(40);
        for (var k = 0; k < chunks; k++) {
          // Mix empty, tiny, exact and huge chunks.
          final len = switch (rnd.nextInt(4)) {
            0 => 0,
            1 => 1 + rnd.nextInt(5),
            2 => frameSize,
            _ => rnd.nextInt(frameSize * 5 + 1),
          };
          final frames = c.add(_seq(sent, len));
          sent += len;
          for (final f in frames) {
            expect(f.length, frameSize);
            out.addAll(f);
          }
          produced += frames.length * frameSize;
          expect(produced + c.pending, sent);
          expect(c.pending, lessThan(frameSize));
        }
        expect(produced, (sent ~/ frameSize) * frameSize);
        expect(c.pending, sent % frameSize);
        expect(out, _seq(0, produced), reason: 'trial $trial order');
      }
    });
  });

  group('SileroVad pre-load guards (no native code)', () {
    test('process before load emits a StateError', () async {
      final vad = SileroVad(modelPath: '/nonexistent/silero_vad.onnx');
      await expectLater(
        vad.process(const Stream<Float32List>.empty()),
        emitsError(isA<StateError>()),
      );
    });

    test('process before load does not consume the PCM stream', () async {
      final vad = SileroVad(modelPath: '/nonexistent/silero_vad.onnx');
      final pcm = StreamController<Float32List>();
      await expectLater(
        vad.process(pcm.stream),
        emitsInOrder([emitsError(isA<StateError>()), emitsDone]),
      );
      expect(pcm.hasListener, isFalse);
    });

    test('dispose before load is a no-op and can repeat', () async {
      final vad = SileroVad(modelPath: '/nonexistent/silero_vad.onnx');
      await vad.dispose();
      await vad.dispose();
    });

    test('Silero constants: 512-sample window at 16 kHz', () {
      expect(SileroVad.windowSize, 512);
      expect(SileroVad.sampleRate, 16000);
    });
  });
}
