import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vision_live/data/history_repository.dart';
import 'package:vision_live/domain/models.dart';

void main() {
  sqfliteFfiInit();

  late HistoryRepository repo;

  Future<HistoryRepository> openFresh() async {
    // In-memory databases can be shared by sqflite's single-instance cache;
    // delete first so every test starts from an empty schema.
    await databaseFactoryFfi.deleteDatabase(inMemoryDatabasePath);
    return HistoryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
  }

  setUp(() async {
    repo = await openFresh();
  });

  tearDown(() async {
    await repo.close();
    await databaseFactoryFfi.deleteDatabase(inMemoryDatabasePath);
  });

  Future<Session> newSession({
    String title = 'S',
    DateTime? startedAt,
    String? placeName,
  }) => repo.createSession(
    Session(
      title: title,
      startedAt: startedAt ?? DateTime.utc(2026, 1, 1),
      placeName: placeName,
    ),
  );

  Future<ChatMessage> addMsg(
    int sessionId, {
    String text = 'hi',
    MessageRole role = MessageRole.user,
    List<String> imagePaths = const [],
    DateTime? createdAt,
  }) => repo.addMessage(
    ChatMessage(
      sessionId: sessionId,
      role: role,
      text: text,
      imagePaths: imagePaths,
      createdAt: createdAt ?? DateTime.utc(2026, 1, 1),
    ),
  );

  group('fresh database per test', () {
    test('first test writes a session', () async {
      await newSession(title: 'leak?');
      expect(await repo.listSessions(), hasLength(1));
    });

    test('second test sees an empty database', () async {
      expect(await repo.listSessions(), isEmpty);
    });
  });

  group('sessions', () {
    test('createSession assigns distinct ids and round-trips fields', () async {
      final a = await newSession(title: 'A', placeName: 'Pune, India');
      final b = await newSession(title: 'B');
      expect(a.id, isNotNull);
      expect(b.id, isNotNull);
      expect(a.id, isNot(b.id));

      final gotA = (await repo.getSession(a.id!))!;
      expect(gotA.id, a.id);
      expect(gotA.title, 'A');
      expect(gotA.placeName, 'Pune, India');
      expect(gotA.startedAt, DateTime.utc(2026, 1, 1));

      final gotB = (await repo.getSession(b.id!))!;
      expect(gotB.placeName, isNull);
    });

    test(
      'createSession keeps the input fields on the returned value',
      () async {
        final s = await newSession(title: 'T', placeName: 'P');
        expect(s.title, 'T');
        expect(s.placeName, 'P');
        expect(s.startedAt, DateTime.utc(2026, 1, 1));
      },
    );

    test('unicode, emoji, quotes and newlines in title and place', () async {
      const title = 'Café ☕ «test» 日本語 🧑‍🚀\nline two\t"q" \'s\'';
      const place = "Zürich, O'Brien \"Platz\", 🇨🇭";
      final s = await newSession(title: title, placeName: place);
      final got = (await repo.getSession(s.id!))!;
      expect(got.title, title);
      expect(got.placeName, place);
    });

    test('empty title and empty placeName are kept (not null)', () async {
      final s = await newSession(title: '', placeName: '');
      final got = (await repo.getSession(s.id!))!;
      expect(got.title, '');
      expect(got.placeName, '');
    });

    test('getSession on a missing id returns null', () async {
      expect(await repo.getSession(1), isNull);
      expect(await repo.getSession(-1), isNull);
      final s = await newSession();
      expect(await repo.getSession(s.id! + 1000), isNull);
    });

    test('listSessions is empty on a new database', () async {
      expect(await repo.listSessions(), isEmpty);
    });

    test('listSessions is newest first regardless of insert order', () async {
      await newSession(title: 'mid', startedAt: DateTime.utc(2026, 5, 1));
      await newSession(title: 'old', startedAt: DateTime.utc(2025, 1, 1));
      await newSession(title: 'new', startedAt: DateTime.utc(2026, 12, 1));
      await newSession(
        title: 'old+1ms',
        startedAt: DateTime.utc(2025, 1, 1, 0, 0, 0, 1),
      );
      final titles = (await repo.listSessions()).map((s) => s.title).toList();
      expect(titles, ['new', 'mid', 'old+1ms', 'old']);
    });

    test('listSessions with equal startedAt is deterministic', () async {
      final t = DateTime.utc(2026, 3, 3);
      final a = await newSession(title: 'a', startedAt: t);
      final b = await newSession(title: 'b', startedAt: t);
      final list = await repo.listSessions();
      expect(list.map((s) => s.id), [b.id, a.id]);
    });

    test('listSessions compares instants, not local wall clock', () async {
      // 10:00 at +05:30 is earlier than 06:00 UTC.
      final earlier = DateTime.utc(2026, 1, 1, 4, 30);
      final later = DateTime.utc(2026, 1, 1, 6);
      await newSession(title: 'later', startedAt: later);
      await newSession(title: 'earlier', startedAt: earlier.toLocal());
      final titles = (await repo.listSessions()).map((s) => s.title).toList();
      expect(titles, ['later', 'earlier']);
    });

    test('startedAt survives at millisecond precision', () async {
      final t = DateTime.utc(2026, 7, 8, 9, 10, 11, 123, 456);
      final s = await newSession(startedAt: t);
      final got = (await repo.getSession(s.id!))!;
      expect(got.startedAt.millisecondsSinceEpoch, t.millisecondsSinceEpoch);
      expect(got.startedAt.millisecond, 123);
      // Sub-millisecond precision is not stored.
      expect(got.startedAt.microsecond, 0);
    });

    test('a local startedAt is the same instant after round-trip', () async {
      final local = DateTime(2026, 2, 3, 4, 5, 6, 789);
      final s = await newSession(startedAt: local);
      final got = (await repo.getSession(s.id!))!;
      expect(got.startedAt.isAtSameMomentAs(local), isTrue);
    });

    test('updateSession changes title and placeName', () async {
      final s = await newSession(title: 'old', placeName: 'A');
      await repo.updateSession(s.copyWith(title: 'new', placeName: 'B'));
      final got = (await repo.getSession(s.id!))!;
      expect(got.title, 'new');
      expect(got.placeName, 'B');
      expect(got.startedAt, s.startedAt);
    });

    test('updateSession sets a placeName that was null', () async {
      final s = await newSession(title: 't');
      await repo.updateSession(s.copyWith(placeName: 'Delhi'));
      expect((await repo.getSession(s.id!))!.placeName, 'Delhi');
    });

    test('updateSession can clear placeName back to null', () async {
      final s = await newSession(title: 't', placeName: 'Delhi');
      await repo.updateSession(
        Session(id: s.id, title: 't', startedAt: s.startedAt),
      );
      expect((await repo.getSession(s.id!))!.placeName, isNull);
    });

    test('updateSession does not change startedAt', () async {
      final s = await newSession(startedAt: DateTime.utc(2020));
      await repo.updateSession(
        Session(id: s.id, title: 'x', startedAt: DateTime.utc(2030)),
      );
      expect((await repo.getSession(s.id!))!.startedAt, DateTime.utc(2020));
    });

    test('updateSession only touches the targeted session', () async {
      final a = await newSession(title: 'a', placeName: 'pa');
      final b = await newSession(title: 'b', placeName: 'pb');
      await repo.updateSession(a.copyWith(title: 'a2', placeName: 'pa2'));
      final gotB = (await repo.getSession(b.id!))!;
      expect(gotB.title, 'b');
      expect(gotB.placeName, 'pb');
    });

    test('updateSession on a missing id is a no-op', () async {
      final s = await newSession(title: 'keep');
      await repo.updateSession(
        Session(id: s.id! + 99, title: 'ghost', startedAt: DateTime.utc(2026)),
      );
      final list = await repo.listSessions();
      expect(list.single.title, 'keep');
    });
  });

  group('messages', () {
    test('round-trips all fields and roles', () async {
      final s = await newSession();
      for (final role in MessageRole.values) {
        await addMsg(s.id!, role: role, text: role.name);
      }
      final msgs = await repo.messagesFor(s.id!);
      expect(msgs.map((m) => m.role), MessageRole.values);
      expect(msgs.map((m) => m.text), MessageRole.values.map((r) => r.name));
      for (final m in msgs) {
        expect(m.id, isNotNull);
        expect(m.sessionId, s.id);
      }
    });

    test('addMessage returns the message with a new id', () async {
      final s = await newSession();
      final m1 = await addMsg(s.id!, text: 'x', imagePaths: const ['p']);
      final m2 = await addMsg(s.id!);
      expect(m1.id, isNotNull);
      expect(m2.id, isNot(m1.id));
      expect(m1.text, 'x');
      expect(m1.imagePaths, ['p']);
      expect(m1.sessionId, s.id);
      expect(m1.role, MessageRole.user);
      final stored = await repo.messagesFor(s.id!);
      expect(stored.first.id, m1.id);
    });

    test('unicode, emoji and multiline text round-trip', () async {
      final s = await newSession();
      const text =
          'Hello 👋🏽 नमस्ते 你好 مرحبا\n'
          'second line\r\nthird\ttab\n\n'
          '"double" \'single\' `back` \\ backslash 🧑‍🤝‍🧑 end';
      await addMsg(s.id!, text: text);
      expect((await repo.messagesFor(s.id!)).single.text, text);
    });

    test('empty text round-trips', () async {
      final s = await newSession();
      await addMsg(s.id!, text: '');
      expect((await repo.messagesFor(s.id!)).single.text, '');
    });

    test('very long text round-trips', () async {
      final s = await newSession();
      final text = 'ab🙂' * 20000;
      await addMsg(s.id!, text: text);
      expect((await repo.messagesFor(s.id!)).single.text, text);
    });

    test('empty image path list round-trips', () async {
      final s = await newSession();
      await addMsg(s.id!, imagePaths: const []);
      expect((await repo.messagesFor(s.id!)).single.imagePaths, isEmpty);
    });

    test('many image paths round-trip in order', () async {
      final s = await newSession();
      final paths = [for (var i = 0; i < 200; i++) '/data/img_$i.jpg'];
      await addMsg(s.id!, imagePaths: paths);
      expect((await repo.messagesFor(s.id!)).single.imagePaths, paths);
    });

    test('image paths with quotes, commas, brackets and unicode', () async {
      final s = await newSession();
      const paths = [
        '/a/b,c.jpg',
        '/a/"quoted".png',
        "/a/it's.jpg",
        '/a/[x],[y].jpg',
        r'C:\Users\me\pic 1.jpg',
        '/a/ünï 📷.jpg',
        '',
        '/a/new\nline.jpg',
        '/a/b,c.jpg',
      ];
      await addMsg(s.id!, imagePaths: paths);
      expect((await repo.messagesFor(s.id!)).single.imagePaths, paths);
    });

    test('messagesFor an unknown session returns an empty list', () async {
      expect(await repo.messagesFor(12345), isEmpty);
      final s = await newSession();
      expect(await repo.messagesFor(s.id!), isEmpty);
    });

    test('messagesFor orders by createdAt ascending', () async {
      final s = await newSession();
      await addMsg(s.id!, text: 'c', createdAt: DateTime.utc(2026, 1, 3));
      await addMsg(s.id!, text: 'a', createdAt: DateTime.utc(2026, 1, 1));
      await addMsg(s.id!, text: 'b', createdAt: DateTime.utc(2026, 1, 2));
      await addMsg(
        s.id!,
        text: 'a+1ms',
        createdAt: DateTime.utc(2026, 1, 1, 0, 0, 0, 1),
      );
      final texts = (await repo.messagesFor(s.id!)).map((m) => m.text);
      expect(texts, ['a', 'a+1ms', 'b', 'c']);
    });

    test('messagesFor breaks createdAt ties by id (insert order)', () async {
      final s = await newSession();
      final t = DateTime.utc(2026, 6, 6, 6, 6, 6, 6);
      await addMsg(
        s.id!,
        text: 'later',
        createdAt: t.add(const Duration(milliseconds: 1)),
      );
      final ids = <int>[];
      for (var i = 0; i < 5; i++) {
        ids.add((await addMsg(s.id!, text: 'tie$i', createdAt: t)).id!);
      }
      final msgs = await repo.messagesFor(s.id!);
      expect(msgs.map((m) => m.text), [
        'tie0',
        'tie1',
        'tie2',
        'tie3',
        'tie4',
        'later',
      ]);
      expect(msgs.take(5).map((m) => m.id), ids);
    });

    test('messagesFor only returns messages of that session', () async {
      final a = await newSession(title: 'a');
      final b = await newSession(title: 'b');
      await addMsg(a.id!, text: 'a1');
      await addMsg(b.id!, text: 'b1');
      await addMsg(a.id!, text: 'a2');
      expect((await repo.messagesFor(a.id!)).map((m) => m.text), ['a1', 'a2']);
      expect((await repo.messagesFor(b.id!)).map((m) => m.text), ['b1']);
    });

    test('createdAt survives at millisecond precision', () async {
      final s = await newSession();
      final t = DateTime.utc(2026, 11, 30, 23, 59, 59, 999, 999);
      await addMsg(s.id!, createdAt: t);
      final got = (await repo.messagesFor(s.id!)).single.createdAt;
      expect(got.millisecondsSinceEpoch, t.millisecondsSinceEpoch);
      expect(got, DateTime.utc(2026, 11, 30, 23, 59, 59, 999));
    });

    test('local createdAt is the same instant after round-trip', () async {
      final s = await newSession();
      final t = DateTime(2026, 4, 5, 6, 7, 8, 9);
      await addMsg(s.id!, createdAt: t);
      final got = (await repo.messagesFor(s.id!)).single.createdAt;
      expect(got.isAtSameMomentAs(t), isTrue);
    });

    test('pre-epoch createdAt round-trips', () async {
      final s = await newSession();
      final t = DateTime.utc(1969, 12, 31, 23, 59, 59, 500);
      await addMsg(s.id!, createdAt: t);
      expect((await repo.messagesFor(s.id!)).single.createdAt, t);
    });

    test('adding a message to a missing session is rejected', () async {
      // Foreign keys are enabled, so an orphan message cannot be stored.
      await expectLater(addMsg(999), throwsA(isA<DatabaseException>()));
      expect(await repo.messagesFor(999), isEmpty);
    });
  });

  group('deleteSession', () {
    test('cascades to its messages', () async {
      final s = await newSession();
      await addMsg(s.id!, text: '1');
      await addMsg(s.id!, text: '2', role: MessageRole.assistant);
      await repo.deleteSession(s.id!);
      expect(await repo.getSession(s.id!), isNull);
      expect(await repo.messagesFor(s.id!), isEmpty);
      expect(await repo.listSessions(), isEmpty);
    });

    test('leaves other sessions and their messages untouched', () async {
      final a = await newSession(title: 'a', placeName: 'pa');
      final b = await newSession(title: 'b', startedAt: DateTime.utc(2027));
      final c = await newSession(title: 'c', startedAt: DateTime.utc(2025));
      await addMsg(a.id!, text: 'a1');
      await addMsg(b.id!, text: 'b1', imagePaths: const ['x.jpg']);
      await addMsg(b.id!, text: 'b2');
      await addMsg(c.id!, text: 'c1');

      await repo.deleteSession(a.id!);

      expect((await repo.listSessions()).map((s) => s.title), ['b', 'c']);
      final bm = await repo.messagesFor(b.id!);
      expect(bm.map((m) => m.text), ['b1', 'b2']);
      expect(bm.first.imagePaths, ['x.jpg']);
      expect((await repo.messagesFor(c.id!)).map((m) => m.text), ['c1']);
      expect(await repo.messagesFor(a.id!), isEmpty);
    });

    test('deleting a missing id is a no-op', () async {
      final s = await newSession();
      await addMsg(s.id!);
      await repo.deleteSession(s.id! + 50);
      expect(await repo.listSessions(), hasLength(1));
      expect(await repo.messagesFor(s.id!), hasLength(1));
    });

    test('deleting twice is harmless', () async {
      final s = await newSession();
      await repo.deleteSession(s.id!);
      await repo.deleteSession(s.id!);
      expect(await repo.listSessions(), isEmpty);
    });

    test('ids are not reused after delete', () async {
      final a = await newSession();
      await repo.deleteSession(a.id!);
      final b = await newSession();
      expect(b.id, isNot(a.id));
      expect(await repo.messagesFor(b.id!), isEmpty);
    });
  });

  test('data persists across close and reopen of a file database', () async {
    final dir = await databaseFactoryFfi.getDatabasesPath();
    final path =
        '$dir/history_repo_test_${DateTime.now().microsecondsSinceEpoch}.db';
    try {
      final r1 = await HistoryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      final s = await r1.createSession(
        Session(
          title: 'persist',
          startedAt: DateTime.utc(2026),
          placeName: 'P',
        ),
      );
      await r1.addMessage(
        ChatMessage(
          sessionId: s.id!,
          role: MessageRole.assistant,
          text: 'kept',
          imagePaths: const ['a,b.jpg'],
          createdAt: DateTime.utc(2026),
        ),
      );
      await r1.close();

      final r2 = await HistoryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      final got = (await r2.getSession(s.id!))!;
      expect(got.title, 'persist');
      expect(got.placeName, 'P');
      final msg = (await r2.messagesFor(s.id!)).single;
      expect(msg.text, 'kept');
      expect(msg.role, MessageRole.assistant);
      expect(msg.imagePaths, ['a,b.jpg']);
      // Cascade still works after reopen (foreign keys enabled on configure).
      await r2.deleteSession(s.id!);
      expect(await r2.messagesFor(s.id!), isEmpty);
      await r2.close();
    } finally {
      await databaseFactoryFfi.deleteDatabase(path);
    }
  });
}
