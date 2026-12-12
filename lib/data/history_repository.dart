import 'dart:convert';

import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import '../domain/models.dart';

/// Persists sessions and their messages in a local SQLite database.
///
/// Image files referenced by messages are not managed here; callers delete
/// them from disk.
class HistoryRepository {
  HistoryRepository._(this._db);

  final Database _db;

  /// Opens (creating if needed) the history database.
  ///
  /// [path] defaults to `vision_live.db` in the platform databases directory.
  /// Tests pass [inMemoryDatabasePath] and a ffi [factory].
  static Future<HistoryRepository> open({
    String? path,
    DatabaseFactory? factory,
  }) async {
    final dbFactory = factory ?? databaseFactory;
    final dbPath =
        path ?? join(await dbFactory.getDatabasesPath(), 'vision_live.db');
    final db = await dbFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          await db.execute('''
CREATE TABLE sessions(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  title TEXT NOT NULL,
  started_at INTEGER NOT NULL,
  place_name TEXT
)''');
          await db.execute('''
CREATE TABLE messages(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id INTEGER NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  role TEXT NOT NULL,
  text TEXT NOT NULL,
  image_paths TEXT NOT NULL,
  created_at INTEGER NOT NULL
)''');
          await db.execute(
            'CREATE INDEX idx_messages_session ON messages(session_id)',
          );
        },
      ),
    );
    return HistoryRepository._(db);
  }

  /// Inserts [s] and returns it with its generated id.
  Future<Session> createSession(Session s) async {
    final id = await _db.insert('sessions', {
      'title': s.title,
      'started_at': s.startedAt.toUtc().millisecondsSinceEpoch,
      'place_name': s.placeName,
    });
    return s.copyWith(id: id);
  }

  /// Updates the title and place name of the session with [Session.id].
  Future<void> updateSession(Session s) => _db.update(
    'sessions',
    {'title': s.title, 'place_name': s.placeName},
    where: 'id = ?',
    whereArgs: [s.id],
  );

  /// All sessions, newest first.
  Future<List<Session>> listSessions() async {
    final rows = await _db.query(
      'sessions',
      orderBy: 'started_at DESC, id DESC',
    );
    return rows.map(_sessionFrom).toList();
  }

  /// The session with [id], or null if it does not exist.
  Future<Session?> getSession(int id) async {
    final rows = await _db.query('sessions', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : _sessionFrom(rows.first);
  }

  /// Inserts [m] and returns it with its generated id.
  Future<ChatMessage> addMessage(ChatMessage m) async {
    final id = await _db.insert('messages', {
      'session_id': m.sessionId,
      'role': m.role.name,
      'text': m.text,
      'image_paths': jsonEncode(m.imagePaths),
      'created_at': m.createdAt.toUtc().millisecondsSinceEpoch,
    });
    return ChatMessage(
      id: id,
      sessionId: m.sessionId,
      role: m.role,
      text: m.text,
      imagePaths: m.imagePaths,
      createdAt: m.createdAt,
    );
  }

  /// Messages of [sessionId] in chronological order.
  Future<List<ChatMessage>> messagesFor(int sessionId) async {
    final rows = await _db.query(
      'messages',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map(_messageFrom).toList();
  }

  /// Deletes a session and (by cascade) its messages.
  Future<void> deleteSession(int id) =>
      _db.delete('sessions', where: 'id = ?', whereArgs: [id]);

  /// Closes the database.
  Future<void> close() => _db.close();

  static Session _sessionFrom(Map<String, Object?> r) => Session(
    id: r['id'] as int,
    title: r['title'] as String,
    startedAt: DateTime.fromMillisecondsSinceEpoch(
      r['started_at'] as int,
      isUtc: true,
    ),
    placeName: r['place_name'] as String?,
  );

  static ChatMessage _messageFrom(Map<String, Object?> r) => ChatMessage(
    id: r['id'] as int,
    sessionId: r['session_id'] as int,
    role: MessageRole.values.byName(r['role'] as String),
    text: r['text'] as String,
    imagePaths: (jsonDecode(r['image_paths'] as String) as List).cast<String>(),
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      r['created_at'] as int,
      isUtc: true,
    ),
  );
}
