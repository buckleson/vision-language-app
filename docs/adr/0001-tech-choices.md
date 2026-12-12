# ADR 0001 — Core technology choices

Status: Accepted (2026-12-12). Requirements from the product owner are in `docs/PLAN.md`.

## Context
We want real-time, multilingual, camera-plus-voice Q&A on Android, built in Flutter, with on-device inference.

## Decisions

### 1. Vision-language model: LFM3-VL-2B (Liquid AI), GGUF Q4_0 + F16/Q8 mmproj
* The product owner chose it. Liquid's own benchmark recipe is a Q4_0 LM plus projector under llama.cpp.
* Peak memory is reported at ~3.8 GiB with an image, so it fits on 8 GB phones. The image-token budget is capped (`projectorImageMaxTokens`) to bound latency.
* Not verified here: phone tokens/sec, and multilingual answer quality (huggingface.co and liquid.ai were unreachable from the build sandbox). **To validate on a device.**

### 2. Inference engine: `llamadart` (llama.cpp for Dart/Flutter)
Comparison of the candidates (GitHub ★ / forks on 2026-12-12, plus pub.dev data):

| Option | ★ | Forks | ★:fork | Notes |
|---|---|---|---|---|
| ggml-org/llama.cpp (the engine underneath) | 138.9k | 27.1k | 5.1 | Native support for `lfm3` and `lfm3vl` |
| **leehack/llamadart** | 97 | 40 | 2.4 | Released 2 days ago, 56.8k pub downloads/30d, 160/160 pub points. Supports vision (`lfm3vl` projector), Qwen3-ASR STT, Android CPU/OpenCL/Vulkan |
| netdur/llama_cpp_dart | 308 | 74 | 4.2 | Last release Jan 2026, 3.3k dl/30d. Too old for `lfm3` |
| Telosnex/fllama_cpp | 210 | 53 | 4.0 | pub package stale (2024) |
| DenisovAV/flutter_edge_ai (ex flutter_gemma) | 675 | 186 | 3.6 | Built on LiteRT/MediaPipe and Gemma-centric. Can't run LFM3-VL GGUF |
| Liquid LEAP SDK | 79 (examples) | 24 | — | Official, but no Flutter SDK. We would need to write platform channels |

llamadart is the only maintained Flutter path that runs LFM3-VL today. Its low star count is the risk. We mitigate it by keeping the dependency behind `VisionLanguageModel` and `SpeechToText`.

### 3. Speech-to-text: user-selectable, Qwen3-ASR (default) or Whisper
* **Qwen3-ASR-0.6B** runs through llamadart, which is already a dependency. It's multilingual.
* **Whisper base (multilingual)** runs through `sherpa_onnx` (k2-fsa/sherpa-onnx 16.6k★ / 2.0k forks, Apache-2.0, 153k pub dl/30d). It covers 99 languages.
* The product owner asked for both, chosen in Settings.

### 4. VAD: Silero VAD via sherpa_onnx
sherpa_onnx is already present for Whisper. Silero is a 0.6 MB model and the standard choice.

### 5. TTS: Android system TTS via `flutter_tts`
It's multilingual, needs no download, and has no extra native runtime (YAGNI). Kokoro and other neural TTS options are deferred.

### 6. Storage and state
`sqflite` handles history: a simple schema with no codegen. `shared_preferences` handles settings. State is `ChangeNotifier` with constructor injection. No Riverpod, Bloc or get_it.

### 7. Reference apps (prior art)
* google-ai-edge/gallery: 25.7k★ / 2.9k forks
* a-ghorbani/pocketpal-ai: 10.3k★ / 1.3k forks, built on llama.rn

## Consequences
* Model download of about 1.5–2.2 GB on first run. A Wi-Fi hint is shown.
* minSdk follows the plugin requirements (≥ 24).
* llamadart releases fast. We pin to `^0.27.1` and upgrade on purpose.
