import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../data/history_repository.dart';
import '../../domain/models.dart';
import '../../logic/prompt_builder.dart';
import '../../services/contracts.dart';

/// Where the live session currently is. See "Live session state machine" in
/// docs/ARCHITECTURE.md.
enum LivePhase { idle, starting, listening, transcribing, thinking, answering }

/// Drives one hands-free live session: mic -> VAD -> STT -> VLM -> TTS, with
/// barge-in, typed questions and image attachments. Every message is persisted
/// through [HistoryRepository].
class LiveSessionController extends ChangeNotifier {
  LiveSessionController({
    required this._vlm,
    required this._stt,
    required this._vad,
    required this._mic,
    required this._tts,
    required this._frames,
    required this._history,
    this._promptBuilder = const PromptBuilder(),
    this._location,
    required this._speakReplies,
    required this._saveImage,
    Future<Uint8List> Function(Uint8List bytes)? prepareAttachment,
    DateTime Function()? now,
  }) : _prepareAttachment = prepareAttachment ?? _identity,
       _now = now ?? DateTime.now;

  /// Most images that can be queued for one question.
  static const maxAttachments = 4;

  /// Longest auto-generated session title, before the ellipsis.
  static const maxTitleLength = 40;

  static Future<Uint8List> _identity(Uint8List bytes) async => bytes;

  final VisionLanguageModel _vlm;
  final SpeechToText _stt;
  final VoiceActivityDetector _vad;
  final AudioCapture _mic;
  final TextToSpeech _tts;
  final FrameGrabber _frames;
  final HistoryRepository _history;
  final PromptBuilder _promptBuilder;
  final LocationService? _location;
  bool _speakReplies;
  final Future<String> Function(Uint8List bytes) _saveImage;
  final Future<Uint8List> Function(Uint8List bytes) _prepareAttachment;
  final DateTime Function() _now;

  LivePhase _phase = LivePhase.idle;
  Session? _session;
  final List<ChatMessage> _messages = [];
  String _partialReply = '';
  final List<Uint8List> _pending = [];
  int _preparing = 0;
  String? _error;
  bool _micAvailable = true;
  bool _disposed = false;

  // Which components this controller loaded (and so must dispose).
  bool _loadedVlm = false;
  bool _loadedStt = false;
  bool _loadedVad = false;

  StreamSubscription<VadEvent>? _sub;

  /// Generation counter. Starting a turn, barge-in and stop() all bump it; an
  /// async continuation that finds its captured value stale must not touch
  /// state.
  int _turn = 0;

  /// Session epoch. Bumped by [start] and [stop]; async work that outlives
  /// its session (writes, attachment preparation) compares it before touching
  /// in-memory state.
  int _epoch = 0;

  Future<void>? _vlmLoad;
  Future<void>? _sttLoad;
  Future<void>? _vadLoad;

  /// Current phase of the live state machine.
  LivePhase get phase => _phase;

  /// The current (or, after [stop], last) session; null before the first start.
  Session? get session => _session;

  /// Messages of the current session, oldest first.
  List<ChatMessage> get messages => UnmodifiableListView(_messages);

  /// Assistant text streaming in right now; empty otherwise.
  String get partialReply => _partialReply;

  /// Images queued for the next question.
  List<Uint8List> get pendingAttachments => UnmodifiableListView(_pending);

  /// Last user-facing error, or null.
  String? get error => _error;

  /// False once the mic or VAD failed; typed input still works.
  bool get micAvailable => _micAvailable;

  /// Dismisses [error].
  void clearError() {
    if (_error == null) return;
    _error = null;
    _notify();
  }

  /// Loads the models (once), creates a session and starts listening. Only
  /// acts from [LivePhase.idle].
  Future<void> start() async {
    if (_phase != LivePhase.idle) return;
    final token = ++_turn;
    _epoch++;
    _preparing = 0;
    _phase = LivePhase.starting;
    _messages.clear();
    _pending.clear();
    _partialReply = '';
    _error = null;
    _micAvailable = true;
    _session = null;
    _notify();

    try {
      await (_vlmLoad ??= _loadOnce(_vlmBody, () => _vlmLoad = null));
      if (_disposed) return;
      await (_sttLoad ??= _loadOnce(_sttBody, () => _sttLoad = null));
      if (_disposed) return;
      await (_vadLoad ??= _loadOnce(_vadBody, () => _vadLoad = null));
    } catch (_) {
      if (token != _turn) return;
      _fail("Couldn't load the models. Please try again.");
      return;
    }
    if (token != _turn) return;

    try {
      var session = await _history.createSession(
        Session(title: 'New session', startedAt: _now()),
      );
      if (token != _turn) return;
      _session = session;
      final location = _location;
      if (location != null) {
        String? place;
        try {
          place = await location.currentPlaceName();
        } catch (_) {
          place = null;
        }
        if (token != _turn) return;
        if (place != null) {
          session = session.copyWith(placeName: place);
          await _history.updateSession(session);
          if (token != _turn) return;
          _session = session;
        }
      }
    } catch (_) {
      if (token != _turn) return;
      _fail("Couldn't start the session. Please try again.");
      return;
    }

    try {
      _sub = _vad
          .process(_mic.start())
          .listen(_onVad, onError: (Object _) => _onMicError());
    } catch (_) {
      _onMicError();
    }
    _phase = LivePhase.listening;
    _notify();
  }

