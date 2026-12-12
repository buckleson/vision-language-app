# Implementation plan

## Product owner decisions (2026-12-12)
- Flutter, Android first. YAGNI.
- VLM: LFM3-VL-2B. STT: **both** Qwen3-ASR and Whisper, user-selectable. TTS: system.
- Live mode: **hands-free with VAD** and barge-in.
- "Add screenshots" means **pick from gallery** during a live session. Screen capture is deferred to phase 2.
- Location is optional. When granted, it's used as **prompt context and saved on history**. It can be enabled later in Settings.
- History of sessions and messages, including images.

## Process
Opus orchestrator → Sonnet developer per task → Opus test author (edge cases) → Haiku test runner → fix loop → commit.

## Tasks
| # | Task | Subtasks | Depends |
|---|---|---|---|
| T0 | Scaffold & contracts (orchestrator) | flutter create, deps, `domain/models.dart`, `services/contracts.dart`, docs | — |
| T1 | Data & pure logic | HistoryRepository (sqflite: sessions, messages, image paths, cascade delete); SettingsRepository; PromptBuilder; model catalog | T0 |
| T2 | Platform services | PermissionsService, LocationService, TextToSpeech, AudioCapture (record → Float32 16 kHz), CameraFrameGrabber | T0 |
| T3 | AI services | HttpModelManager (resumable download, tar.bz2 extract, progress); LlamadartVlm; QwenAsrStt; WhisperStt; SileroVad | T0 |
| T4 | CI/CD | ci.yml with paths-filter; tool/affected_tests.dart; release.yml; caching | T0 |
| T5 | LiveSessionController | state machine, barge-in, attachments, persistence, typed fallback | T1–T3 |
| T6 | UI | theme; onboarding/permissions; model setup; live screen; history list/detail; settings; app wiring and AndroidManifest | T5 |
| T7 | Docs & handoff | README, HANDOFF.md | all |
