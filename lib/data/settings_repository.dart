import 'package:shared_preferences/shared_preferences.dart';

import '../domain/models.dart';

/// Stores [AppSettings] and the onboarding flag in SharedPreferences.
class SettingsRepository {
  SettingsRepository(this._prefs);

  /// Creates a repository over the default SharedPreferences instance.
  static Future<SettingsRepository> create() async =>
      SettingsRepository(await SharedPreferences.getInstance());

  static const _sttEngineKey = 'stt_engine';
  static const _speakRepliesKey = 'speak_replies';
  static const _locationEnabledKey = 'location_enabled';
  static const _onboardingDoneKey = 'onboarding_done';

  final SharedPreferences _prefs;

  /// Loads settings, using defaults for anything missing or unrecognised.
  AppSettings load() {
    const defaults = AppSettings();
    final engineName = _prefs.getString(_sttEngineKey);
    final engine =
        SttEngine.values.asNameMap()[engineName] ?? defaults.sttEngine;
    return AppSettings(
      sttEngine: engine,
      speakReplies: _prefs.getBool(_speakRepliesKey) ?? defaults.speakReplies,
      locationEnabled:
          _prefs.getBool(_locationEnabledKey) ?? defaults.locationEnabled,
    );
  }

  /// Persists [settings].
  Future<void> save(AppSettings settings) async {
    await _prefs.setString(_sttEngineKey, settings.sttEngine.name);
    await _prefs.setBool(_speakRepliesKey, settings.speakReplies);
    await _prefs.setBool(_locationEnabledKey, settings.locationEnabled);
  }

  /// Whether the onboarding flow has been completed.
  bool get onboardingDone => _prefs.getBool(_onboardingDoneKey) ?? false;

  /// Marks onboarding as completed.
  Future<void> setOnboardingDone() => _prefs.setBool(_onboardingDoneKey, true);
}
