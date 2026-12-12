/// Whisper speech-to-text through sherpa-onnx (see [SpeechToText]).
library;

import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'contracts.dart';

/// Multilingual Whisper "base" (int8) with language auto-detection.
///
/// [modelDir] is the extracted `sherpa-onnx-whisper-base` directory.
class WhisperSpeechToText implements SpeechToText {
  WhisperSpeechToText({required this.modelDir});

  final String modelDir;

  static bool _bindingsReady = false;

  sherpa.OfflineRecognizer? _recognizer;

  @override
  Future<void> load() async {
    if (_recognizer != null) return;
    if (!_bindingsReady) {
      sherpa.initBindings();
      _bindingsReady = true;
    }
    final config = sherpa.OfflineRecognizerConfig(
      model: sherpa.OfflineModelConfig(
        whisper: sherpa.OfflineWhisperModelConfig(
          encoder: p.join(modelDir, 'base-encoder.int8.onnx'),
          decoder: p.join(modelDir, 'base-decoder.int8.onnx'),
          language: '', // auto-detect
          task: 'transcribe',
        ),
        tokens: p.join(modelDir, 'base-tokens.txt'),
        numThreads: 2,
        debug: false,
      ),
    );
    // Loading takes seconds; createAsync builds it in a short-lived isolate.
    _recognizer = await sherpa.OfflineRecognizer.createAsync(config);
  }

  @override
  Future<Transcript> transcribe(Float32List samples) async {
    final recognizer = _recognizer;
    if (recognizer == null) {
      throw StateError('WhisperSpeechToText.transcribe called before load()');
    }
    final stream = recognizer.createStream();
    try {
      stream.acceptWaveform(samples: samples, sampleRate: 16000);
      recognizer.decode(stream);
      final result = recognizer.getResult(stream);
      return Transcript(
        text: result.text.trim(),
        languageCode: parseWhisperLanguage(result.lang),
      );
    } finally {
      stream.free();
    }
  }

  @override
  Future<void> dispose() async {
    _recognizer?.free();
    _recognizer = null;
  }
}

/// Turns Whisper's language field (`<|en|>` or `en`) into `en`; null if empty.
String? parseWhisperLanguage(String? raw) {
  final code = (raw ?? '').replaceAll(RegExp(r'[<>|\s]'), '');
  return code.isEmpty ? null : code;
}
