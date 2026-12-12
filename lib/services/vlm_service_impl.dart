/// llamadart-backed vision-language model (LFM3-VL) behind [VisionLanguageModel].
library;

import 'package:llamadart/llamadart.dart';

import '../domain/models.dart';
import 'contracts.dart';

/// Runs a GGUF vision-language model plus its mmproj projector via llama.cpp.
///
/// Thin adapter: maps [VlmTurn]s to llamadart chat messages (image bytes
/// first, then text) and forwards the text deltas.
class LlamadartVlm implements VisionLanguageModel {
  LlamadartVlm({required this.modelPath, required this.projectorPath});

  final String modelPath;
  final String projectorPath;

  /// Context window in tokens. Holds the system prompt, the last ~6 text
  /// turns, one image (a few hundred tokens) and up to [maxNewTokens] of reply.
  /// 4096 fits that with headroom, while the KV cache (f16) stays small
  /// enough for 6-8 GB phones next to a ~1.2 GB model.
  static const contextSize = 4096;

  /// CPU threads. Phones have 4 fast + 4 slow cores; using all of them lets
  /// the slow cores stall the fast ones, so we pin to the fast cluster size.
  static const threads = 4;

  static const maxNewTokens = 256;

  /// Low temperature: factual answers about what the camera sees.
  static const temperature = 0.3;

  LlamaEngine? _engine;

  @override
  bool get isLoaded => _engine != null;

  /// Loads model and projector. Uses the CPU: llamadart documents Android
  /// Vulkan as experimental (and refuses some Adreno/PowerVR drivers), and
  /// the vision encoder follows the model's backend, so CPU is the stable
  /// choice.
  ///
  /// llamadart 0.27.1 has no `projectorImageMaxTokens` option, so the image
  /// token budget cannot be capped here. Callers must downscale frames
  /// (llamadart's own example caps the long edge at 384 px).
  @override
  Future<void> load() async {
    if (_engine != null) return;
    _engine = await LlamaEngine.load(
      LlamaModel(
        ModelSource.path(modelPath),
        projector: ModelSource.path(projectorPath),
      ),
      params: const ModelParams(
        contextSize: contextSize,
        device: ComputeDevice.cpu,
        gpuLayers: 0,
        numberOfThreads: threads,
        numberOfThreadsBatch: threads,
      ),
    );
  }

  @override
  Stream<String> generate(List<VlmTurn> conversation) {
    final engine = _engine;
    if (engine == null) {
      throw StateError('LlamadartVlm.generate called before load()');
    }
    final messages = [for (final t in conversation) _toMessage(t)];
    return engine
        .create(
          messages,
          params: const GenerationParams(
            maxTokens: maxNewTokens,
            temp: temperature,
          ),
          enableThinking: false,
        )
        .textDeltas();
  }

  LlamaChatMessage _toMessage(VlmTurn t) => LlamaChatMessage.withContent(
    role: switch (t.role) {
      MessageRole.system => LlamaChatRole.system,
      MessageRole.user => LlamaChatRole.user,
      MessageRole.assistant => LlamaChatRole.assistant,
    },
    // Media goes before the text that refers to it.
    content: [
      for (final img in t.images) LlamaImageContent(bytes: img),
      LlamaTextContent(t.text),
    ],
  );

  @override
  Future<void> cancel() async => _engine?.cancelGeneration();

  @override
  Future<void> dispose() async {
    final engine = _engine;
    _engine = null;
    await engine?.dispose();
  }
}
