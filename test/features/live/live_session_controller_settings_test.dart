import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vision_live/data/history_repository.dart';
import 'package:vision_live/features/live/live_session_controller.dart';

import 'fakes.dart';

void main() {
  sqfliteFfiInit();

  late HistoryRepository history;
  late FakeVlm vlm;
  late FakeTts tts;
  late LiveSessionController c;

  Future<void> until(bool Function() cond) async {
    for (var i = 0; i < 500 && !cond(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(cond(), isTrue, reason: 'condition not reached');
  }

  setUp(() async {
    history = await HistoryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    vlm = FakeVlm();
    tts = FakeTts();
    c = LiveSessionController(
      vlm: vlm,
      stt: FakeStt(),
      vad: FakeVad(),
      mic: FakeMic(),
      tts: tts,
      frames: FakeFrames(),
      history: history,
      speakReplies: true,
      saveImage: (_) async => '/img.jpg',
    );
  });

  tearDown(() async {
    c.dispose();
    await history.close();
  });

  /// Runs a turn until the reply is being spoken (tts.speak is pending).
  Future<void> speaking() async {
    tts.speakGate = Completer<void>();
    await c.start();
    await c.askText('hi');
    await until(() => vlm.out != null);
    vlm.out!.add('Hello');
    await vlm.out!.close();
    await until(() => tts.speakCalls == 1);
  }

  test('turning speakReplies off while speaking stops tts', () async {
    await speaking();
    expect(c.phase, LivePhase.answering);
    c.speakReplies = false;
    expect(tts.stopCalls, 1);
    tts.speakGate!.complete();
    await until(() => c.phase == LivePhase.listening);
  });

  test('turning it off while listening does not call tts.stop', () async {
    await c.start();
    c.speakReplies = false;
    expect(tts.stopCalls, 0);
  });

  test('new value applies to the next reply', () async {
    await c.start();
    c.speakReplies = false;
    await c.askText('hi');
    await until(() => vlm.out != null);
    vlm.out!.add('Hello');
    await vlm.out!.close();
    await until(() => c.phase == LivePhase.listening);
    expect(tts.spoken, isEmpty);

    c.speakReplies = true;
    await c.askText('again');
    await until(() => vlm.prompts.length == 2);
    vlm.out!.add('Yo');
    await vlm.out!.close();
    await until(() => tts.spoken.length == 1);
  });
}
