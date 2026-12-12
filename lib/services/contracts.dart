/// Interfaces between the app logic and platform/native code.
///
/// Everything native (llama.cpp, sherpa-onnx, camera, mic, TTS, GPS) hides
/// behind these so controllers and UI can be unit-tested with fakes.
library;

import 'dart:typed_data';

import '../domain/models.dart';

/// One turn sent to the vision-language model.
class VlmTurn {
  const VlmTurn({
    required this.role,
    required this.text,
    this.images = const [],
  });

  final MessageRole role;
  final String text;

  /// Encoded images (JPEG/PNG bytes), in display order.
  final List<Uint8List> images;
}

/// On-device vision-language model (LFM3-VL-2B via llamadart).
abstract interface class VisionLanguageModel {
  bool get isLoaded;
  Future<void> load();

  /// Streams the assistant reply token-by-token.
  Stream<String> generate(List<VlmTurn> conversation);

  /// Stops an in-flight [generate]; the stream then closes.
  Future<void> cancel();
  Future<void> dispose();
}

class Transcript {
  const Transcript({required this.text, this.languageCode});

  final String text;

  /// BCP-47 code (e.g. "hi", "en") when the engine detected it.
  final String? languageCode;
}

/// Speech-to-text over one finished utterance.
abstract interface class SpeechToText {
  Future<void> load();

  /// [samples] are mono 16 kHz float32 PCM in [-1, 1].
  Future<Transcript> transcribe(Float32List samples);
  Future<void> dispose();
}

sealed class VadEvent {
  const VadEvent();
}

class SpeechStarted extends VadEvent {
  const SpeechStarted();
}

class SpeechEnded extends VadEvent {
  const SpeechEnded(this.samples);

  /// The whole utterance, mono 16 kHz float32.
  final Float32List samples;
}

/// Voice-activity detection (Silero VAD via sherpa-onnx).
abstract interface class VoiceActivityDetector {
  Future<void> load();

  /// Turns a 16 kHz mono PCM stream into speech start/end events.
  Stream<VadEvent> process(Stream<Float32List> pcm);
  Future<void> dispose();
}

/// Microphone as a mono 16 kHz float32 PCM stream.
abstract interface class AudioCapture {
  Stream<Float32List> start();
  Future<void> stop();
}

/// Spoken replies (Android system TTS).
abstract interface class TextToSpeech {
  Future<void> speak(String text, {String? languageCode});
  Future<void> stop();
}

/// Coarse location as a human-readable place, or null if unavailable.
abstract interface class LocationService {
  Future<String?> currentPlaceName();
}

/// Grabs the current camera frame as JPEG bytes.
abstract interface class FrameGrabber {
  Future<Uint8List> captureFrame();
}

enum PermissionState { granted, denied, permanentlyDenied }

abstract interface class PermissionsService {
  Future<PermissionState> camera();
  Future<PermissionState> microphone();
  Future<PermissionState> location();
  Future<PermissionState> requestCamera();
  Future<PermissionState> requestMicrophone();
  Future<PermissionState> requestLocation();
  Future<void> openAppSettings();
}

/// A downloadable file belonging to a [ModelAsset].
class ModelFile {
  const ModelFile({
    required this.url,
    required this.fileName,
    required this.sizeBytes,
    this.extractTarBz2 = false,
  });

  final String url;

  /// Name on disk. For archives: the directory name after extraction.
  final String fileName;

  /// Approximate size, used for progress and the "needs X GB" hint.
  final int sizeBytes;
  final bool extractTarBz2;
}

class ModelAsset {
  const ModelAsset({
    required this.id,
    required this.displayName,
    required this.files,
  });

  final String id;
  final String displayName;
  final List<ModelFile> files;

  int get totalBytes => files.fold(0, (sum, f) => sum + f.sizeBytes);
}

class DownloadProgress {
  const DownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
  });

  final int receivedBytes;
  final int totalBytes;

  double get fraction =>
      totalBytes == 0 ? 0 : (receivedBytes / totalBytes).clamp(0, 1);
}

/// Downloads model weights on first run and tells where they live.
abstract interface class ModelManager {
  Future<bool> isInstalled(ModelAsset asset);

  /// Downloads missing files, emitting progress; completes when done.
  /// Resumable: files already complete on disk are skipped.
  Stream<DownloadProgress> install(ModelAsset asset);

  /// Absolute path of [fileName] (file or extracted dir) of [asset].
  Future<String> pathFor(ModelAsset asset, String fileName);
  Future<void> remove(ModelAsset asset);
}
