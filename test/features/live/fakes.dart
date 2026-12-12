// Deterministic fakes for LiveSessionController tests.
//
// Every fake can be "gated" with a Completer so a test can hold the
// controller inside a specific await and then change state (barge-in, stop,
// dispose) before releasing it.

import 'dart:async';
import 'dart:typed_data';

import 'package:vision_live/data/history_repository.dart';
import 'package:vision_live/domain/models.dart';
import 'package:vision_live/logic/prompt_builder.dart';
import 'package:vision_live/services/contracts.dart';

class FakeVlm implements VisionLanguageModel {
  bool loaded = false;
  bool disposed = false;
  int loadCalls = 0;
  int cancelCalls = 0;
  int disposeCalls = 0;
  Object? loadError;

  /// When set, [load] waits for it before finishing.
  Completer<void>? loadGate;

  /// When set, [generate] throws synchronously.
  Object? generateError;

  /// False simulates a native backend that keeps emitting after cancel.
  bool closeOnCancel = true;

  List<List<VlmTurn>> prompts = [];
  final outs = <StreamController<String>>[];
  StreamController<String>? out;

  @override
  bool get isLoaded => loaded;

  @override
  Future<void> load() async {
    loadCalls++;
    if (loadGate != null) await loadGate!.future;
    if (loadError != null) throw loadError!;
    loaded = true;
  }

  @override
  Stream<String> generate(List<VlmTurn> conversation) {
    prompts.add(conversation);
    if (generateError != null) throw generateError!;
    out = StreamController<String>();
    outs.add(out!);
    return out!.stream;
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
    if (closeOnCancel) await out?.close();
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    disposed = true;
  }
}

class FakeStt implements SpeechToText {
  int loadCalls = 0;
  int transcribeCalls = 0;
  bool disposed = false;
  Object? loadError;
  Object? error;

  /// When set, [transcribe] returns this future's value instead of [result].
  Completer<Transcript>? gate;
  Transcript result = const Transcript(
    text: 'what is this',
    languageCode: 'en',
  );

  @override
  Future<void> load() async {
    loadCalls++;
    if (loadError != null) throw loadError!;
  }

  @override
  Future<Transcript> transcribe(Float32List samples) async {
    transcribeCalls++;
    if (gate != null) return gate!.future;
    if (error != null) throw error!;
    return result;
  }

  @override
  Future<void> dispose() async => disposed = true;
}

class FakeVad implements VoiceActivityDetector {
  final events = StreamController<VadEvent>.broadcast();
  int loadCalls = 0;
  int processCalls = 0;
  bool disposed = false;
  Object? loadError;

  /// When set, [process] throws synchronously.
  Object? processError;

  @override
  Future<void> load() async {
    loadCalls++;
    if (loadError != null) throw loadError!;
  }

  @override
  Stream<VadEvent> process(Stream<Float32List> pcm) {
    processCalls++;
    if (processError != null) throw processError!;
    return events.stream;
  }

  @override
  Future<void> dispose() async => disposed = true;
}

class FakeMic implements AudioCapture {
  int startCalls = 0;
  int stopCalls = 0;

  /// When set, [start] throws synchronously.
  Object? startError;

  @override
  Stream<Float32List> start() {
    startCalls++;
    if (startError != null) throw startError!;
    return const Stream.empty();
  }

  @override
  Future<void> stop() async => stopCalls++;
}

class FakeTts implements TextToSpeech {
  final spoken = <String>[];
  final langs = <String?>[];
  String? lang;
  int speakCalls = 0;
  int stopCalls = 0;

  /// When set, [speak] waits for it (simulates audio playing).
  Completer<void>? speakGate;

  /// When set, the NEXT [stop] waits for it; later stops are immediate.
  Completer<void>? stopGateOnce;

  @override
  Future<void> speak(String text, {String? languageCode}) async {
    speakCalls++;
    spoken.add(text);
    langs.add(languageCode);
    lang = languageCode;
    if (speakGate != null) await speakGate!.future;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    final gate = stopGateOnce;
    stopGateOnce = null;
    if (gate != null) await gate.future;
  }
}

class FakeFrames implements FrameGrabber {
  bool fail = false;
  int calls = 0;

  /// When set, [captureFrame] waits for it.
  Completer<void>? gate;
  Uint8List frame = Uint8List.fromList([9]);

  @override
  Future<Uint8List> captureFrame() async {
    calls++;
    if (gate != null) await gate!.future;
    if (fail) throw StateError('no camera');
    return frame;
  }
}

class FakeLocation implements LocationService {
  FakeLocation(this.place, {this.fail = false});
  final String? place;
  final bool fail;
  int calls = 0;

  @override
  Future<String?> currentPlaceName() async {
    calls++;
    if (fail) throw StateError('gps');
    return place;
  }
}

/// Records every [build] call and delegates to the real [PromptBuilder].
class SpyPromptBuilder extends PromptBuilder {
  SpyPromptBuilder();

  final calls = <PromptCall>[];

  @override
  List<VlmTurn> build({
    required List<ChatMessage> history,
    required String userText,
    required Uint8List? frame,
    required List<Uint8List> attachments,
    String? placeName,
    String? languageCode,
    DateTime? now,
  }) {
    calls.add(
      PromptCall(
        history: List.of(history),
        userText: userText,
        frame: frame,
        attachments: List.of(attachments),
        placeName: placeName,
        languageCode: languageCode,
      ),
    );
    return super.build(
      history: history,
      userText: userText,
      frame: frame,
      attachments: attachments,
      placeName: placeName,
      languageCode: languageCode,
      now: now,
    );
  }
}

class PromptCall {
  PromptCall({
    required this.history,
    required this.userText,
    required this.frame,
    required this.attachments,
    required this.placeName,
    required this.languageCode,
  });

  final List<ChatMessage> history;
  final String userText;
  final Uint8List? frame;
  final List<Uint8List> attachments;
  final String? placeName;
  final String? languageCode;
}

/// Delegates to a real [HistoryRepository] but can hold [addMessage] open.
class GatedHistory implements HistoryRepository {
  GatedHistory(this._inner);

  final HistoryRepository _inner;
  int createSessionCalls = 0;

  /// When set, the NEXT [addMessage] waits for it before writing.
  Completer<void>? addGateOnce;

  @override
  Future<ChatMessage> addMessage(ChatMessage m) async {
    final gate = addGateOnce;
    addGateOnce = null;
    if (gate != null) await gate.future;
    return _inner.addMessage(m);
  }

  @override
  Future<Session> createSession(Session s) {
    createSessionCalls++;
    return _inner.createSession(s);
  }

  @override
  Future<void> updateSession(Session s) => _inner.updateSession(s);

  @override
  Future<List<Session>> listSessions() => _inner.listSessions();

  @override
  Future<Session?> getSession(int id) => _inner.getSession(id);

  @override
  Future<List<ChatMessage>> messagesFor(int sessionId) =>
      _inner.messagesFor(sessionId);

  @override
  Future<void> deleteSession(int id) => _inner.deleteSession(id);

  @override
  Future<void> close() => _inner.close();
}
