# Vision Live

Point your phone camera at something, ask out loud, and get a spoken answer.
It works like a live video call with an assistant, except that **everything
runs on the phone**.

* **Vision-language model:** [LFM3-VL-2B](https://huggingface.co/LiquidAI/LFM3-VL-2B-GGUF) (Liquid AI) via [llamadart](https://pub.dev/packages/llamadart) / llama.cpp
* **Speech-to-text** (selectable): Qwen3-ASR-0.6B (llamadart) or Whisper base multilingual ([sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx))
* **Hands-free turn taking:** Silero VAD. Speak while it answers to interrupt it.
* **Spoken replies:** Android system TTS, in the language you spoke
* **Extra images:** attach screenshots or photos from the gallery during a call, to compare with what the camera sees
* **History:** every session, with its images, saved locally
* **Location:** optional. It gives answers local context ("what's this building?") and can be turned on later in Settings.

## Run it
Requirements: Flutter 3.50+, an arm64 Android phone (Android 7.0+). 8 GB RAM is recommended.

```bash
flutter pub get
```

```bash
flutter run --release
```

On first launch the app asks for permissions, then downloads about 1.5–2.2 GB of models. Use Wi-Fi.

## Develop
```bash
flutter test
```

```bash
flutter analyze
```

```bash
dart run tool/affected_tests.dart --base origin/main
```

The last command lists only the tests affected by your changes. CI uses the same tool.

## Docs
* [Architecture](docs/ARCHITECTURE.md)
* [Tech decisions (ADR 0001)](docs/adr/0001-tech-choices.md)
* [Plan](docs/PLAN.md)
* [Handoff: status, risks, next steps](docs/HANDOFF.md)
