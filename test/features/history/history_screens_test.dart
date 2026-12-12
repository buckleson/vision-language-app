import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vision_live/data/history_repository.dart';
import 'package:vision_live/domain/models.dart';
import 'package:vision_live/features/history/date_format.dart';
import 'package:vision_live/features/history/history_screen.dart';
import 'package:vision_live/features/history/session_detail_screen.dart';

void main() {
  sqfliteFfiInit();
  late HistoryRepository repo;

  setUp(() async {
    await databaseFactoryFfiNoIsolate.deleteDatabase(inMemoryDatabasePath);
    repo = await HistoryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
  });
  tearDown(() => repo.close());

  test('formatDateTime', () {
    expect(formatDateTime(DateTime(2026, 12, 5, 9, 7)), '5 Dec 2026, 09:07');
  });

  testWidgets('empty state', (tester) async {
    await tester.runAsync(() async {});
    await tester.pumpWidget(MaterialApp(home: HistoryScreen(history: repo)));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.text('No sessions yet'), findsOneWidget);
  });

  testWidgets('lists newest first, deletes with confirmation, opens detail', (
    tester,
  ) async {
    late Session old, recent;
    await tester.runAsync(() async {
      old = await repo.createSession(
        Session(title: 'Old one', startedAt: DateTime(2026, 1, 1, 8)),
      );
      recent = await repo.createSession(
        Session(
          title: 'Recent one',
          startedAt: DateTime(2026, 2, 1, 8),
          placeName: 'Pune, India',
        ),
      );
      await repo.addMessage(
        ChatMessage(
          sessionId: recent.id!,
          role: MessageRole.user,
          text: 'What is this?',
          imagePaths: const ['/nonexistent/x.jpg'],
          createdAt: DateTime(2026, 2, 1, 8, 1),
        ),
      );
      await repo.addMessage(
        ChatMessage(
          sessionId: recent.id!,
          role: MessageRole.assistant,
          text: 'A cat.',
          createdAt: DateTime(2026, 2, 1, 8, 2),
        ),
      );
    });
    await tester.pumpWidget(MaterialApp(home: HistoryScreen(history: repo)));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();

    final recentY = tester.getTopLeft(find.text('Recent one')).dy;
    final oldY = tester.getTopLeft(find.text('Old one')).dy;
    expect(recentY, lessThan(oldY));
    expect(find.textContaining('Pune, India'), findsOneWidget);

    // Open detail.
    await tester.tap(find.text('Recent one'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(find.text('What is this?'), findsOneWidget);
    expect(find.text('A cat.'), findsOneWidget);
    expect(find.byIcon(Icons.broken_image), findsOneWidget);
    final user = tester.getTopRight(find.text('What is this?')).dx;
    final asst = tester.getTopLeft(find.text('A cat.')).dx;
    expect(user, greaterThan(asst));
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Long-press delete: cancel then confirm.
    await tester.longPress(find.text('Old one'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Old one'), findsOneWidget);

    await tester.longPress(find.text('Old one'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('Old one'), findsNothing);
    final left = await tester.runAsync(repo.listSessions);
    expect(left!.map((s) => s.id), [recent.id]);
    expect(old.id, isNot(recent.id));
  });

  testWidgets('detail screen can be built directly', (tester) async {
    late Session s;
    await tester.runAsync(() async {
      s = await repo.createSession(
        Session(title: 'Direct', startedAt: DateTime(2026, 3, 1)),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SessionDetailScreen(history: repo, sessionId: s.id!),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.text('Direct'), findsOneWidget);
    expect(find.text('No messages in this session.'), findsOneWidget);
  });
}
