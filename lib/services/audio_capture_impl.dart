import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

import 'contracts.dart';

/// Converts a stream of little-endian Int16 PCM byte chunks into
/// Float32 samples in [-1, 1]. Carries a dangling odd byte to the next chunk.
class Pcm16Decoder {
  int? _carry;

  /// Decodes [bytes]; returns the samples completed by this chunk.
  Float32List add(Uint8List bytes) {
    final carry = _carry;
    final total = bytes.length + (carry == null ? 0 : 1);
    final count = total ~/ 2;
    final out = Float32List(count);
    var i = 0; // index into bytes
    for (var n = 0; n < count; n++) {
      final int lo;
      if (n == 0 && carry != null) {
        lo = carry;
      } else {
        lo = bytes[i++];
      }
      final hi = bytes[i++];
      var v = (hi << 8) | lo;
      if (v >= 0x8000) v -= 0x10000;
      out[n] = v / 32768.0;
    }
    if (bytes.isNotEmpty) _carry = i < bytes.length ? bytes[i] : null;
    return out;
  }
}

/// [AudioCapture] using `record`: mono 16 kHz PCM16 stream as Float32.
class MicAudioCapture implements AudioCapture {
  MicAudioCapture({AudioRecorder? recorder})
    : _recorder = recorder ?? AudioRecorder();

  final AudioRecorder _recorder;
  StreamController<Float32List>? _controller;
  StreamSubscription<Uint8List>? _sub;

  @override
  Stream<Float32List> start() {
    if (_controller != null) throw StateError('Audio capture already running');
    final decoder = Pcm16Decoder();
    final controller = StreamController<Float32List>();
    _controller = controller;
    () async {
      try {
        final raw = await _recorder.startStream(
          const RecordConfig(
            encoder: AudioEncoder.pcm16bits,
            sampleRate: 16000,
            numChannels: 1,
            // Hands-free mode: keep our own TTS reply out of the mic so it
            // doesn't trigger VAD barge-in.
            echoCancel: true,
            noiseSuppress: true,
          ),
        );
        if (_controller != controller) {
          return; // stopped before the recorder came up
        }
        _sub = raw.listen(
          (chunk) {
            final samples = decoder.add(chunk);
            if (samples.isNotEmpty) controller.add(samples);
          },
          onError: controller.addError,
          onDone: controller.close,
        );
      } catch (e, st) {
        controller.addError(e, st);
        await controller.close();
      }
    }();
    return controller.stream;
  }

  @override
  Future<void> stop() async {
    final controller = _controller;
    _controller = null;
    await _sub?.cancel();
    _sub = null;
    await _recorder.stop();
    await controller?.close();
  }
}
