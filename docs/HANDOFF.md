# Handoff — Vision Live

_Last updated: 2026-12-12._ Read [ARCHITECTURE.md](ARCHITECTURE.md) and [ADR 0001](adr/0001-tech-choices.md) first.

## Status
| Area | State | Tests |
|---|---|---|
| Domain + contracts (`lib/domain`, `lib/services/contracts.dart`) | Done | indirectly |
| Data: history (sqflite), settings, prompt builder, model catalog | Done | 127 |
| Platform services: permissions, location, TTS, mic PCM, camera frames | Done | 116 |
| AI services: model downloader, LFM3-VL, Qwen3-ASR, Whisper, Silero VAD | Done (native code compile-checked only) | 113 |
| LiveSessionController (state machine, barge-in, attachments, persistence) | Done | 115 |
| UI: onboarding, model setup, live screen, history, settings, routing | Done | ~31 |
| CI (`ci.yml`: change-aware tests and APK) / release (`release.yml`) | Done | 44 self-checks |

The full suite has about 500 tests. `flutter analyze` and `dart format` are clean.

## Not yet verified (needs a real arm64 phone)
1. **LFM3-VL-2B loads and answers through llamadart 0.27.1.** llama.cpp has `lfm3`/`lfm3vl` support, and llamadart lists `lfm3vl` as a supported projector. Nothing has run end to end yet.
2. **Latency.** Inference is CPU-only, with 4 threads, a 4096 context, max 256 new tokens, and images capped at 512 px. Tune `numberOfThreads` and consider llamadart's OpenCL path (`lib/services/vlm_service_impl.dart`).
3. **Multilingual answer quality** of LFM3-VL. huggingface.co and liquid.ai were unreachable from the build sandbox, so the model card wasn't read.
4. **Model sizes in `lib/logic/model_catalog.dart`** for the HF files are estimates. The downloader uses the real Content-Length, so only the pre-download "needs X GB" hint can be off.
5. **Qwen3-ASR `language` reporting** and the **Silero VAD event sequence** on device.
6. **Echo cancellation:** the mic uses `echoCancel`/`noiseSuppress`, so the TTS reply shouldn't trigger barge-in. Check this on speakerphone.

## Known limitations / deliberate YAGNI cuts
- **No live screen capture of other apps.** Screenshots come from the gallery. MediaProjection is phase 2, as the product owner agreed.
- **No continuous video understanding.** Each turn sends one frame plus attachments, which is what a 2B on-device model can sustain.
- **Whisper decode runs on the UI isolate,** so expect about 1 s of jank per utterance. If it's noticeable, move the recognizer into a long-lived isolate.
- **No mic-level meter.** The listening indicator is a pulse. The controller could expose RMS later.
- **Release APK is signed with the debug key.** Add a keystore plus secrets and wire `signingConfigs` in `android/app/build.gradle.kts` and `release.yml`.
- **arm64-v8a only** (`abiFilters`). Older 32-bit phones can't run a 2B model usefully anyway.
- Model downloader edge cases, noted by the test engineer and not fixed:
  - After a 416, a `.part` that was actually complete is downloaded again.
  - The progress fraction can dip if a server's Content-Length exceeds the catalog estimate.
  - A tar entry named exactly `./` is rejected. This doesn't affect sherpa archives.
- `encodeWav16` would throw on NaN samples. The mic can't produce them.

## Build / toolchain notes
- **Flutter 3.50.3.** Material is imported from `package:material_ui/material_ui.dart`.
- **compileSdk 37,** because `permission_handler_android` requires it. minSdk is 24 (`record` needs 23).
- **`flutter_tts` still applies the Kotlin Gradle Plugin.** Flutter warns that future versions will refuse this. Watch for a plugin update, or replace it.
- **The repo uses SHA-256 git object IDs.** `actions/checkout` can't fetch them, so the workflows use a plain `git clone`. Don't "fix" that back.
- **Releases:** bump `version:` in `pubspec.yaml` and push; `release.yml` tests, builds split-per-ABI APKs and publishes tag `v<version>` (0.x = pre-release). Pushing a `v*` tag also works.
- **CI test selection:** `tool/affected_tests.dart` builds the reverse import graph of `lib/` and `test/`. Changing `pubspec.*` or `analysis_options.yaml`, or anything under `.github/`, runs the full suite. A docs-only change runs nothing.

## Suggested next steps
1. Install the CI APK artifact on a phone and run through first launch: permissions, then the 1.5–2.2 GB download, then the live call. Fix whatever breaks in native loading.
2. Measure time-to-first-token and tokens/s. Tune threads, try OpenCL, and adjust `maxImageSide`.
3. Add release signing and a tag (`v0.1.0`) to get split-per-ABI release APKs.
4. Phase 2 candidates: screen capture (MediaProjection), streaming TTS, neural TTS (Kokoro), and a mic level meter.

## How the team worked
The Opus orchestrator split the plan into T0–T7. Sonnet developers implemented each task against fixed contracts. An Opus test engineer then wrote spec-driven edge-case tests, a Haiku runner executed them, and failures went back to the original developer. Bugs caught this way:
- a PCM carry-byte loss on empty chunks;
- a hung location lookup;
- conditional-import blindness in test selection;
- 5 race conditions in the live session (stale writes after stop/start, and leaked or duplicate model loads).
