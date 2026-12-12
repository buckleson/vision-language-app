import '../services/contracts.dart';
import '../domain/models.dart';

/// The downloadable models the app uses.
abstract final class ModelCatalog {
  /// File names inside [vlm].
  static const vlmModelFile = 'LFM3-VL-2B-QAD-Q4_0.gguf';
  static const vlmMmprojFile = 'mmproj-LFM3-VL-2B-Q8_0.gguf';

  /// File names inside [qwenAsr].
  static const qwenModelFile = 'Qwen3-ASR-0.6B-Q8_0.gguf';
  static const qwenMmprojFile = 'mmproj-Qwen3-ASR-0.6B-Q8_0.gguf';

  /// Directory name of the extracted [whisper] archive.
  static const whisperDir = 'sherpa-onnx-whisper-base';

  /// File name of [vad].
  static const vadFile = 'silero_vad.onnx';

  static const _qwenBase =
      'https://huggingface.co/ggml-org/Qwen3-ASR-0.6B-GGUF/resolve/'
      '928ab958557df9aa2ef1c93e0e83c7ad0933fae2';
  static const _sherpaBase =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models';

  static const vlm = ModelAsset(
    id: 'lfm3-vl-2b',
    displayName: 'LFM3-VL 2B (vision)',
    files: [
      ModelFile(
        url:
            'https://huggingface.co/LiquidAI/LFM3-VL-2B-GGUF/resolve/main/$vlmModelFile',
        fileName: vlmModelFile,
        sizeBytes: 1050000000,
      ),
      ModelFile(
        url:
            'https://huggingface.co/LiquidAI/LFM3-VL-2B-GGUF/resolve/main/$vlmMmprojFile',
        fileName: vlmMmprojFile,
        sizeBytes: 203000000,
      ),
    ],
  );

  static const qwenAsr = ModelAsset(
    id: 'qwen3-asr-0.6b',
    displayName: 'Qwen3-ASR 0.6B (speech)',
    files: [
      ModelFile(
        url: '$_qwenBase/$qwenModelFile',
        fileName: qwenModelFile,
        sizeBytes: 650000000,
      ),
      ModelFile(
        url: '$_qwenBase/$qwenMmprojFile',
        fileName: qwenMmprojFile,
        sizeBytes: 200000000,
      ),
    ],
  );

  static const whisper = ModelAsset(
    id: 'whisper-base',
    displayName: 'Whisper base (speech)',
    files: [
      ModelFile(
        url: '$_sherpaBase/sherpa-onnx-whisper-base.tar.bz2',
        fileName: whisperDir,
        sizeBytes: 207557382,
        extractTarBz2: true,
      ),
    ],
  );

  static const vad = ModelAsset(
    id: 'silero-vad',
    displayName: 'Silero VAD',
    files: [
      ModelFile(
        url: '$_sherpaBase/$vadFile',
        fileName: vadFile,
        sizeBytes: 643854,
      ),
    ],
  );

  /// Assets that must be installed when [engine] is the selected STT engine.
  static List<ModelAsset> requiredFor(SttEngine engine) => [
    vlm,
    vad,
    switch (engine) {
      SttEngine.qwen3Asr => qwenAsr,
      SttEngine.whisper => whisper,
    },
  ];
}
