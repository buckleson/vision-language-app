import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vision_live/data/history_repository.dart';
import 'package:vision_live/domain/models.dart';
import 'package:vision_live/features/live/live_session_controller.dart';
import 'package:vision_live/logic/prompt_builder.dart';
import 'package:vision_live/services/contracts.dart';

import 'fakes.dart';

void main() {
  sqfliteFfiInit();

  late HistoryRepository history;
  late FakeVlm vlm;
  late FakeStt stt;
  late FakeVad vad;
  late FakeMic mic;
  late FakeTts tts;
  late FakeFrames frames;
  late LiveSessionController c;
  var saved = <Uint8List>[];

  LiveSessionController make({
    LocationService? location,
    bool speak = true,
    Future<Uint8List> Function(Uint8List)? prepare,
    PromptBuilder promptBuilder = const PromptBuilder(),
    HistoryRepository? repo,
  }) => LiveSessionController(
    vlm: vlm,
    stt: stt,
    vad: vad,
    mic: mic,
    tts: tts,
    frames: frames,
    history: repo ?? history,
    promptBuilder: promptBuilder,
    location: location,
    speakReplies: speak,
    prepareAttachment: prepare,
    saveImage: (b) async {
      saved.add(b);
      return '/img/${saved.length}.jpg';
    },
    now: () => DateTime.utc(2026, 1, 2, 3, 4),
  );

  setUp(() async {
    history = await HistoryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    vlm = FakeVlm();
    stt = FakeStt();
    vad = FakeVad();
    mic = FakeMic();
    tts = FakeTts();
    frames = FakeFrames();
    saved = [];
    c = make();
  });

  tearDown(() async {
    c.dispose();
    await history.close();
  });

  Future<void> until(bool Function() cond) async {
    for (var i = 0; i < 500 && !cond(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(cond(), isTrue, reason: 'condition not reached');
  }

  Future<void> speak() async {
    vad.events.add(SpeechEnded(Float32List(10)));
  }

  Future<void> startAnswering() async {
    await c.start();
    await speak();
    await until(() => vlm.out != null);
    vlm.out!.add('Hel');
    await until(() => c.phase == LivePhase.answering);
  }

  test('start loads once, creates session with place, listens', () async {
    c.dispose();
    c = make(location: FakeLocation('Pune, India'));
    await c.start();
    expect(c.phase, LivePhase.listening);
    expect(c.session!.title, 'New session');
    expect(c.session!.placeName, 'Pune, India');
    expect(
      (await history.getSession(c.session!.id!))!.placeName,
      'Pune, India',
    );
    final first = c.session!.id;
    await c.stop();
    expect(c.phase, LivePhase.idle);
    expect(c.session, isNotNull);
    await c.start();
    expect(c.session!.id, isNot(first));
    expect(c.messages, isEmpty);
    expect(vlm.loadCalls, 1);
    expect(stt.loadCalls, 1);
    expect(vad.loadCalls, 1);
  });

  test('location failure is ignored', () async {
    c.dispose();
    c = make(location: FakeLocation(null, fail: true));
    await c.start();
    expect(c.phase, LivePhase.listening);
    expect(c.session!.placeName, isNull);
  });

  test('model load failure sets error and returns to idle', () async {
    vlm.loadError = StateError('boom');
    await c.start();
    expect(c.phase, LivePhase.idle);
    expect(c.error, isNotNull);
    expect(c.session, isNull);
  });

  test('voice happy path persists, titles, speaks', () async {
    await c.start();
    await speak();
    await until(() => vlm.out != null);
    expect(c.phase, LivePhase.thinking);
    vlm.out!.add('A ');
    await until(() => c.phase == LivePhase.answering);
    vlm.out!.add('cat.');
    await until(() => c.partialReply == 'A cat.');
    await vlm.out!.close();
    await until(() => c.phase == LivePhase.listening);

    expect(c.partialReply, '');
    expect(tts.spoken, ['A cat.']);
    expect(tts.lang, 'en');
    expect(c.messages.map((m) => m.role), [
      MessageRole.user,
      MessageRole.assistant,
    ]);
    expect(c.messages.first.imagePaths, ['/img/1.jpg']);
    expect(c.session!.title, 'what is this');
    final stored = await history.messagesFor(c.session!.id!);
    expect(stored.map((m) => m.text), ['what is this', 'A cat.']);
    expect(vlm.prompts.single.last.images, hasLength(1));
  });

  test('long first question is truncated for the title', () async {
    await c.start();
    await c.askText('x' * 50);
    await until(() => vlm.out != null);
    expect(c.session!.title, '${'x' * 40}…');
  });

  test('speakReplies false skips tts; empty output persists nothing', () async {
    c.dispose();
    c = make(speak: false);
    await c.start();
    await c.askText('hi');
    await until(() => vlm.out != null);
    vlm.out!.add('ok');
    await until(() => c.partialReply == 'ok');
    await vlm.out!.close();
    await until(() => c.phase == LivePhase.listening);
    expect(tts.spoken, isEmpty);

    await c.askText('again');
    await until(() => vlm.prompts.length == 2);
    await vlm.out!.close();
    await until(() => c.phase == LivePhase.listening);
    expect(c.messages.map((m) => m.text), ['hi', 'ok', 'again']);
  });

  test('frame failure continues without frame', () async {
    frames.fail = true;
    await c.start();
    await c.askText('hello');
    await until(() => vlm.out != null);
    expect(vlm.prompts.single.last.images, isEmpty);
    expect(c.messages.first.imagePaths, isEmpty);
  });

  test('generate error surfaces and persists no reply', () async {
    await c.start();
    await c.askText('hello');
    await until(() => vlm.out != null);
    vlm.out!.add('par');
    await until(() => c.partialReply == 'par');
    vlm.out!.addError(StateError('x'));
    await until(() => c.phase == LivePhase.listening);
    expect(c.error, 'Something went wrong answering. Try again.');
    expect(c.partialReply, '');
    expect(c.messages.map((m) => m.role), [MessageRole.user]);
    c.clearError();
    expect(c.error, isNull);
  });

  test('barge-in persists partial reply and drops the stale turn', () async {
    await startAnswering();
    final stream = vlm.out!;
    vad.events.add(const SpeechStarted());
    await until(() => c.messages.length == 2);
    expect(c.phase, LivePhase.listening);
    expect(c.partialReply, '');
    expect(c.messages.last.text, 'Hel …');
    expect(tts.stopCalls, 1);
    expect(vlm.cancelCalls, 1);
    expect(stream.isClosed, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(c.phase, LivePhase.listening);
    expect(c.messages, hasLength(2));
    expect(tts.spoken, isEmpty);
  });

  test('SpeechStarted while listening is ignored', () async {
    await c.start();
    vad.events.add(const SpeechStarted());
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(tts.stopCalls, 0);
    expect(vlm.cancelCalls, 0);
    expect(c.phase, LivePhase.listening);
  });

  test('utterance while busy is dropped', () async {
    await startAnswering();
    await speak();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(vlm.prompts, hasLength(1));
  });

  test('blank transcript returns to listening silently', () async {
    stt.result = const Transcript(text: '  ');
    await c.start();
    await speak();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(c.phase, LivePhase.listening);
    expect(c.error, isNull);
    expect(c.messages, isEmpty);
  });

  test('stt error sets error and keeps listening', () async {
    stt.error = StateError('x');
    await c.start();
    await speak();
    await until(() => c.error != null);
    expect(c.error, "Didn't catch that — please try again.");
    expect(c.phase, LivePhase.listening);
  });

  test('mic error disables mic but keeps listening', () async {
    await c.start();
    vad.events.addError(StateError('mic'));
    await until(() => !c.micAvailable);
    expect(c.error, isNotNull);
    expect(c.phase, LivePhase.listening);
  });

  group('askText', () {
    test('rejected when idle, blank, or busy', () async {
      expect(await c.askText('hi'), isFalse);
      await c.start();
      expect(await c.askText('   '), isFalse);
      expect(await c.askText('hi'), isTrue);
      expect(await c.askText('again'), isFalse);
    });

    test('uses null language code', () async {
      await c.start();
      await c.askText('hi');
      await until(() => vlm.out != null);
      vlm.out!.add('yo');
      await vlm.out!.close();
      await until(() => tts.spoken.isNotEmpty);
      expect(tts.lang, isNull);
    });
  });

  group('attachments', () {
    test('ignored while idle', () async {
      c.addAttachment(Uint8List.fromList([1]));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(c.pendingAttachments, isEmpty);
    });

    test('prepared, capped at 4, remove is bounds-safe', () async {
      c.dispose();
      c = make(prepare: (b) async => Uint8List.fromList([...b, 0]));
      await c.start();
      for (var i = 0; i < 5; i++) {
        c.addAttachment(Uint8List.fromList([i]));
      }
      expect(c.error, 'Up to 4 images per question.');
      await until(() => c.pendingAttachments.length == 4);
      expect(c.pendingAttachments.first, [0, 0]);
      c.removeAttachment(-1);
      c.removeAttachment(9);
      c.removeAttachment(0);
      expect(c.pendingAttachments, hasLength(3));
    });

    test('are consumed and saved by the next turn', () async {
      await c.start();
      c.addAttachment(Uint8List.fromList([7]));
      c.addAttachment(Uint8List.fromList([8]));
      await until(() => c.pendingAttachments.length == 2);
      await c.askText('look');
      await until(() => vlm.out != null);
      expect(c.pendingAttachments, isEmpty);
      expect(c.messages.first.imagePaths, hasLength(3));
      expect(vlm.prompts.single.last.images, hasLength(3));
    });
  });

  test('stop cancels a busy turn and keeps messages', () async {
    await startAnswering();
    await c.stop();
    expect(c.phase, LivePhase.idle);
    expect(vlm.cancelCalls, 1);
    expect(mic.stopCalls, 1);
    expect(c.messages, hasLength(1));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(c.phase, LivePhase.idle);
    expect(c.partialReply, '');
  });

  test('dispose releases only what it loaded', () async {
    await c.start();
    c.dispose();
    expect(vlm.disposed && stt.disposed && vad.disposed, isTrue);

    final preloaded = FakeVlm()..loaded = true;
    final d = LiveSessionController(
      vlm: preloaded,
      stt: stt,
      vad: vad,
      mic: mic,
      tts: tts,
      frames: frames,
      history: history,
      speakReplies: false,
      saveImage: (_) async => '',
    );
    await d.start();
    d.dispose();
    expect(preloaded.disposed, isFalse);
  });

  // ---------------------------------------------------------------------------
  // Edge cases (spec-driven).
  // ---------------------------------------------------------------------------

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  /// Asks [q] by text and streams [deltas] as the reply, then waits for the
  /// controller to go back to listening.
  Future<void> answer(String q, List<String> deltas) async {
    final n = vlm.prompts.length;
    expect(await c.askText(q), isTrue);
    await until(() => vlm.prompts.length == n + 1);
    for (final d in deltas) {
      vlm.out!.add(d);
    }
    await vlm.out!.close();
    await until(() => c.phase == LivePhase.listening);
  }

  Future<List<String>> storedTexts() async =>
      (await history.messagesFor(c.session!.id!)).map((m) => m.text).toList();

  group('start', () {
    test('goes idle -> starting -> listening', () async {
      final phases = <LivePhase>[];
      c.addListener(() => phases.add(c.phase));
      await c.start();
      expect(phases.first, LivePhase.starting);
      expect(phases.last, LivePhase.listening);
      expect(phases.toSet(), {LivePhase.starting, LivePhase.listening});
    });

    test('a second concurrent start is a no-op', () async {
      final repo = GatedHistory(history);
      c.dispose();
      c = make(repo: repo);
      vlm.loadGate = Completer<void>();
      final first = c.start();
      expect(c.phase, LivePhase.starting);
      await c.start();
      expect(c.phase, LivePhase.starting);
      vlm.loadGate!.complete();
      await first;
      expect(c.phase, LivePhase.listening);
      expect([vlm.loadCalls, stt.loadCalls, vad.loadCalls], [1, 1, 1]);
      expect(repo.createSessionCalls, 1);
      expect(mic.startCalls, 1);
      expect(vad.processCalls, 1);
    });

    test('start while listening is a no-op', () async {
      await c.start();
      final id = c.session!.id;
      await c.start();
      expect(c.session!.id, id);
      expect(await history.listSessions(), hasLength(1));
      expect(mic.startCalls, 1);
    });

    test(
      'vlm load failure: idle, error, no session; retry loads rest',
      () async {
        vlm.loadError = StateError('vlm');
        await c.start();
        expect(c.phase, LivePhase.idle);
        expect(c.error, isNotNull);
        expect(c.session, isNull);
        expect(await history.listSessions(), isEmpty);
        expect(mic.startCalls, 0);
        expect([vlm.loadCalls, stt.loadCalls, vad.loadCalls], [1, 0, 0]);
        vlm.loadError = null;
        await c.start();
        expect(c.phase, LivePhase.listening);
        expect(c.error, isNull);
        expect([vlm.loadCalls, stt.loadCalls, vad.loadCalls], [2, 1, 1]);
      },
    );

    test('stt load failure: retry reloads only stt (and vad)', () async {
      stt.loadError = StateError('stt');
      await c.start();
      expect(c.phase, LivePhase.idle);
      expect(c.error, isNotNull);
      expect([vlm.loadCalls, stt.loadCalls, vad.loadCalls], [1, 1, 0]);
      stt.loadError = null;
      await c.start();
      expect(c.phase, LivePhase.listening);
      expect(c.error, isNull);
      expect([vlm.loadCalls, stt.loadCalls, vad.loadCalls], [1, 2, 1]);
    });

    test('vad load failure: retry reloads only vad', () async {
      vad.loadError = StateError('vad');
      await c.start();
      expect(c.phase, LivePhase.idle);
      expect(c.error, isNotNull);
      vad.loadError = null;
      await c.start();
      expect(c.phase, LivePhase.listening);
      expect([vlm.loadCalls, stt.loadCalls, vad.loadCalls], [1, 1, 2]);
      await c.stop();
      await c.start();
      expect([vlm.loadCalls, stt.loadCalls, vad.loadCalls], [1, 1, 2]);
    });

    test('a preloaded vlm is not loaded again', () async {
      vlm.loaded = true;
      await c.start();
      expect(vlm.loadCalls, 0);
      expect(c.phase, LivePhase.listening);
    });

    test(
      'start after stop: new session, all state cleared, no reload',
      () async {
        await c.start();
        final first = c.session!.id!;
        await answer('hi', ['yo']);
        for (var i = 0; i < 4; i++) {
          c.addAttachment(Uint8List.fromList([i]));
        }
        await until(() => c.pendingAttachments.length == 4);
        c.addAttachment(Uint8List.fromList([5]));
        expect(c.error, isNotNull);
        await c.stop();
        expect(c.messages, hasLength(2));

        await c.start();
        expect(c.phase, LivePhase.listening);
        expect(c.session!.id, isNot(first));
        expect(c.session!.title, 'New session');
        expect(c.messages, isEmpty);
        expect(c.pendingAttachments, isEmpty);
        expect(c.partialReply, '');
        expect(c.error, isNull);
        expect(c.micAvailable, isTrue);
        expect([vlm.loadCalls, stt.loadCalls, vad.loadCalls], [1, 1, 1]);
        expect((await history.messagesFor(first)).map((m) => m.text), [
          'hi',
          'yo',
        ]);
        expect(await history.listSessions(), hasLength(2));
      },
    );

    test('start after stop resets micAvailable', () async {
      vad.processError = StateError('mic');
      await c.start();
      expect(c.micAvailable, isFalse);
      await c.stop();
      vad.processError = null;
      await c.start();
      expect(c.micAvailable, isTrue);
    });
  });

  group('location', () {
    test('place is saved on the session in the DB', () async {
      final loc = FakeLocation('Kyoto, Japan');
      c.dispose();
      c = make(location: loc);
      await c.start();
      expect(loc.calls, 1);
      expect(c.session!.placeName, 'Kyoto, Japan');
      expect(
        (await history.getSession(c.session!.id!))!.placeName,
        'Kyoto, Japan',
      );
    });

    test('null place -> listening, no place stored', () async {
      c.dispose();
      c = make(location: FakeLocation(null));
      await c.start();
      expect(c.phase, LivePhase.listening);
      expect(c.session!.placeName, isNull);
      expect((await history.getSession(c.session!.id!))!.placeName, isNull);
    });

    test('throwing location -> listening, no place stored', () async {
      c.dispose();
      c = make(location: FakeLocation('x', fail: true));
      await c.start();
      expect(c.phase, LivePhase.listening);
      expect(c.error, isNull);
      expect((await history.getSession(c.session!.id!))!.placeName, isNull);
    });

    test('disabled location (null service) is never called', () async {
      final loc = FakeLocation('Nowhere');
      c.dispose();
      c = make();
      await c.start();
      await answer('where am I', ['?']);
      expect(loc.calls, 0);
      expect(c.session!.placeName, isNull);
      expect(vlm.prompts.single.first.text, isNot(contains('Nowhere')));
    });

    test('place reaches the prompt', () async {
      final spy = SpyPromptBuilder();
      c.dispose();
      c = make(location: FakeLocation('Pune'), promptBuilder: spy);
      await c.start();
      await answer('hi', ['yo']);
      expect(spy.calls.single.placeName, 'Pune');
    });
  });

  group('VAD', () {
    test('SpeechEnded is dropped while transcribing', () async {
      stt.gate = Completer<Transcript>();
      await c.start();
      await speak();
      await until(() => c.phase == LivePhase.transcribing);
      await speak();
      await settle();
      expect(stt.transcribeCalls, 1);
      stt.gate!.complete(const Transcript(text: 'q'));
      await until(() => vlm.out != null);
      expect(vlm.prompts, hasLength(1));
    });

    test('SpeechEnded is dropped while thinking', () async {
      frames.gate = Completer<void>();
      await c.start();
      await c.askText('q');
      expect(c.phase, LivePhase.thinking);
      await speak();
      await settle();
      expect(stt.transcribeCalls, 0);
      expect(c.phase, LivePhase.thinking);
    });

    test('SpeechEnded is dropped while answering', () async {
      await startAnswering();
      await speak();
      await settle();
      expect(stt.transcribeCalls, 1);
      expect(c.phase, LivePhase.answering);
    });

    test(
      'SpeechEnded is dropped while idle (before start, after stop)',
      () async {
        await speak();
        await settle();
        await c.start();
        await c.stop();
        await speak();
        await settle();
        expect(stt.transcribeCalls, 0);
        expect(c.phase, LivePhase.idle);
      },
    );

    test('whitespace transcript -> listening, no turn at all', () async {
      stt.result = const Transcript(text: ' \n\t ', languageCode: 'en');
      await c.start();
      await speak();
      await settle();
      expect(c.phase, LivePhase.listening);
      expect(c.messages, isEmpty);
      expect(frames.calls, 0);
      expect(vlm.prompts, isEmpty);
      expect(saved, isEmpty);
    });

    test('transcript text is trimmed', () async {
      stt.result = const Transcript(text: '  what  ', languageCode: 'en');
      await c.start();
      await speak();
      await until(() => vlm.out != null);
      expect(c.messages.single.text, 'what');
      expect(c.session!.title, 'what');
    });

    test('STT throw -> exact error, listening, nothing persisted', () async {
      stt.error = StateError('x');
      await c.start();
      await speak();
      await until(() => c.error != null);
      expect(c.error, "Didn't catch that — please try again.");
      expect(c.phase, LivePhase.listening);
      expect(c.messages, isEmpty);
      expect(vlm.prompts, isEmpty);
      // The next utterance works.
      stt.error = null;
      await speak();
      await until(() => vlm.out != null);
      expect(c.messages, hasLength(1));
    });

    test(
      'barge-in while thinking: stop+cancel, listening, no partial',
      () async {
        await c.start();
        await c.askText('q');
        await until(() => vlm.out != null);
        expect(c.phase, LivePhase.thinking);
        vad.events.add(const SpeechStarted());
        await until(() => vlm.cancelCalls == 1);
        expect(tts.stopCalls, 1);
        expect(c.phase, LivePhase.listening);
        await settle();
        expect(c.messages.map((m) => m.text), ['q']);
        expect(tts.spoken, isEmpty);
      },
    );

    test('barge-in while thinking before generate: turn abandoned', () async {
      frames.gate = Completer<void>();
      await c.start();
      await c.askText('q');
      vad.events.add(const SpeechStarted());
      await until(() => tts.stopCalls == 1);
      expect(c.phase, LivePhase.listening);
      frames.gate!.complete();
      await settle();
      expect(vlm.prompts, isEmpty);
      expect(c.phase, LivePhase.listening);
      expect(tts.spoken, isEmpty);
    });

    test('barge-in switches to listening immediately', () async {
      final gate = Completer<void>();
      tts.stopGateOnce = gate;
      await startAnswering();
      vad.events.add(const SpeechStarted());
      await until(() => tts.stopCalls == 1);
      // tts.stop has not returned yet; the phase must already be listening.
      expect(c.phase, LivePhase.listening);
      expect(c.partialReply, '');
      gate.complete();
      await until(() => vlm.cancelCalls == 1);
      await until(() => c.messages.length == 2);
      expect(c.phase, LivePhase.listening);
    });

    test('barge-in partial is persisted as "<partial> …"', () async {
      await startAnswering();
      vlm.out!.add('lo there');
      await until(() => c.partialReply == 'Hello there');
      vad.events.add(const SpeechStarted());
      await until(() => c.messages.length == 2);
      expect(c.messages.last.role, MessageRole.assistant);
      expect(c.messages.last.text, 'Hello there …');
      expect(await storedTexts(), ['what is this', 'Hello there …']);
    });

    test(
      'late deltas/completion of cancelled generation are ignored',
      () async {
        vlm.closeOnCancel = false;
        await startAnswering();
        final old = vlm.out!;
        vad.events.add(const SpeechStarted());
        await until(() => c.messages.length == 2);
        var notes = 0;
        c.addListener(() => notes++);
        old.add('late');
        old.add(' more');
        await old.close();
        await settle();
        expect(notes, 0);
        expect(c.phase, LivePhase.listening);
        expect(c.partialReply, '');
        expect(c.messages, hasLength(2));
        expect(await storedTexts(), hasLength(2));
        expect(tts.spoken, isEmpty);
      },
    );

    test('late deltas of a cancelled generation do not leak into the next '
        'turn', () async {
      vlm.closeOnCancel = false;
      await startAnswering();
      final old = vlm.out!;
      vad.events.add(const SpeechStarted());
      await until(() => c.messages.length == 2);
      await c.askText('next');
      await until(() => vlm.prompts.length == 2);
      old.add('LATE');
      await settle();
      expect(c.partialReply, '');
      vlm.out!.add('new');
      await until(() => c.partialReply == 'new');
      await old.close();
      await vlm.out!.close();
      await until(() => c.phase == LivePhase.listening);
      expect(c.messages.last.text, 'new');
      expect(tts.spoken, ['new']);
    });

    test('barge-in during speak: tts.stop + vlm.cancel, listening', () async {
      tts.speakGate = Completer<void>();
      await c.start();
      await c.askText('q');
      await until(() => vlm.out != null);
      vlm.out!.add('reply');
      await vlm.out!.close();
      await until(() => tts.speakCalls == 1);
      expect(c.phase, LivePhase.answering);
      vad.events.add(const SpeechStarted());
      await until(() => vlm.cancelCalls == 1);
      expect(tts.stopCalls, 1);
      expect(c.phase, LivePhase.listening);
      tts.speakGate!.complete();
      await settle();
      expect(c.phase, LivePhase.listening);
      expect(c.messages.map((m) => m.text), ['q', 'reply']);
    });

    test('SpeechStarted while transcribing is ignored', () async {
      stt.gate = Completer<Transcript>();
      await c.start();
      await speak();
      await until(() => c.phase == LivePhase.transcribing);
      vad.events.add(const SpeechStarted());
      await settle();
      expect(c.phase, LivePhase.transcribing);
      expect(tts.stopCalls, 0);
      expect(vlm.cancelCalls, 0);
    });

    test(
      'VAD stream error: mic unavailable, listening, askText works',
      () async {
        await c.start();
        vad.events.addError(StateError('mic'));
        await until(() => !c.micAvailable);
        expect(c.phase, LivePhase.listening);
        expect(c.error, isNotNull);
        await answer('typed', ['ok']);
        expect(c.messages.map((m) => m.text), ['typed', 'ok']);
      },
    );

    test('VAD process throws synchronously: same as stream error', () async {
      vad.processError = StateError('vad');
      await c.start();
      expect(c.micAvailable, isFalse);
      expect(c.phase, LivePhase.listening);
      expect(c.error, isNotNull);
      await answer('typed', ['ok']);
      expect(c.messages, hasLength(2));
    });

    test('mic start throws synchronously: same as stream error', () async {
      mic.startError = StateError('mic');
      await c.start();
      expect(c.micAvailable, isFalse);
      expect(c.phase, LivePhase.listening);
      await answer('typed', ['ok']);
      expect(c.messages, hasLength(2));
    });
  });

  group('turn', () {
    test(
      'frame is captured and sent; capture throw -> turn continues',
      () async {
        await c.start();
        await answer('a', ['1']);
        expect(frames.calls, 1);
        expect(saved.first, [9]);
        expect(vlm.prompts.last.last.images.single, [9]);

        frames.fail = true;
        await answer('b', ['2']);
        expect(frames.calls, 2);
        expect(vlm.prompts.last.last.images, isEmpty);
        expect(c.messages.map((m) => m.text), ['a', '1', 'b', '2']);
        expect(c.messages[2].imagePaths, isEmpty);
        expect(c.error, isNull);
      },
    );

    test('attachments consumed and saved after the frame, in order', () async {
      await c.start();
      c.addAttachment(Uint8List.fromList([7]));
      await until(() => c.pendingAttachments.length == 1);
      c.addAttachment(Uint8List.fromList([8]));
      await until(() => c.pendingAttachments.length == 2);
      await answer('look', ['ok']);
      expect(c.pendingAttachments, isEmpty);
      expect(saved, [
        [9],
        [7],
        [8],
      ]);
      expect(c.messages.first.imagePaths, [
        '/img/1.jpg',
        '/img/2.jpg',
        '/img/3.jpg',
      ]);
      final stored = await history.messagesFor(c.session!.id!);
      expect(stored.first.imagePaths, [
        '/img/1.jpg',
        '/img/2.jpg',
        '/img/3.jpg',
      ]);
      expect(stored.last.imagePaths, isEmpty);
      expect(vlm.prompts.single.last.images, [
        [9],
        [7],
        [8],
      ]);

      // Not re-sent on the next turn.
      await answer('again', ['ok']);
      expect(vlm.prompts.last.last.images, hasLength(1));
      expect(c.messages[2].imagePaths, ['/img/4.jpg']);
    });

    test('attachments without a frame are saved alone', () async {
      frames.fail = true;
      await c.start();
      c.addAttachment(Uint8List.fromList([7]));
      await until(() => c.pendingAttachments.length == 1);
      await answer('look', ['ok']);
      expect(saved, [
        [7],
      ]);
      expect(c.messages.first.imagePaths, ['/img/1.jpg']);
    });

    test('pending list is cleared as soon as the turn takes it', () async {
      final gate = Completer<String>();
      c.dispose();
      c = LiveSessionController(
        vlm: vlm,
        stt: stt,
        vad: vad,
        mic: mic,
        tts: tts,
        frames: frames,
        history: history,
        speakReplies: true,
        saveImage: (_) => gate.future,
      );
      await c.start();
      c.addAttachment(Uint8List.fromList([7]));
      await until(() => c.pendingAttachments.length == 1);
      await c.askText('q');
      await until(() => c.pendingAttachments.isEmpty);
      gate.complete('/x.jpg');
      await until(() => vlm.out != null);
    });

    test('title: exactly 40 chars keeps no ellipsis', () async {
      await c.start();
      await c.askText('a' * 40);
      await until(() => vlm.out != null);
      expect(c.session!.title, 'a' * 40);
    });

    test('title: 41 chars -> 40 + ellipsis, persisted', () async {
      await c.start();
      await c.askText('${'b' * 40}c');
      await until(() => vlm.out != null);
      expect(c.session!.title, '${'b' * 40}…');
      expect((await history.getSession(c.session!.id!))!.title, '${'b' * 40}…');
    });

    test('title is trimmed before truncation', () async {
      stt.result = Transcript(text: '   ${'y' * 45}   ');
      await c.start();
      await speak();
      await until(() => vlm.out != null);
      expect(c.session!.title, '${'y' * 40}…');
    });

    test('second user message does not change the title', () async {
      await c.start();
      await answer('first question', ['a']);
      await answer('second question', ['b']);
      expect(c.session!.title, 'first question');
      expect(
        (await history.getSession(c.session!.id!))!.title,
        'first question',
      );
    });

    test(
      'second message keeps the title even if the first turn failed',
      () async {
        await c.start();
        vlm.generateError = StateError('x');
        await c.askText('first');
        await until(() => c.error != null);
        vlm.generateError = null;
        await answer('second', ['b']);
        expect(c.session!.title, 'first');
      },
    );

    test('prompt history excludes the current user message', () async {
      final spy = SpyPromptBuilder();
      c.dispose();
      c = make(promptBuilder: spy);
      await c.start();
      await answer('first', ['one']);
      await answer('second', ['two']);
      expect(spy.calls, hasLength(2));
      expect(spy.calls[0].history, isEmpty);
      expect(spy.calls[0].userText, 'first');
      expect(spy.calls[1].history.map((m) => m.text), ['first', 'one']);
      expect(spy.calls[1].userText, 'second');
      // The VLM sees 'second' exactly once (the final turn).
      final turns = vlm.prompts.last;
      expect(turns.where((t) => t.text.contains('second')), hasLength(1));
      expect(turns.last.text, 'second');
      expect(turns.map((t) => t.role).toList(), [
        MessageRole.system,
        MessageRole.user,
        MessageRole.assistant,
        MessageRole.user,
      ]);
    });

    test('frame and attachments go to the builder', () async {
      final spy = SpyPromptBuilder();
      c.dispose();
      c = make(promptBuilder: spy);
      await c.start();
      c.addAttachment(Uint8List.fromList([5]));
      await until(() => c.pendingAttachments.length == 1);
      await answer('q', ['a']);
      expect(spy.calls.single.frame, [9]);
      expect(spy.calls.single.attachments, [
        [5],
      ]);
    });

    test('voice languageCode reaches the prompt and tts.speak', () async {
      final spy = SpyPromptBuilder();
      c.dispose();
      c = make(promptBuilder: spy);
      stt.result = const Transcript(text: 'yeh kya hai', languageCode: 'hi');
      await c.start();
      await speak();
      await until(() => vlm.out != null);
      vlm.out!.add('ek billi');
      await vlm.out!.close();
      await until(() => tts.spoken.isNotEmpty);
      expect(spy.calls.single.languageCode, 'hi');
      expect(vlm.prompts.single.first.text, contains('"hi"'));
      expect(tts.langs, ['hi']);
    });

    test('typed input -> languageCode null in prompt and speak', () async {
      final spy = SpyPromptBuilder();
      c.dispose();
      c = make(promptBuilder: spy);
      await c.start();
      await answer('hi', ['yo']);
      expect(spy.calls.single.languageCode, isNull);
      expect(tts.langs, [null]);
    });

    test(
      'speakReplies false -> speak never called, back to listening',
      () async {
        c.dispose();
        c = make(speak: false);
        await c.start();
        await answer('a', ['b']);
        await speak();
        await until(() => vlm.prompts.length == 2);
        vlm.out!.add('c');
        await vlm.out!.close();
        await until(() => c.messages.length == 4);
        await until(() => c.phase == LivePhase.listening);
        expect(tts.speakCalls, 0);
      },
    );

    test(
      'empty / whitespace output: no assistant message, error cleared',
      () async {
        await c.start();
        stt.error = StateError('x');
        await speak();
        await until(() => c.error != null);
        stt.error = null;

        await answer('q1', []);
        expect(c.messages.map((m) => m.role), [MessageRole.user]);
        expect(c.error, isNull);
        expect(c.phase, LivePhase.listening);
        expect(c.partialReply, '');

        await answer('q2', ['  ', '\n']);
        expect(c.messages.map((m) => m.role), [
          MessageRole.user,
          MessageRole.user,
        ]);
        expect(c.partialReply, '');
        expect(tts.speakCalls, 0);
        expect(await storedTexts(), ['q1', 'q2']);
      },
    );

    test('generate throwing synchronously -> error, no reply', () async {
      vlm.generateError = StateError('x');
      await c.start();
      await c.askText('q');
      await until(() => c.phase == LivePhase.listening);
      expect(c.error, 'Something went wrong answering. Try again.');
      expect(c.messages.map((m) => m.role), [MessageRole.user]);
      expect(c.partialReply, '');
      expect(tts.speakCalls, 0);
    });

    test('generate stream error mid-way -> error, partial dropped', () async {
      await c.start();
      await c.askText('q');
      await until(() => vlm.out != null);
      vlm.out!.add('half');
      await until(() => c.partialReply == 'half');
      vlm.out!.addError(StateError('x'));
      await until(() => c.phase == LivePhase.listening);
      expect(c.error, 'Something went wrong answering. Try again.');
      expect(c.partialReply, '');
      expect(await storedTexts(), ['q']);
      expect(tts.speakCalls, 0);
    });

    test('phase stays answering during speak, listening after', () async {
      tts.speakGate = Completer<void>();
      await c.start();
      await c.askText('q');
      await until(() => vlm.out != null);
      vlm.out!.add('r');
      await vlm.out!.close();
      await until(() => tts.speakCalls == 1);
      expect(c.phase, LivePhase.answering);
      expect(c.messages.last.text, 'r');
      await settle();
      expect(c.phase, LivePhase.answering);
      tts.speakGate!.complete();
      await until(() => c.phase == LivePhase.listening);
    });

    test('thinking until the first delta, then answering', () async {
      await c.start();
      await c.askText('q');
      await until(() => vlm.out != null);
      await settle();
      expect(c.phase, LivePhase.thinking);
      vlm.out!.add('x');
      await until(() => c.phase == LivePhase.answering);
    });

    test('partialReply accumulates deltas', () async {
      await c.start();
      await c.askText('q');
      await until(() => vlm.out != null);
      expect(c.partialReply, '');
      vlm.out!.add('a');
      await until(() => c.partialReply == 'a');
      vlm.out!.add('b ');
      await until(() => c.partialReply == 'ab ');
      vlm.out!.add('c');
      await until(() => c.partialReply == 'ab c');
      await vlm.out!.close();
      await until(() => c.phase == LivePhase.listening);
      expect(c.partialReply, '');
      expect(c.messages.last.text, 'ab c');
      expect(tts.spoken, ['ab c']);
    });
  });

  group('askText (edge)', () {
    test('false in starting, transcribing, thinking, answering', () async {
      vlm.loadGate = Completer<void>();
      final s = c.start();
      expect(c.phase, LivePhase.starting);
      expect(await c.askText('hi'), isFalse);
      vlm.loadGate!.complete();
      await s;

      stt.gate = Completer<Transcript>();
      await speak();
      await until(() => c.phase == LivePhase.transcribing);
      expect(await c.askText('hi'), isFalse);
      stt.gate!.complete(const Transcript(text: 'q'));
      await until(() => vlm.out != null);
      expect(c.phase, LivePhase.thinking);
      expect(await c.askText('hi'), isFalse);
      vlm.out!.add('x');
      await until(() => c.phase == LivePhase.answering);
      expect(await c.askText('hi'), isFalse);
      expect(vlm.prompts, hasLength(1));
    });

    test('false for empty and whitespace-only text', () async {
      await c.start();
      for (final t in ['', ' ', '\n', '\t \n ']) {
        expect(await c.askText(t), isFalse, reason: 'text "$t"');
      }
      expect(c.phase, LivePhase.listening);
      expect(frames.calls, 0);
    });

    test('true with trimmed text', () async {
      final spy = SpyPromptBuilder();
      c.dispose();
      c = make(promptBuilder: spy);
      await c.start();
      expect(await c.askText('  hello there \n'), isTrue);
      await until(() => vlm.out != null);
      expect(spy.calls.single.userText, 'hello there');
      expect(c.messages.single.text, 'hello there');
      expect(c.session!.title, 'hello there');
    });

    test('false after stop', () async {
      await c.start();
      await c.stop();
      expect(await c.askText('hi'), isFalse);
    });
  });

  group('attachments (edge)', () {
    test('ignored in idle: prepare is not even called', () async {
      var calls = 0;
      c.dispose();
      c = make(
        prepare: (b) async {
          calls++;
          return b;
        },
      );
      c.addAttachment(Uint8List.fromList([1]));
      await settle();
      expect(calls, 0);
      expect(c.pendingAttachments, isEmpty);
      expect(c.error, isNull);
    });

    test('cap of 4 counts images still being prepared', () async {
      final gates = <Completer<Uint8List>>[];
      c.dispose();
      c = make(
        prepare: (b) {
          final g = Completer<Uint8List>();
          gates.add(g);
          return g.future;
        },
      );
      await c.start();
      for (var i = 0; i < 4; i++) {
        c.addAttachment(Uint8List.fromList([i]));
      }
      expect(c.pendingAttachments, isEmpty);
      expect(c.error, isNull);
      c.addAttachment(Uint8List.fromList([4]));
      expect(c.error, 'Up to 4 images per question.');
      expect(gates, hasLength(4));
      for (final (i, g) in gates.indexed) {
        g.complete(Uint8List.fromList([i, 100]));
      }
      await until(() => c.pendingAttachments.length == 4);
      await settle();
      expect(c.pendingAttachments, hasLength(4));
      expect(c.pendingAttachments.first, [0, 100]);
    });

    test('cap frees up once the turn consumes the images', () async {
      await c.start();
      for (var i = 0; i < 4; i++) {
        c.addAttachment(Uint8List.fromList([i]));
      }
      await until(() => c.pendingAttachments.length == 4);
      await answer('q', ['a']);
      c.clearError();
      c.addAttachment(Uint8List.fromList([9]));
      await until(() => c.pendingAttachments.length == 1);
      expect(c.error, isNull);
    });

    test('prepareAttachment result is what gets queued and sent', () async {
      c.dispose();
      c = make(prepare: (b) async => Uint8List.fromList([...b, 42]));
      await c.start();
      c.addAttachment(Uint8List.fromList([1]));
      await until(() => c.pendingAttachments.length == 1);
      expect(c.pendingAttachments.single, [1, 42]);
      await answer('q', ['a']);
      expect(saved[1], [1, 42]);
    });

    test('prepare throw sets an error and frees the slot', () async {
      var fail = true;
      c.dispose();
      c = make(
        prepare: (b) async {
          if (fail) throw StateError('decode');
          return b;
        },
      );
      await c.start();
      c.addAttachment(Uint8List.fromList([1]));
      await until(() => c.error != null);
      expect(c.pendingAttachments, isEmpty);
      fail = false;
      c.clearError();
      for (var i = 0; i < 4; i++) {
        c.addAttachment(Uint8List.fromList([i]));
      }
      await until(() => c.pendingAttachments.length == 4);
      expect(c.error, isNull);
    });

    test('removeAttachment is bounds-safe and removes the right one', () async {
      await c.start();
      c.removeAttachment(0); // empty list
      for (var i = 0; i < 3; i++) {
        c.addAttachment(Uint8List.fromList([i]));
        await until(() => c.pendingAttachments.length == i + 1);
      }
      c.removeAttachment(-1);
      c.removeAttachment(3);
      c.removeAttachment(1 << 30);
      expect(c.pendingAttachments, hasLength(3));
      c.removeAttachment(1);
      expect(c.pendingAttachments, [
        [0],
        [2],
      ]);
      c.removeAttachment(1);
      c.removeAttachment(0);
      expect(c.pendingAttachments, isEmpty);
      c.removeAttachment(0);
    });

    test('pendingAttachments is unmodifiable', () async {
      await c.start();
      expect(
        () => c.pendingAttachments.add(Uint8List(1)),
        throwsUnsupportedError,
      );
    });

    test('attachment prepared after stop() is dropped', () async {
      final gate = Completer<Uint8List>();
      c.dispose();
      c = make(prepare: (_) => gate.future);
      await c.start();
      c.addAttachment(Uint8List.fromList([1]));
      await c.stop();
      gate.complete(Uint8List.fromList([1]));
      await settle();
      expect(c.pendingAttachments, isEmpty);
    });

    test('attachment prepared after stop() is dropped even if a new session '
        'started meanwhile', () async {
      final gate = Completer<Uint8List>();
      c.dispose();
      c = make(prepare: (_) => gate.future);
      await c.start();
      c.addAttachment(Uint8List.fromList([1]));
      await c.stop();
      await c.start();
      gate.complete(Uint8List.fromList([1]));
      await settle();
      expect(
        c.pendingAttachments,
        isEmpty,
        reason: 'image from the old session leaked into the new one',
      );
    });
  });

  group('stop (edge)', () {
    test('stop while idle is a harmless no-op', () async {
      await c.stop();
      expect(c.phase, LivePhase.idle);
      await c.start();
      await c.stop();
      await c.stop();
      expect(c.phase, LivePhase.idle);
    });

    test('from starting: idle, mic never started, no cancel', () async {
      vlm.loadGate = Completer<void>();
      final s = c.start();
      expect(c.phase, LivePhase.starting);
      await c.stop();
      expect(c.phase, LivePhase.idle);
      expect(mic.stopCalls, 1);
      expect(tts.stopCalls, 1);
      expect(vlm.cancelCalls, 0);
      vlm.loadGate!.complete();
      await s;
      await settle();
      expect(c.phase, LivePhase.idle);
      expect(mic.startCalls, 0);
      expect(vad.processCalls, 0);
    });

    test('from listening: mic+tts stopped, no cancel', () async {
      await c.start();
      await c.stop();
      expect(c.phase, LivePhase.idle);
      expect(mic.stopCalls, 1);
      expect(tts.stopCalls, 1);
      expect(vlm.cancelCalls, 0);
    });

    test('from transcribing: no cancel; late transcript ignored', () async {
      stt.gate = Completer<Transcript>();
      await c.start();
      await speak();
      await until(() => c.phase == LivePhase.transcribing);
      await c.stop();
      expect(c.phase, LivePhase.idle);
      expect([mic.stopCalls, tts.stopCalls, vlm.cancelCalls], [1, 1, 0]);
      stt.gate!.complete(const Transcript(text: 'late'));
      await settle();
      expect(c.phase, LivePhase.idle);
      expect(c.messages, isEmpty);
      expect(frames.calls, 0);
      expect(vlm.prompts, isEmpty);
    });

    test('from transcribing: late STT error is ignored', () async {
      stt.gate = Completer<Transcript>();
      await c.start();
      await speak();
      await until(() => c.phase == LivePhase.transcribing);
      await c.stop();
      stt.gate!.completeError(StateError('x'));
      await settle();
      expect(c.phase, LivePhase.idle);
      expect(c.error, isNull);
    });

    test('from thinking: cancel; turn never persists or speaks', () async {
      frames.gate = Completer<void>();
      await c.start();
      await c.askText('q');
      await c.stop();
      expect(c.phase, LivePhase.idle);
      expect([mic.stopCalls, tts.stopCalls, vlm.cancelCalls], [1, 1, 1]);
      frames.gate!.complete();
      await settle();
      expect(saved, isEmpty);
      expect(c.messages, isEmpty);
      expect(await storedTexts(), isEmpty);
      expect(vlm.prompts, isEmpty);
      expect(c.phase, LivePhase.idle);
    });

    test(
      'from answering (streaming): late deltas never persist or speak',
      () async {
        vlm.closeOnCancel = false;
        await startAnswering();
        final old = vlm.out!;
        await c.stop();
        expect([mic.stopCalls, tts.stopCalls, vlm.cancelCalls], [1, 1, 1]);
        expect(c.partialReply, '');
        old.add('more');
        await old.close();
        await settle();
        expect(c.phase, LivePhase.idle);
        expect(c.partialReply, '');
        expect(await storedTexts(), ['what is this']);
        expect(c.messages, hasLength(1));
        expect(tts.spoken, isEmpty);
      },
    );

    test('from answering (speaking): cancel, messages kept', () async {
      tts.speakGate = Completer<void>();
      await c.start();
      await c.askText('q');
      await until(() => vlm.out != null);
      vlm.out!.add('r');
      await vlm.out!.close();
      await until(() => tts.speakCalls == 1);
      await c.stop();
      expect(c.phase, LivePhase.idle);
      expect([mic.stopCalls, tts.stopCalls, vlm.cancelCalls], [1, 1, 1]);
      tts.speakGate!.complete();
      await settle();
      expect(c.phase, LivePhase.idle);
      expect(await storedTexts(), ['q', 'r']);
      expect(c.messages, hasLength(2));
    });

    test('a throwing tts.stop does not break stop', () async {
      final throwingTts = _ThrowingTts();
      final d = LiveSessionController(
        vlm: vlm,
        stt: stt,
        vad: vad,
        mic: mic,
        tts: throwingTts,
        frames: frames,
        history: history,
        speakReplies: true,
        saveImage: (_) async => '',
      );
      await d.start();
      await d.stop();
      expect(d.phase, LivePhase.idle);
      d.dispose();
    });

    test(
      'in-flight user-message write does not land in a new session',
      () async {
        final repo = GatedHistory(history);
        c.dispose();
        c = make(repo: repo);
        await c.start();
        repo.addGateOnce = Completer<void>();
        final gate = repo.addGateOnce!;
        await c.askText('old question');
        await until(() => saved.length == 1);
        await settle();
        await c.stop();
        await c.start();
        final newId = c.session!.id!;
        gate.complete();
        await settle();
        expect(
          c.messages,
          isEmpty,
          reason: 'message of the stopped turn appeared in the new session',
        );
        expect(await history.messagesFor(newId), isEmpty);
        expect(c.session!.title, 'New session');
        expect(vlm.prompts, isEmpty);
      },
    );

    test(
      'barge-in partial does not land in a session started after stop',
      () async {
        tts.stopGateOnce = Completer<void>();
        final gate = tts.stopGateOnce!;
        await startAnswering();
        vad.events.add(const SpeechStarted());
        await until(() => tts.stopCalls == 1);
        await c.stop();
        await c.start();
        final newId = c.session!.id!;
        gate.complete();
        await settle();
        expect(
          c.messages,
          isEmpty,
          reason: 'old partial reply was added to the new session',
        );
        expect(await history.messagesFor(newId), isEmpty);
      },
    );
  });

  group('dispose (edge)', () {
    test('never started: nothing disposed', () async {
      c.dispose();
      expect([vlm.disposed, stt.disposed, vad.disposed], [false, false, false]);
    });

    test('after a partial load failure disposes only what loaded', () async {
      stt.loadError = StateError('stt');
      await c.start();
      c.dispose();
      expect(vlm.disposed, isTrue);
      expect(stt.disposed, isFalse);
      expect(vad.disposed, isFalse);
    });

    test('preloaded vlm is not disposed; double dispose is safe', () async {
      vlm.loaded = true;
      await c.start();
      c.dispose();
      c.dispose();
      expect(vlm.disposed, isFalse);
      expect(stt.disposed, isTrue);
      expect(vad.disposed, isTrue);
    });

    test('each model disposed once', () async {
      await c.start();
      await c.stop();
      await c.start();
      c.dispose();
      c.dispose();
      expect(vlm.disposeCalls, 1);
    });

    test(
      'models whose load finishes after dispose are still released',
      () async {
        vlm.loadGate = Completer<void>();
        final s = c.start();
        c.dispose();
        vlm.loadGate!.complete();
        await s;
        await settle();
        expect(
          !vlm.loaded || vlm.disposed,
          isTrue,
          reason: 'vlm loaded by this controller after dispose was leaked',
        );
        expect(
          stt.loadCalls == 0 || stt.disposed,
          isTrue,
          reason: 'stt loaded after dispose was leaked',
        );
        expect(
          vad.loadCalls == 0 || vad.disposed,
          isTrue,
          reason: 'vad loaded after dispose was leaked',
        );
      },
    );

    test('no notifications after dispose during an in-flight turn', () async {
      var count = 0;
      c.addListener(() => count++);
      await startAnswering();
      final out = vlm.out!;
      c.dispose();
      final atDispose = count;
      out.add('late');
      await out.close();
      await settle();
      expect(count, atDispose);
      expect(await storedTexts(), ['what is this']);
      expect(tts.spoken, isEmpty);
    });

    test('dispose while thinking (frame pending) is safe', () async {
      var count = 0;
      c.addListener(() => count++);
      frames.gate = Completer<void>();
      await c.start();
      await c.askText('q');
      c.dispose();
      final atDispose = count;
      frames.gate!.complete();
      await settle();
      expect(count, atDispose);
      expect(saved, isEmpty);
    });

    test('dispose while speaking is safe', () async {
      var count = 0;
      c.addListener(() => count++);
      tts.speakGate = Completer<void>();
      await c.start();
      await c.askText('q');
      await until(() => vlm.out != null);
      vlm.out!.add('r');
      await vlm.out!.close();
      await until(() => tts.speakCalls == 1);
      c.dispose();
      final atDispose = count;
      tts.speakGate!.complete();
      await settle();
      expect(count, atDispose);
    });

    test('dispose while an attachment is preparing is safe', () async {
      final gate = Completer<Uint8List>();
      c.dispose();
      c = make(prepare: (_) => gate.future);
      var count = 0;
      c.addListener(() => count++);
      await c.start();
      c.addAttachment(Uint8List.fromList([1]));
      c.dispose();
      final atDispose = count;
      gate.complete(Uint8List.fromList([1]));
      await settle();
      expect(count, atDispose);
    });

    test('mic error after dispose does not notify', () async {
      var count = 0;
      c.addListener(() => count++);
      await c.start();
      c.dispose();
      final atDispose = count;
      vad.events.addError(StateError('late'));
      vad.events.add(SpeechEnded(Float32List(1)));
      await settle();
      expect(count, atDispose);
      expect(stt.transcribeCalls, 0);
    });
  });

  group('concurrency', () {
    test('rapid SpeechEnded events start exactly one turn', () async {
      await c.start();
      for (var i = 0; i < 5; i++) {
        vad.events.add(SpeechEnded(Float32List(10)));
      }
      await until(() => vlm.out != null);
      await settle();
      expect(stt.transcribeCalls, 1);
      expect(vlm.prompts, hasLength(1));
      expect(c.messages, hasLength(1));
    });

    test(
      'start/stop/start quickly: each model loaded once, one listener',
      () async {
        final first = c.start();
        await c.stop();
        await c.start();
        await first;
        await settle();
        expect(c.phase, LivePhase.listening);
        expect(vlm.loadCalls, 1, reason: 'vlm reloaded');
        expect(stt.loadCalls, 1, reason: 'stt reloaded');
        expect(vad.loadCalls, 1, reason: 'vad reloaded');
        expect(vad.processCalls, 1);
        await speak();
        await until(() => vlm.out != null);
        await settle();
        expect(stt.transcribeCalls, 1);
      },
    );

    test(
      'start/stop/start while the vlm is still loading: no second load',
      () async {
        vlm.loadGate = Completer<void>();
        final first = c.start();
        await c.stop();
        final second = c.start();
        vlm.loadGate!.complete();
        await first;
        await second;
        expect(c.phase, LivePhase.listening);
        expect(
          vlm.loadCalls,
          1,
          reason: 'vlm.load called again while the first load was in flight',
        );
      },
    );

    test('two barge-ins in a row act once', () async {
      await startAnswering();
      vad.events.add(const SpeechStarted());
      vad.events.add(const SpeechStarted());
      await until(() => c.messages.length == 2);
      await settle();
      expect(tts.stopCalls, 1);
      expect(vlm.cancelCalls, 1);
      expect(c.messages.map((m) => m.text), ['what is this', 'Hel …']);
      expect(c.phase, LivePhase.listening);
    });

    test('barge-in, new question, barge-in again', () async {
      await startAnswering();
      vad.events.add(const SpeechStarted());
      await until(() => c.messages.length == 2);
      stt.result = const Transcript(text: 'and this', languageCode: 'en');
      await speak();
      await until(() => vlm.prompts.length == 2);
      vlm.out!.add('Wor');
      await until(() => c.phase == LivePhase.answering);
      vad.events.add(const SpeechStarted());
      await until(() => c.messages.length == 4);
      expect(c.messages.map((m) => m.text), [
        'what is this',
        'Hel …',
        'and this',
        'Wor …',
      ]);
      expect(await storedTexts(), [
        'what is this',
        'Hel …',
        'and this',
        'Wor …',
      ]);
      expect(tts.stopCalls, 2);
      expect(vlm.cancelCalls, 2);
      expect(c.phase, LivePhase.listening);
    });
  });
}

class _ThrowingTts implements TextToSpeech {
  @override
  Future<void> speak(String text, {String? languageCode}) async {}

  @override
  Future<void> stop() async => throw StateError('tts');
}
