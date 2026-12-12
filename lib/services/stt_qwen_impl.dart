/// Qwen3-ASR speech-to-text through llamadart (see [SpeechToText]).
library;

import 'dart:typed_data';

import 'package:llamadart/llamadart.dart';

import 'contracts.dart';

/// Whole-utterance transcription with Qwen3-ASR (GGUF + mmproj).
///
/// Qwen3AsrAdapter rejects raw PCM input, so the samples are wrapped in an
/// in-memory 16-bit WAV file.
class QwenAsrSpeechToText implements SpeechToText {
  QwenAsrSpeechToText({required this.modelPath, required this.projectorPath});

  final String modelPath;
  final String projectorPath;

  static const sampleRate = 16000;

  SpeechToTextEngine? _engine;

  @override
  Future<void> load() async {
    if (_engine != null) return;
    _engine = await SpeechToTextEngine.load(
      SpeechToTextModel(
        ModelSource.path(modelPath),
        projector: ModelSource.path(projectorPath),
        adapter: const Qwen3AsrAdapter(),
      ),
      // Short utterances, small ASR model: a modest context is plenty
      // (~13 audio tokens per second plus the transcript).
      params: const ModelParams(
        contextSize: 2048,
        device: ComputeDevice.cpu,
        gpuLayers: 0,
        numberOfThreads: 4,
        numberOfThreadsBatch: 4,
      ),
    );
  }

  @override
  Future<Transcript> transcribe(Float32List samples) async {
    final engine = _engine;
    if (engine == null) {
      throw StateError('QwenAsrSpeechToText.transcribe called before load()');
    }
    final result = await engine.transcribeOnce(
      SpeechToTextRequest(
        audio: SpeechAudioBytesInput(
          encodeWav16(samples, sampleRate),
          format: const SpeechAudioFormat(
            sampleRateHz: sampleRate,
            channelCount: 1,
            encoding: 'wav',
          ),
        ),
      ),
    );
    final lang = result.language;
    return Transcript(
      text: result.text.trim(),
      languageCode: (lang == null || lang.isEmpty) ? null : lang,
    );
  }

  @override
  Future<void> dispose() async {
    final engine = _engine;
    _engine = null;
    await engine?.dispose();
  }
}

/// Encodes mono float samples in [-1, 1] as a 16-bit PCM WAV file.
Uint8List encodeWav16(Float32List samples, int sampleRate) {
  final dataBytes = samples.length * 2;
  final out = ByteData(44 + dataBytes);
  void tag(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      out.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  out.setUint32(4, 36 + dataBytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  out.setUint32(16, 16, Endian.little); // fmt chunk size
  out.setUint16(20, 1, Endian.little); // PCM
  out.setUint16(22, 1, Endian.little); // mono
  out.setUint32(24, sampleRate, Endian.little);
  out.setUint32(28, sampleRate * 2, Endian.little); // byte rate
  out.setUint16(32, 2, Endian.little); // block align
  out.setUint16(34, 16, Endian.little); // bits per sample
  tag(36, 'data');
  out.setUint32(40, dataBytes, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    final v = (samples[i].clamp(-1.0, 1.0) * 32767).round();
    out.setInt16(44 + i * 2, v, Endian.little);
  }
  return out.buffer.asUint8List();
}
