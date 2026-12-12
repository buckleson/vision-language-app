/// Silero voice-activity detection through sherpa-onnx (see
/// [VoiceActivityDetector]).
library;

import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'contracts.dart';

/// Re-slices arbitrary-size PCM chunks into fixed-size frames.
///
/// Silero needs exactly [frameSize] samples per call; the mic delivers
/// whatever size it likes. Leftover samples wait for the next chunk.
class FrameChunker {
  FrameChunker(this.frameSize) : assert(frameSize > 0);

  final int frameSize;

  late final Float32List _buf = Float32List(frameSize);
  int _filled = 0;

  /// Samples buffered but not yet emitted (always `< frameSize`).
  int get pending => _filled;

  /// Appends [chunk] and returns every complete frame now available.
  List<Float32List> add(Float32List chunk) {
    final frames = <Float32List>[];
    var offset = 0;
    while (offset < chunk.length) {
      final take = (frameSize - _filled) < (chunk.length - offset)
          ? frameSize - _filled
          : chunk.length - offset;
      _buf.setRange(_filled, _filled + take, chunk, offset);
      _filled += take;
      offset += take;
      if (_filled == frameSize) {
        frames.add(Float32List.fromList(_buf));
        _filled = 0;
      }
    }
    return frames;
  }

  /// Drops buffered samples.
  void reset() => _filled = 0;
}

/// Speech start/end events from Silero VAD (16 kHz mono).
class SileroVad implements VoiceActivityDetector {
  SileroVad({required this.modelPath});

  final String modelPath;

  static const windowSize = 512;
  static const sampleRate = 16000;
  static bool _bindingsReady = false;

  sherpa.VoiceActivityDetector? _vad;

  @override
  Future<void> load() async {
    if (_vad != null) return;
    if (!_bindingsReady) {
      sherpa.initBindings();
      _bindingsReady = true;
    }
    _vad = sherpa.VoiceActivityDetector(
      config: sherpa.VadModelConfig(
        sileroVad: sherpa.SileroVadModelConfig(
          model: modelPath,
          threshold: 0.5,
          minSilenceDuration: 0.6,
          minSpeechDuration: 0.25,
          windowSize: windowSize,
          // sherpa's default (5 s) would cut a spoken question mid-sentence.
          maxSpeechDuration: 20.0,
        ),
        sampleRate: sampleRate,
        numThreads: 1,
        debug: false,
      ),
      bufferSizeInSeconds: 60,
    );
  }

  @override
  Stream<VadEvent> process(Stream<Float32List> pcm) async* {
    final vad = _vad;
    if (vad == null) {
      throw StateError('SileroVad.process called before load()');
    }
    final chunker = FrameChunker(windowSize);
    var inSpeech = false;

    // Drains finished segments, emitting Started first if the whole segment
    // completed inside one frame so we never skip the event.
    Iterable<VadEvent> drain() sync* {
      final active = vad.isDetected();
      if (active && !inSpeech) {
        inSpeech = true;
        yield const SpeechStarted();
      }
      while (!vad.isEmpty()) {
        if (!inSpeech) yield const SpeechStarted();
        final segment = vad.front();
        vad.pop();
        inSpeech = false;
        yield SpeechEnded(segment.samples);
      }
      if (vad.isDetected() && !inSpeech) {
        inSpeech = true;
        yield const SpeechStarted();
      }
    }

    await for (final chunk in pcm) {
      for (final frame in chunker.add(chunk)) {
        vad.acceptWaveform(frame);
        yield* Stream.fromIterable(drain());
      }
    }
    vad.flush();
    yield* Stream.fromIterable(drain());
  }

  @override
  Future<void> dispose() async {
    _vad?.free();
    _vad = null;
  }
}
