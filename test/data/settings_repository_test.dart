import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vision_live/data/settings_repository.dart';
import 'package:vision_live/domain/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SettingsRepository> repoWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return SettingsRepository(await SharedPreferences.getInstance());
  }

  void expectDefaults(AppSettings s) {
    const d = AppSettings();
    expect(s.sttEngine, d.sttEngine);
    expect(s.sttEngine, SttEngine.qwen3Asr);
    expect(s.speakReplies, isTrue);
    expect(s.locationEnabled, isFalse);
  }

  test('load returns defaults when storage is empty', () async {
    final repo = await repoWith({});
    expectDefaults(repo.load());
  });

  test('create() uses the shared instance', () async {
    SharedPreferences.setMockInitialValues({'stt_engine': 'whisper'});
    final repo = await SettingsRepository.create();
    expect(repo.load().sttEngine, SttEngine.whisper);
  });

  test('save then load round-trips every combination', () async {
    for (final engine in SttEngine.values) {
      for (final speak in [true, false]) {
        for (final loc in [true, false]) {
          final repo = await repoWith({});
          final s = AppSettings(
            sttEngine: engine,
            speakReplies: speak,
            locationEnabled: loc,
          );
          await repo.save(s);
          final got = repo.load();
          expect(got.sttEngine, engine);
          expect(got.speakReplies, speak);
          expect(got.locationEnabled, loc);
        }
      }
    }
  });

  test('saved values survive a new repository over the same prefs', () async {
    final repo = await repoWith({});
    await repo.save(
      const AppSettings(
        sttEngine: SttEngine.whisper,
        speakReplies: false,
        locationEnabled: true,
      ),
    );
    final again = SettingsRepository(await SharedPreferences.getInstance());
    final got = again.load();
    expect(got.sttEngine, SttEngine.whisper);
    expect(got.speakReplies, isFalse);
    expect(got.locationEnabled, isTrue);
  });

  test('a later save overwrites an earlier one', () async {
    final repo = await repoWith({});
    await repo.save(const AppSettings(sttEngine: SttEngine.whisper));
    await repo.save(const AppSettings(speakReplies: false));
    final got = repo.load();
    expect(got.sttEngine, SttEngine.qwen3Asr);
    expect(got.speakReplies, isFalse);
  });

  test('stored values are read on load', () async {
    final repo = await repoWith({
      'stt_engine': 'whisper',
      'speak_replies': false,
      'location_enabled': true,
    });
    final got = repo.load();
    expect(got.sttEngine, SttEngine.whisper);
    expect(got.speakReplies, isFalse);
    expect(got.locationEnabled, isTrue);
  });

  for (final bad in ['bogus', '', 'Whisper', 'WHISPER', ' whisper', '0']) {
    test('unknown stt_engine "$bad" falls back to the default', () async {
      final repo = await repoWith({
        'stt_engine': bad,
        'speak_replies': false,
        'location_enabled': true,
      });
      final got = repo.load();
      expect(got.sttEngine, const AppSettings().sttEngine);
      // Other values are still read.
      expect(got.speakReplies, isFalse);
      expect(got.locationEnabled, isTrue);
    });
  }

  test('partially stored settings fill the rest with defaults', () async {
    final repo = await repoWith({'location_enabled': true});
    final got = repo.load();
    expect(got.sttEngine, SttEngine.qwen3Asr);
    expect(got.speakReplies, isTrue);
    expect(got.locationEnabled, isTrue);
  });

  group('onboarding', () {
    test('onboardingDone defaults to false', () async {
      final repo = await repoWith({});
      expect(repo.onboardingDone, isFalse);
    });

    test('setOnboardingDone persists', () async {
      final repo = await repoWith({});
      await repo.setOnboardingDone();
      expect(repo.onboardingDone, isTrue);
      final again = SettingsRepository(await SharedPreferences.getInstance());
      expect(again.onboardingDone, isTrue);
    });

    test('setOnboardingDone is idempotent', () async {
      final repo = await repoWith({});
      await repo.setOnboardingDone();
      await repo.setOnboardingDone();
      expect(repo.onboardingDone, isTrue);
    });

    test('onboardingDone reads a stored flag', () async {
      final repo = await repoWith({'onboarding_done': true});
      expect(repo.onboardingDone, isTrue);
    });

    test('saving settings does not mark onboarding done', () async {
      final repo = await repoWith({});
      await repo.save(const AppSettings(locationEnabled: true));
      expect(repo.onboardingDone, isFalse);
    });

    test('setOnboardingDone does not change settings', () async {
      final repo = await repoWith({});
      await repo.setOnboardingDone();
      expectDefaults(repo.load());
    });
  });
}
