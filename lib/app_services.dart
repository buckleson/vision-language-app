import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'data/history_repository.dart';
import 'data/settings_repository.dart';
import 'domain/models.dart';
import 'logic/model_catalog.dart';
import 'services/audio_capture_impl.dart';
import 'services/contracts.dart';
import 'services/location_service_impl.dart';
import 'services/model_manager_impl.dart';
import 'services/permissions_service_impl.dart';
import 'services/stt_qwen_impl.dart';
import 'services/stt_whisper_impl.dart';
import 'services/tts_service_impl.dart';
import 'services/vad_impl.dart';
import 'services/vlm_service_impl.dart';

/// The app-wide singletons plus factories for the model-backed services.
class AppServices {
  AppServices({
    required this.history,
    required this.settings,
    required this.permissions,
    required this.models,
    required this.tts,
    required this.location,
    required this.audio,
  });

  final HistoryRepository history;
  final SettingsRepository settings;
  final PermissionsService permissions;
  final ModelManager models;
  final TextToSpeech tts;
  final LocationService location;
  final AudioCapture audio;

  static int _imageCounter = 0;

  static Future<AppServices> create() async {
    final history = await HistoryRepository.open();
    final settings = await SettingsRepository.create();
    return AppServices(
      history: history,
      settings: settings,
      permissions: const PluginPermissionsService(),
      models: HttpModelManager(
        rootDir: () async => Directory(
          p.join((await getApplicationSupportDirectory()).path, 'models'),
        ),
      ),
      tts: SystemTextToSpeech(),
      location: GeoLocationService(),
      audio: MicAudioCapture(),
    );
  }

  Future<VisionLanguageModel> createVlm() async => LlamadartVlm(
    modelPath: await models.pathFor(
      ModelCatalog.vlm,
      ModelCatalog.vlmModelFile,
    ),
    projectorPath: await models.pathFor(
      ModelCatalog.vlm,
      ModelCatalog.vlmMmprojFile,
    ),
  );

  Future<SpeechToText> createStt(SttEngine engine) async => switch (engine) {
    SttEngine.qwen3Asr => QwenAsrSpeechToText(
      modelPath: await models.pathFor(
        ModelCatalog.qwenAsr,
        ModelCatalog.qwenModelFile,
      ),
      projectorPath: await models.pathFor(
        ModelCatalog.qwenAsr,
        ModelCatalog.qwenMmprojFile,
      ),
    ),
    SttEngine.whisper => WhisperSpeechToText(
      modelDir: await models.pathFor(
        ModelCatalog.whisper,
        ModelCatalog.whisperDir,
      ),
    ),
  };

  Future<VoiceActivityDetector> createVad() async => SileroVad(
    modelPath: await models.pathFor(ModelCatalog.vad, ModelCatalog.vadFile),
  );

  /// Writes [jpeg] under `<appDocs>/images/` and returns the file path.
  Future<String> saveImage(Uint8List jpeg) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'images'));
    await dir.create(recursive: true);
    final name =
        '${DateTime.now().millisecondsSinceEpoch}_${_imageCounter++}.jpg';
    final file = File(p.join(dir.path, name));
    await file.writeAsBytes(jpeg, flush: true);
    return file.path;
  }
}
