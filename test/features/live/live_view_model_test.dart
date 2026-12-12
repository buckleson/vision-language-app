import 'package:flutter_test/flutter_test.dart';
import 'package:vision_live/domain/models.dart';
import 'package:vision_live/features/live/live_session_controller.dart';
import 'package:vision_live/features/live/live_view_model.dart';

ChatMessage msg(MessageRole r, String t) =>
    ChatMessage(sessionId: 1, role: r, text: t, createdAt: DateTime(2026));

void main() {
  test('phaseLabel covers every phase', () {
    expect(phaseLabel(LivePhase.idle), 'Tap to start');
    expect(phaseLabel(LivePhase.starting), 'Loading models…');
    expect(phaseLabel(LivePhase.listening), 'Listening…');
    expect(phaseLabel(LivePhase.transcribing), 'Transcribing…');
    expect(phaseLabel(LivePhase.thinking), 'Thinking…');
    expect(phaseLabel(LivePhase.answering), 'Speaking…');
  });

  test('isCallActive', () {
    expect(isCallActive(LivePhase.idle), isFalse);
    expect(isCallActive(LivePhase.listening), isTrue);
  });

  group('captionFor', () {
    test('empty', () => expect(captionFor([], '').isEmpty, isTrue));

    test('partial reply wins over last assistant message', () {
      final c = captionFor([
        msg(MessageRole.user, 'hi'),
        msg(MessageRole.assistant, 'old'),
      ], 'new so far');
      expect(c.user, 'hi');
      expect(c.reply, 'new so far');
    });

    test('shows last assistant message when not streaming', () {
      final c = captionFor([
        msg(MessageRole.user, 'a'),
        msg(MessageRole.assistant, 'b'),
        msg(MessageRole.user, 'c'),
        msg(MessageRole.assistant, 'd'),
      ], '');
      expect((c.user, c.reply), ('c', 'd'));
    });

    test('no stale reply while a new question is pending', () {
      final c = captionFor([
        msg(MessageRole.user, 'a'),
        msg(MessageRole.assistant, 'b'),
        msg(MessageRole.user, 'c'),
      ], '');
      expect((c.user, c.reply), ('c', ''));
    });
  });

  test('needsNewController ignores nothing relevant', () {
    const a = AppSettings();
    expect(needsNewController(a, a.copyWith()), isFalse);
    expect(needsNewController(a, a.copyWith(speakReplies: false)), isFalse);
    expect(
      needsNewController(a, a.copyWith(sttEngine: SttEngine.whisper)),
      isTrue,
    );
    expect(needsNewController(a, a.copyWith(locationEnabled: true)), isTrue);
  });
}
