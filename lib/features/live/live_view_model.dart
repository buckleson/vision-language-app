import '../../domain/models.dart';
import 'live_session_controller.dart';

/// Text shown in the status pill for [phase].
String phaseLabel(LivePhase phase) => switch (phase) {
  LivePhase.idle => 'Tap to start',
  LivePhase.starting => 'Loading models…',
  LivePhase.listening => 'Listening…',
  LivePhase.transcribing => 'Transcribing…',
  LivePhase.thinking => 'Thinking…',
  LivePhase.answering => 'Speaking…',
};

/// True while a call is in progress (anything but idle).
bool isCallActive(LivePhase phase) => phase != LivePhase.idle;

/// What the caption area shows.
class CaptionText {
  const CaptionText({this.user = '', this.reply = ''});

  /// The last thing the user said or typed.
  final String user;

  /// The streaming reply, or the last assistant message.
  final String reply;

  bool get isEmpty => user.isEmpty && reply.isEmpty;
}

CaptionText captionFor(List<ChatMessage> messages, String partialReply) {
  var user = '';
  for (final m in messages.reversed) {
    if (m.role == MessageRole.user) {
      user = m.text;
      break;
    }
  }
  var reply = partialReply.trim();
  if (reply.isEmpty && messages.isNotEmpty) {
    final last = messages.last;
    if (last.role == MessageRole.assistant) reply = last.text;
  }
  return CaptionText(user: user, reply: reply);
}

/// Whether settings differ in a way that needs a new controller.
/// A speakReplies-only change does not: it is applied via the setter.
bool needsNewController(AppSettings a, AppSettings b) =>
    a.sttEngine != b.sttEngine || a.locationEnabled != b.locationEnabled;