  /// Stops listening and any in-flight turn. Persisted messages and [session]
  /// stay readable until the next [start].
  Future<void> stop() async {
    if (_phase == LivePhase.idle) return;
    final wasBusy =
        _phase == LivePhase.thinking || _phase == LivePhase.answering;
    _turn++;
    _epoch++;
    _partialReply = '';
    final sub = _sub;
    _sub = null;
    await _quiet(() async => sub?.cancel());
    await _quiet(_mic.stop);
    await _quiet(_tts.stop);
    if (wasBusy) await _quiet(_vlm.cancel);
    _phase = LivePhase.idle;
    _notify();
  }

  /// Whether replies are spoken. Turning it off silences speech in progress.
  set speakReplies(bool value) {
    _speakReplies = value;
    if (!value && _phase == LivePhase.answering) unawaited(_quiet(_tts.stop));
  }

  /// Asks a typed question. Returns false (doing nothing) unless the session
  /// is listening and [text] is not blank. The turn then runs in the
  /// background; watch [phase] and [messages].
  Future<bool> askText(String text) async {
    final trimmed = text.trim();
    if (_phase != LivePhase.listening || trimmed.isEmpty) return false;
    final token = ++_turn;
    _phase = LivePhase.thinking;
    _notify();
    unawaited(_runTurn(token, trimmed, null));
    return true;
  }

  /// Queues an image for the next question, after [prepareAttachment].
  /// Ignored while idle; capped at [maxAttachments].
  void addAttachment(Uint8List bytes) {
    if (_phase == LivePhase.idle) return;
    if (_pending.length + _preparing >= maxAttachments) {
      _error = 'Up to $maxAttachments images per question.';
      _notify();
      return;
    }
    unawaited(_prepare(bytes));
  }

  /// Removes the queued image at [index]; out-of-range is ignored.
  void removeAttachment(int index) {
    if (index < 0 || index >= _pending.length) return;
    _pending.removeAt(index);
    _notify();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(stop());
    if (_loadedVlm) unawaited(_vlm.dispose());
    if (_loadedStt) unawaited(_stt.dispose());
    if (_loadedVad) unawaited(_vad.dispose());
    super.dispose();
  }

  Future<void> _prepare(Uint8List bytes) async {
    final epoch = _epoch;
    _preparing++;
    try {
      final prepared = await _prepareAttachment(bytes);
      if (epoch != _epoch) return;
      _pending.add(prepared);
    } catch (_) {
      if (epoch != _epoch) return;
      _error = "Couldn't attach that image.";
    }
    _preparing--;
    _notify();
  }

  void _onVad(VadEvent event) {
    switch (event) {
      case SpeechStarted():
        _bargeIn();
      case SpeechEnded(:final samples):
        unawaited(_onSpeechEnded(samples));
    }
  }

  void _onMicError() {
    _micAvailable = false;
    _error = 'Microphone problem. You can still type your questions.';
    _notify();
  }

  Future<void> _bargeIn() async {
    if (_phase != LivePhase.thinking && _phase != LivePhase.answering) return;
    _turn++;
    final sessionId = _session!.id!;
    final epoch = _epoch;
    final partial = _partialReply;
    _partialReply = '';
    _phase = LivePhase.listening;
    _notify();
    await _quiet(_tts.stop);
    await _quiet(_vlm.cancel);
    if (partial.isNotEmpty) {
      await _persist(sessionId, epoch, MessageRole.assistant, '$partial …');
    }
  }

