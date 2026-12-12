import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vision_live/domain/models.dart';
import 'package:vision_live/services/contracts.dart';
import 'package:vision_live/services/stt_qwen_impl.dart';
import 'package:vision_live/services/vlm_service_impl.dart';

/// Parsed view of a canonical 44-byte-header WAV.
class _Wav {
  _Wav(this.bytes) : b = ByteData.sublistView(bytes);
  final Uint8List bytes;
  final ByteData b;
  String tag(int o) => String.fromCharCodes(bytes.sublist(o, o + 4));
  int u16(int o) => b.getUint16(o, Endian.little);
  int u32(int o) => b.getUint32(o, Endian.little);
  int sample(int i) => b.getInt16(44 + 2 * i, Endian.little);
}

void main() {
  test('encodeWav16 writes a valid 16 kHz mono 16-bit WAV', () {
    final wav = encodeWav16(Float32List.fromList([0, 1, -1, 2, 0.5]), 16000);
    final b = ByteData.sublistView(wav);
    String tag(int o) => String.fromCharCodes(wav.sublist(o, o + 4));
    expect(wav.length, 44 + 5 * 2);
    expect(tag(0), 'RIFF');
    expect(tag(8), 'WAVE');
    expect(tag(36), 'data');
    expect(b.getUint32(4, Endian.little), wav.length - 8);
    expect(b.getUint32(24, Endian.little), 16000);
    expect(b.getUint16(22, Endian.little), 1);
    expect(b.getUint16(34, Endian.little), 16);
    expect(b.getUint32(40, Endian.little), 10);
    expect(b.getInt16(44, Endian.little), 0);
    expect(b.getInt16(46, Endian.little), 32767);
    expect(b.getInt16(48, Endian.little), -32767);
    expect(b.getInt16(50, Endian.little), 32767, reason: 'clamped');
    expect(b.getInt16(52, Endian.little), 16384);
  });

  group('encodeWav16 header', () {
    test('every header field for n samples at 16 kHz', () {
      const n = 7;
      final w = _Wav(encodeWav16(Float32List(n), 16000));
      expect(w.bytes.length, 44 + 2 * n);
      expect(w.tag(0), 'RIFF');
      expect(w.u32(4), 36 + 2 * n); // RIFF chunk size = file size - 8
      expect(w.tag(8), 'WAVE');
      expect(w.tag(12), 'fmt ');
      expect(w.u32(16), 16); // PCM fmt chunk size
      expect(w.u16(20), 1); // audio format PCM
      expect(w.u16(22), 1); // mono
      expect(w.u32(24), 16000); // sample rate
      expect(w.u32(28), 16000 * 1 * 2); // byte rate
      expect(w.u16(32), 2); // block align
      expect(w.u16(34), 16); // bits per sample
      expect(w.tag(36), 'data');
      expect(w.u32(40), 2 * n);
    });

    test('fields are little-endian at the byte level', () {
      final bytes = encodeWav16(Float32List(3), 16000);
      // 16000 = 0x00003E80 → 80 3E 00 00
      expect(bytes.sublist(24, 28), [0x80, 0x3E, 0x00, 0x00]);
      // byte rate 32000 = 0x00007D00 → 00 7D 00 00
      expect(bytes.sublist(28, 32), [0x00, 0x7D, 0x00, 0x00]);
      // RIFF size 36 + 6 = 42 = 0x2A
      expect(bytes.sublist(4, 8), [0x2A, 0x00, 0x00, 0x00]);
      // fmt size 16, PCM 1, mono 1
      expect(bytes.sublist(16, 24), [16, 0, 0, 0, 1, 0, 1, 0]);
      // block align 2, bits 16
      expect(bytes.sublist(32, 36), [2, 0, 16, 0]);
      // data size 6
      expect(bytes.sublist(40, 44), [6, 0, 0, 0]);
    });

    test('samples are little-endian int16', () {
      // 0.5 → 16384 = 0x4000 → 00 40; -0.5 → -16384 = 0xC000 → 00 C0
      final bytes = encodeWav16(Float32List.fromList([0.5, -0.5]), 16000);
      expect(bytes.sublist(44, 48), [0x00, 0x40, 0x00, 0xC0]);
    });

    for (final rate in [8000, 22050, 44100, 48000]) {
      test('sample rate $rate: rate and byte rate follow', () {
        final w = _Wav(encodeWav16(Float32List(2), rate));
        expect(w.u32(24), rate);
        expect(w.u32(28), rate * 2);
        expect(w.u16(32), 2);
      });
    }

    test('empty input: header only, sizes consistent', () {
      final w = _Wav(encodeWav16(Float32List(0), 16000));
      expect(w.bytes.length, 44);
      expect(w.tag(0), 'RIFF');
      expect(w.u32(4), 36);
      expect(w.tag(8), 'WAVE');
      expect(w.tag(36), 'data');
      expect(w.u32(40), 0);
    });

    test('data length is 2*n for many sizes', () {
      for (final n in [0, 1, 2, 3, 511, 512, 16000, 16001]) {
        final w = _Wav(encodeWav16(Float32List(n), 16000));
        expect(w.u32(40), 2 * n, reason: 'n=$n');
        expect(w.bytes.length, 44 + 2 * n, reason: 'n=$n');
        expect(w.u32(4), w.bytes.length - 8, reason: 'n=$n');
      }
    });

    test('returned bytes are exactly the WAV (no extra buffer)', () {
      final wav = encodeWav16(Float32List(10), 16000);
      expect(wav.offsetInBytes, 0);
      expect(wav.buffer.lengthInBytes, wav.length);
    });
  });

  group('encodeWav16 samples', () {
    test('clips values above 1 to full-scale positive', () {
      final w = _Wav(
        encodeWav16(
          Float32List.fromList([1.0, 1.0001, 2, 1000, double.infinity]),
          16000,
        ),
      );
      for (var i = 0; i < 5; i++) {
        expect(w.sample(i), 32767, reason: 'index $i');
      }
    });

    test('clips values below -1 to full-scale negative (symmetric)', () {
      final w = _Wav(
        encodeWav16(
          Float32List.fromList([
            -1.0,
            -1.0001,
            -2,
            -1000,
            double.negativeInfinity,
          ]),
          16000,
        ),
      );
      for (var i = 0; i < 5; i++) {
        // -1 maps to -32767 (symmetric scaling); never wraps to positive.
        expect(w.sample(i), -32767, reason: 'index $i');
      }
    });

    test('zero and tiny values encode as 0', () {
      final w = _Wav(
        encodeWav16(Float32List.fromList([0, 1e-9, -1e-9]), 16000),
      );
      expect([w.sample(0), w.sample(1), w.sample(2)], [0, 0, 0]);
    });

    test('in-range values scale by 32767 with rounding, sign preserved', () {
      final values = [0.25, -0.25, 0.1, -0.1, 0.999, -0.999];
      final w = _Wav(encodeWav16(Float32List.fromList(values), 16000));
      for (var i = 0; i < values.length; i++) {
        final f = Float32List.fromList([values[i]])[0];
        expect(w.sample(i), (f * 32767).round(), reason: '${values[i]}');
      }
    });

    test('output is monotonic in the input over [-1.5, 1.5]', () {
      final input = Float32List.fromList([
        for (var i = -150; i <= 150; i++) i / 100,
      ]);
      final w = _Wav(encodeWav16(input, 16000));
      for (var i = 1; i < input.length; i++) {
        expect(w.sample(i), greaterThanOrEqualTo(w.sample(i - 1)));
      }
    });

    test('input is not mutated', () {
      final input = Float32List.fromList([2, -2, 0.5]);
      encodeWav16(input, 16000);
      expect(input, [2, -2, 0.5]);
    });
  });

  group('QwenAsrSpeechToText pre-load guards (no native code)', () {
    test('transcribe before load throws StateError', () async {
      final stt = QwenAsrSpeechToText(
        modelPath: '/nonexistent/m.gguf',
        projectorPath: '/nonexistent/p.gguf',
      );
      await expectLater(
        stt.transcribe(Float32List(16000)),
        throwsA(isA<StateError>()),
      );
    });

    test('dispose before load is a no-op and can repeat', () async {
      final stt = QwenAsrSpeechToText(
        modelPath: '/nonexistent/m.gguf',
        projectorPath: '/nonexistent/p.gguf',
      );
      await stt.dispose();
      await stt.dispose();
      await expectLater(
        stt.transcribe(Float32List(0)),
        throwsA(isA<StateError>()),
      );
    });
  });

  // LlamadartVlm shares the llamadart dependency; its constructor only stores
  // paths, so the pre-load guards are testable without native code.
  group('LlamadartVlm pre-load guards (no native code)', () {
    LlamadartVlm vlm() => LlamadartVlm(
      modelPath: '/nonexistent/m.gguf',
      projectorPath: '/nonexistent/p.gguf',
    );

    test('is not loaded after construction', () {
      expect(vlm().isLoaded, isFalse);
    });

    test('generate before load throws StateError', () {
      expect(
        () =>
            vlm().generate(const [VlmTurn(role: MessageRole.user, text: 'hi')]),
        throwsA(isA<StateError>()),
      );
    });

    test('generate with an empty conversation before load throws '
        'StateError', () {
      expect(() => vlm().generate(const []), throwsA(isA<StateError>()));
    });

    test('cancel and dispose before load are no-ops', () async {
      final v = vlm();
      await v.cancel();
      await v.dispose();
      await v.dispose();
      expect(v.isLoaded, isFalse);
    });
  });
}
