import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:mocktail/mocktail.dart';
import 'package:vision_live/services/tts_service_impl.dart';

class _MockTts extends Mock implements FlutterTts {}

void main() {
  late _MockTts tts;
  late SystemTextToSpeech sut;

  setUp(() {
    tts = _MockTts();
    when(() => tts.speak(any())).thenAnswer((_) async => 1);
    when(() => tts.awaitSpeakCompletion(any())).thenAnswer((_) async => 1);
    when(() => tts.setLanguage(any())).thenAnswer((_) async => 1);
    when(() => tts.isLanguageAvailable(any())).thenAnswer((_) async => true);
    when(() => tts.stop()).thenAnswer((_) async => 1);
    sut = SystemTextToSpeech(tts: tts);
  });

  group('blank text', () {
    for (final t in ['', ' ', '   ', '\n\t ', ' '.trim()]) {
      test('no speak for ${t.codeUnits}', () async {
        await sut.speak(t);
        verifyNever(() => tts.speak(any()));
      });
    }

    test('no speak for markdown-only text', () async {
      await sut.speak('**  ## `` __ *');
      verifyNever(() => tts.speak(any()));
    });

    test('no language calls for blank text', () async {
      await sut.speak('  ', languageCode: 'hi');
      verifyNever(() => tts.isLanguageAvailable(any()));
      verifyNever(() => tts.setLanguage(any()));
    });
  });

  group('markdown stripping', () {
    test('strips * # ` _', () async {
      await sut.speak('**Hello** _world_ `code` #tag');
      final spoken =
          verify(() => tts.speak(captureAny())).captured.single as String;
      expect(spoken, isNot(matches(RegExp(r'[*#`_]'))));
      expect(spoken, 'Hello world code tag');
    });

    test('heading marker and trailing whitespace', () async {
      await sut.speak('## Title  ');
      final spoken =
          verify(() => tts.speak(captureAny())).captured.single as String;
      expect(spoken, 'Title');
    });

    test('plain text is spoken unchanged', () async {
      await sut.speak('A red car, 3 doors.');
      verify(() => tts.speak('A red car, 3 doors.')).called(1);
    });

    test('non-markdown punctuation and unicode preserved', () async {
      await sut.speak('नमस्ते! (hi) - ok?');
      verify(() => tts.speak('नमस्ते! (hi) - ok?')).called(1);
    });
  });

  group('language', () {
    test('no language code -> no language calls', () async {
      await sut.speak('hello');
      verifyNever(() => tts.isLanguageAvailable(any()));
      verifyNever(() => tts.setLanguage(any()));
      verify(() => tts.speak('hello')).called(1);
    });

    test('empty language code -> no setLanguage', () async {
      await sut.speak('hello', languageCode: '');
      verifyNever(() => tts.setLanguage(any()));
    });

    final cases = <Object?, bool>{
      true: true,
      1: true,
      false: false,
      0: false,
      null: false,
    };
    cases.forEach((available, shouldSet) {
      test(
        'isLanguageAvailable=$available -> setLanguage: $shouldSet',
        () async {
          when(() => tts.isLanguageAvailable('hi'))
              .thenAnswer((_) async => available);
          await sut.speak('hello', languageCode: 'hi');
          verify(() => tts.isLanguageAvailable('hi')).called(1);
          if (shouldSet) {
            verify(() => tts.setLanguage('hi')).called(1);
          } else {
            verifyNever(() => tts.setLanguage(any()));
          }
          verify(() => tts.speak('hello')).called(1);
        },
      );
    });

    test('setLanguage happens before speak', () async {
      await sut.speak('hello', languageCode: 'en');
      verifyInOrder([
        () => tts.isLanguageAvailable('en'),
        () => tts.setLanguage('en'),
        () => tts.speak('hello'),
      ]);
    });
  });

  group('completion', () {
    test('awaitSpeakCompletion(true) before speaking', () async {
      await sut.speak('hello');
      verifyInOrder([
        () => tts.awaitSpeakCompletion(true),
        () => tts.speak('hello'),
      ]);
      verifyNever(() => tts.awaitSpeakCompletion(false));
    });

    test('awaitSpeakCompletion(true) is in effect for every speak', () async {
      await sut.speak('one');
      await sut.speak('two');
      verify(() => tts.speak('one')).called(1);
      verify(() => tts.speak('two')).called(1);
      // Called at least once and never disabled.
      verify(() => tts.awaitSpeakCompletion(true)).called(greaterThan(0));
      verifyNever(() => tts.awaitSpeakCompletion(false));
    });

    test('speak future resolves only after tts.speak resolves', () async {
      var released = false;
      when(() => tts.speak(any())).thenAnswer((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        released = true;
        return 1;
      });
      await sut.speak('hello');
      expect(released, isTrue);
    });
  });

  test('stop() calls tts.stop', () async {
    await sut.stop();
    verify(() => tts.stop()).called(1);
  });

  test('stop() before any speak is fine and calls tts.stop', () async {
    final fresh = SystemTextToSpeech(tts: tts);
    await fresh.stop();
    verify(() => tts.stop()).called(1);
    verifyNever(() => tts.speak(any()));
  });
}
