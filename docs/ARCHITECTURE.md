# Architecture — Vision Live

An Android Flutter app. You point the camera at something, speak a question, and
an **on-device** vision-language model answers out loud, a bit like a live call.
Inference runs on the phone. The network is used only to download models on
first run.

## Runtime pipeline (one turn)

```
 mic ──► AudioCapture (16 kHz PCM) ──► VAD (Silero) ──SpeechEnded──► STT (Qwen3-ASR | Whisper)
                                          │                               │ Transcript(text, lang)
                                    SpeechStarted                          ▼
                                   (barge-in: stop TTS,       PromptBuilder(system + location +
                                    cancel generation)        history + camera frame + attachments)
                                                                          │
 camera ──► FrameGrabber.captureFrame() ─────────────────────────────────►│
 gallery ─► attachments (screenshots) ───────────────────────────────────►│
                                                                          ▼
                                                     VisionLanguageModel (LFM3-VL-2B, llamadart)
                                                                          │ token stream
                                                     ┌────────────────────┴───────────────┐
                                                     ▼                                    ▼
                                            Live UI caption                  TTS (Android system)
                                                     │
                                                     ▼
                                       HistoryRepository (sqflite)
```

## Layers

| Layer | Folder | Depends on | Notes |
|---|---|---|---|
| Domain | `lib/domain/` | nothing | Immutable data: `Session`, `ChatMessage`, `AppSettings`. |
| Contracts | `lib/services/contracts.dart` | domain | Interfaces for native capabilities. **The seam for tests.** |
| Services (impl) | `lib/services/*` | contracts and plugins | Thin adapters over llamadart, sherpa_onnx, camera, record, flutter_tts, geolocator, permission_handler. No business logic. |
| Data | `lib/data/` | domain | `HistoryRepository` (sqflite), `SettingsRepository` (shared_preferences). |
| Logic | `lib/features/*/…_controller.dart`, `lib/logic/` | contracts, data | `ChangeNotifier` controllers and pure functions (`PromptBuilder`). Fully unit-tested with fakes. |
| UI | `lib/features/*/…_screen.dart`, `lib/ui/` | logic | Material 3 widgets. No direct plugin calls. |
| Composition | `lib/app.dart`, `lib/main.dart` | everything | `AppServices` wires real implementations and passes them down by constructor. |

State management: plain `ChangeNotifier` and `ListenableBuilder`, with constructor
injection. No DI or state framework (YAGNI). We can revisit this if the app grows.

## Live session state machine (`LiveSessionController`)

```
idle ──start()──► listening ──SpeechEnded──► transcribing ──► thinking ──first token──► answering
  ▲                  ▲  ▲                                         │                        │
  └────stop()────────┘  └──────── done / error / barge-in ────────┴────────────────────────┘
```
* Utterances that arrive while busy are dropped. `SpeechStarted` during `answering` triggers barge-in: TTS stops, generation is cancelled, and the state returns to `listening`.
* Each turn sends the **current frame** plus any **pending attachments**. Attachments are consumed by the turn.
* The model context holds the system prompt and the last N=6 text turns (images from older turns are dropped to save memory). Only the newest turn carries images.
* Every user and assistant message is persisted, with frame and attachment images saved as files under app documents.

## Models (downloaded on first run)

| Purpose | Model | Source | Size |
|---|---|---|---|
| Vision + reasoning | LFM3-VL-2B QAD Q4_0 + mmproj Q8_0 | `hf://LiquidAI/LFM3-VL-2B-GGUF` | ~1.05 GB + ~0.2 GB |
| STT option A (default) | Qwen3-ASR-0.6B Q8_0 + mmproj | `hf://ggml-org/Qwen3-ASR-0.6B-GGUF` (pinned rev) | ~0.9 GB (est.) |
| STT option B | Whisper base (multilingual, int8) | sherpa-onnx GitHub release `sherpa-onnx-whisper-base.tar.bz2` | 208 MB |
| VAD | Silero VAD | sherpa-onnx GitHub release `silero_vad.onnx` | 0.6 MB |
| TTS | Android system TTS | built in | 0 |

Only the selected STT engine is downloaded.

## Permissions

* **Camera** is required for live mode. Its onboarding screen can't be skipped, and a "permanently denied" result leads to app settings.
* **Microphone** is required for voice. Without it, the live screen still allows typed questions.
* **Location** is optional and asked for on onboarding, which can be skipped. It can be toggled later in Settings. When on, the place name goes into the system prompt and is saved on the session.

## CI/CD (GitHub Actions)

* `ci.yml` runs on PRs and on pushes to `main` and `claude/**`.
  1. `changes` uses `dorny/paths-filter` to classify the diff as `dart` (lib/test/pubspec/analysis), `android`, `ci`, or docs only.
  2. `test` runs if `dart` or `ci` changed. It runs `flutter analyze`, then **only affected tests**: `tool/affected_tests.dart` builds the reverse import graph of `lib/` and `test/` and selects the test files that import a changed file, transitively. If `pubspec.*` or `analysis_options.yaml` changed, the full suite runs.
  3. `build-apk` runs only if `dart`, `android` or `ci` changed. It builds an APK (cached pub and Gradle) and uploads it as an artifact (release mode, arm64, debug-signed).
  * A docs-only change runs nothing but the `changes` job.
* `release.yml` runs on a `v*` tag. It builds `--release --split-per-abi` APKs and attaches them to a GitHub Release.
