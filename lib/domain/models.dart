/// Core domain types shared by every layer. Plain immutable data, no Flutter.
library;

enum MessageRole { system, user, assistant }

/// One recorded live session ("call") in history.
class Session {
  const Session({
    this.id,
    required this.title,
    required this.startedAt,
    this.placeName,
  });

  final int? id;
  final String title;
  final DateTime startedAt;

  /// Coarse location ("Pune, India"); null when location is off or unknown.
  final String? placeName;

  Session copyWith({int? id, String? title, String? placeName}) => Session(
    id: id ?? this.id,
    title: title ?? this.title,
    startedAt: startedAt,
    placeName: placeName ?? this.placeName,
  );
}

/// One message inside a session. [imagePaths] are files on disk
/// (camera frames and attached screenshots) shown in history.
class ChatMessage {
  const ChatMessage({
    this.id,
    required this.sessionId,
    required this.role,
    required this.text,
    this.imagePaths = const [],
    required this.createdAt,
  });

  final int? id;
  final int sessionId;
  final MessageRole role;
  final String text;
  final List<String> imagePaths;
  final DateTime createdAt;
}

enum SttEngine { qwen3Asr, whisper }

class AppSettings {
  const AppSettings({
    this.sttEngine = SttEngine.qwen3Asr,
    this.speakReplies = true,
    this.locationEnabled = false,
  });

  final SttEngine sttEngine;
  final bool speakReplies;

  /// User opted in to location context. Permission may still be denied.
  final bool locationEnabled;

  AppSettings copyWith({
    SttEngine? sttEngine,
    bool? speakReplies,
    bool? locationEnabled,
  }) => AppSettings(
    sttEngine: sttEngine ?? this.sttEngine,
    speakReplies: speakReplies ?? this.speakReplies,
    locationEnabled: locationEnabled ?? this.locationEnabled,
  );
}
