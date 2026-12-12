import 'package:flutter_tts/flutter_tts.dart';

import 'contracts.dart';

/// [TextToSpeech] over Android system TTS (`flutter_tts`).
class SystemTextToSpeech implements TextToSpeech {
  SystemTextToSpeech({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;
  bool _configured = false;

  @override
  Future<void> speak(String text, {String? languageCode}) async {
    final clean = text.replaceAll(RegExp(r'[*#`_]'), '').trim();
    if (clean.isEmpty) return;
    if (!_configured) {
      await _tts.awaitSpeakCompletion(true);
      _configured = true;
    }
    if (languageCode != null && languageCode.isNotEmpty) {
      final available = await _tts.isLanguageAvailable(languageCode);
      if (available == true || available == 1) {
        await _tts.setLanguage(languageCode);
      }
    }
    await _tts.speak(clean);
  }

  @override
  Future<void> stop() async {
    await _tts.stop();
  }
}
