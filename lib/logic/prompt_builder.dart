import 'dart:typed_data';

import '../domain/models.dart';
import '../services/contracts.dart';

/// Builds the conversation sent to the vision-language model for one turn.
class PromptBuilder {
  const PromptBuilder();

  /// Number of most recent user/assistant history messages kept as context.
  static const maxHistoryTurns = 6;

  /// Used when the user's utterance is blank.
  static const defaultUserText = 'Describe what you see.';

  /// Returns the system turn, the recent text-only [history], and the final
  /// user turn carrying [frame] and [attachments] as images.
  List<VlmTurn> build({
    required List<ChatMessage> history,
    required String userText,
    required Uint8List? frame,
    required List<Uint8List> attachments,
    String? placeName,
    String? languageCode,
    DateTime? now,
  }) {
    final recent = history.where((m) => m.role != MessageRole.system).toList();
    final tail = recent.length > maxHistoryTurns
        ? recent.sublist(recent.length - maxHistoryTurns)
        : recent;

    final trimmed = userText.trim();
    final question = trimmed.isEmpty ? defaultUserText : trimmed;

    return [
      VlmTurn(
        role: MessageRole.system,
        text: _systemText(placeName, languageCode, now),
      ),
      for (final m in tail) VlmTurn(role: m.role, text: m.text),
      VlmTurn(
        role: MessageRole.user,
        text: _userText(
          question,
          hasFrame: frame != null,
          attachments: attachments.length,
        ),
        images: [?frame, ...attachments],
      ),
    ];
  }

  static String _systemText(
    String? placeName,
    String? languageCode,
    DateTime? now,
  ) {
    final b = StringBuffer(
      'You are a helpful real-time visual assistant looking through the '
      "user's phone camera. Answer concisely in 1-3 sentences. Your reply "
      'will be spoken aloud, so do not use markdown. Reply in the same '
      'language the user spoke.',
    );
    if (languageCode != null) {
      b.write(' The user is speaking language code "$languageCode".');
    }
    if (placeName != null) b.write(' The user is near $placeName.');
    if (now != null) {
      b.write(' The current local date and time is ${_format(now)}.');
    }
    return b.toString();
  }

  static String _userText(
    String question, {
    required bool hasFrame,
    required int attachments,
  }) {
    if (attachments == 0) return question;
    final first = hasFrame ? 2 : 1;
    final last = first + attachments - 1;
    final which = first == last
        ? 'Image $first is a'
        : 'Images $first-$last are';
    final kind = first == last
        ? 'screenshot or photo'
        : 'screenshots or photos';
    final intro = hasFrame
        ? 'Image 1 is the live camera view. $which $kind provided by the user.'
        : '$which $kind provided by the user.';
    return '$intro\n$question';
  }

  static String _format(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
}