  Future<void> _onSpeechEnded(Float32List samples) async {
    if (_phase != LivePhase.listening) return;
    final token = ++_turn;
    _phase = LivePhase.transcribing;
    _notify();
    final Transcript transcript;
    try {
      transcript = await _stt.transcribe(samples);
    } catch (_) {
      if (token != _turn) return;
      _error = "Didn't catch that — please try again.";
      _phase = LivePhase.listening;
      _notify();
      return;
    }
    if (token != _turn) return;
    final text = transcript.text.trim();
    if (text.isEmpty) {
      _phase = LivePhase.listening;
      _notify();
      return;
    }
    _phase = LivePhase.thinking;
    _notify();
    await _runTurn(token, text, transcript.languageCode);
  }

  /// Runs one question to completion. Every await is followed by a staleness
  /// check so a barge-in or stop() cleanly abandons the turn.
  Future<void> _runTurn(int token, String text, String? languageCode) async {
    final session = _session!;
    final epoch = _epoch;
    try {
      Uint8List? frame;
      try {
        frame = await _frames.captureFrame();
      } catch (_) {
        frame = null;
      }
      if (token != _turn) return;

      final attachments = List<Uint8List>.of(_pending);
      _pending.clear();
      _notify();
      final paths = <String>[];
      for (final image in [?frame, ...attachments]) {
        paths.add(await _saveImage(image));
        if (token != _turn) return;
      }

      final history = List<ChatMessage>.of(_messages);
      final isFirst = !history.any((m) => m.role == MessageRole.user);
      await _persist(
        session.id!,
        epoch,
        MessageRole.user,
        text,
        imagePaths: paths,
      );
      if (token != _turn) return;
      if (isFirst) await _retitle(session, epoch, text);
      if (token != _turn) return;

      final prompt = _promptBuilder.build(
        history: history,
        userText: text,
        frame: frame,
        attachments: attachments,
        placeName: _session?.placeName,
        languageCode: languageCode,
        now: _now(),
      );
      await for (final delta in _vlm.generate(prompt)) {
        if (token != _turn) return;
        _partialReply += delta;
        _phase = LivePhase.answering;
        _notify();
      }
      if (token != _turn) return;

      final reply = _partialReply.trim();
      if (reply.isNotEmpty) {
        await _persist(session.id!, epoch, MessageRole.assistant, reply);
      }
      if (token != _turn) return;
      _partialReply = '';
      _error = null;
      if (reply.isNotEmpty && _speakReplies) {
        _phase = LivePhase.answering;
        _notify();
        await _tts.speak(reply, languageCode: languageCode);
        if (token != _turn) return;
      }
      _phase = LivePhase.listening;
      _notify();
    } catch (_) {
      if (token != _turn) return;
      _partialReply = '';
      _error = 'Something went wrong answering. Try again.';
      _phase = LivePhase.listening;
      _notify();
    }
  }

  /// Writes a message to [sessionId]. The in-memory list is only touched if
  /// the session [epoch] is still current.
  Future<void> _persist(
    int sessionId,
    int epoch,
    MessageRole role,
    String text, {
    List<String> imagePaths = const [],
  }) async {
    final saved = await _history.addMessage(
      ChatMessage(
        sessionId: sessionId,
        role: role,
        text: text,
        imagePaths: imagePaths,
        createdAt: _now(),
      ),
    );
    if (epoch != _epoch) return;
    _messages.add(saved);
    _notify();
  }

  Future<void> _retitle(Session current, int epoch, String text) async {
    final t = text.trim();
    final title = t.length > maxTitleLength
        ? '${t.substring(0, maxTitleLength)}…'
        : t;
    final session = current.copyWith(title: title);
    await _history.updateSession(session);
    if (epoch != _epoch) return;
    _session = session;
    _notify();
  }

  Future<void> _loadOnce(
    Future<void> Function() body,
    void Function() reset,
  ) async {
    await null;
    try {
      await body();
    } catch (_) {
      reset();
      rethrow;
    }
  }

  Future<void> _vlmBody() async {
    if (_vlm.isLoaded) return;
    await _vlm.load();
    _loadedVlm = true;
    if (_disposed) await _quiet(_vlm.dispose);
  }

  Future<void> _sttBody() async {
    await _stt.load();
    _loadedStt = true;
    if (_disposed) await _quiet(_stt.dispose);
  }

  Future<void> _vadBody() async {
    await _vad.load();
    _loadedVad = true;
    if (_disposed) await _quiet(_vad.dispose);
  }

  void _fail(String message) {
    _error = message;
    _phase = LivePhase.idle;
    _notify();
  }

  Future<void> _quiet(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {}
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}
