import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vision_live/services/stt_whisper_impl.dart';

void main() {
  test('parseWhisperLanguage strips <|xx|> tags', () {
    expect(parseWhisperLanguage('<|en|>'), 'en');
    expect(parseWhisperLanguage('hi'), 'hi');
    expect(parseWhisperLanguage(' <|zh|> '), 'zh');
    expect(parseWhisperLanguage(''), isNull);
    expect(parseWhisperLanguage(null), isNull);
  });

  group('parseWhisperLanguage edge cases', () {
    test('tagged and bare codes', () {
      expect(parseWhisperLanguage('<|en|>'), 'en');
      expect(parseWhisperLanguage('en'), 'en');
      expect(parseWhisperLanguage('<|hi|>'), 'hi');
      expect(parseWhisperLanguage('<|haw|>'), 'haw'); // 3-letter code
      expect(parseWhisperLanguage('yue'), 'yue');
    });

    test('null and empty → null', () {
      expect(parseWhisperLanguage(null), isNull);
      expect(parseWhisperLanguage(''), isNull);
    });

    test('whitespace only → null', () {
      expect(parseWhisperLanguage(' '), isNull);
      expect(parseWhisperLanguage('   '), isNull);
      expect(parseWhisperLanguage('\t\n\r '), isNull);
    });

    test('surrounding whitespace is ignored', () {
      expect(parseWhisperLanguage('  en  '), 'en');
      expect(parseWhisperLanguage('\n<|fr|>\t'), 'fr');
      expect(parseWhisperLanguage('<| de |>'), 'de');
    });

    test('empty tags → null', () {
      expect(parseWhisperLanguage('<||>'), isNull);
      expect(parseWhisperLanguage('<|  |>'), isNull);
      expect(parseWhisperLanguage('<>'), isNull);
      expect(parseWhisperLanguage('||'), isNull);
      expect(parseWhisperLanguage('|'), isNull);
      expect(parseWhisperLanguage('<'), isNull);
    });

    test('half-open or partial tags still yield the code', () {
      expect(parseWhisperLanguage('<|en'), 'en');
      expect(parseWhisperLanguage('en|>'), 'en');
      expect(parseWhisperLanguage('<en>'), 'en');
      expect(parseWhisperLanguage('|en|'), 'en');
      expect(parseWhisperLanguage('<|<|en|>|>'), 'en');
    });

    test('result never contains tag characters or whitespace', () {
      for (final raw in [
        '<|en|>',
        ' <|ja|> ',
        '<|ko',
        'ru|>',
        '<<||es||>>',
        '\t<|pt|>\n',
      ]) {
        final code = parseWhisperLanguage(raw);
        expect(code, isNotNull, reason: raw);
        expect(code, isNot(matches(RegExp(r'[<>|\s]'))), reason: raw);
        expect(code, isNotEmpty, reason: raw);
      }
    });
  });

  group('WhisperSpeechToText pre-load guards (no native code)', () {
    test('transcribe before load throws StateError', () async {
      final stt = WhisperSpeechToText(modelDir: '/nonexistent');
      await expectLater(
        stt.transcribe(Float32List(16000)),
        throwsA(isA<StateError>()),
      );
    });

    test('dispose before load is a no-op and can repeat', () async {
      final stt = WhisperSpeechToText(modelDir: '/nonexistent');
      await stt.dispose();
      await stt.dispose();
      await expectLater(
        stt.transcribe(Float32List(0)),
        throwsA(isA<StateError>()),
      );
    });
  });
}
