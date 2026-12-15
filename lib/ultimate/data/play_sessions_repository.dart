import 'game_ref.dart';
import 'play_session.dart';
import 'ultimate_database.dart';

/// Session history. Recording starts with this build: nothing is invented
/// for the playtime RewindBox accumulated before it.
class PlaySessionsRepository {
  PlaySessionsRepository._();

  static Future<String> start({
    required GameRef ref,
    required String title,
    required SessionConfidence confidence,
    required DateTime at,
  }) async {
    final id = UltimateDatabase.newId('s');
    (await UltimateDatabase.open()).execute(
      'INSERT INTO play_sessions (id, system_folder, filename, title, kind, '
      'started_at, seconds, confidence, is_open) '
      'VALUES (?, ?, ?, ?, ?, ?, 0, ?, 1)',
      [
        id,
        ref.system,
        ref.filename,
        title,
        ref.kind.value,
        at.millisecondsSinceEpoch,
        confidence.value,
      ],
    );
    return id;
  }

  /// Keeps an open session current, so a crash loses at most one interval.
  static Future<void> update(String id, int seconds, DateTime at) async {
    (await UltimateDatabase.open()).execute(
      'UPDATE play_sessions SET seconds = ?, ended_at = ? WHERE id = ?',
      [seconds, at.millisecondsSinceEpoch, id],
    );
  }

  static Future<void> close(
    String id, {
    required int seconds,
    required DateTime at,
    SessionConfidence? confidence,
  }) async {
    final db = await UltimateDatabase.open();
    db.execute(
      'UPDATE play_sessions SET seconds = ?, ended_at = ?, is_open = 0 '
      'WHERE id = ?',
      [seconds, at.millisecondsSinceEpoch, id],
    );
    if (confidence != null) {
      db.execute('UPDATE play_sessions SET confidence = ? WHERE id = ?', [
        confidence.value,
        id,
      ]);
    }
  }

  static Future<void> discard(String id) async {
    (await UltimateDatabase.open()).execute(
      'DELETE FROM play_sessions WHERE id = ?',
      [id],
    );
  }

  static Future<void> addManual({
    required GameRef ref,
    required String title,
    required int seconds,
    required DateTime endedAt,
  }) async {
    final id = await start(
      ref: ref,
      title: title,
      confidence: SessionConfidence.manual,
      at: endedAt.subtract(Duration(seconds: seconds)),
    );
    await close(id, seconds: seconds, at: endedAt);
  }

  static Future<List<PlaySession>> closed() async => [
    for (final row in (await UltimateDatabase.open()).select(
      'SELECT * FROM play_sessions WHERE is_open = 0 ORDER BY started_at',
    ))
      PlaySession.fromRow(row),
  ];

  static Future<List<PlaySession>> open() async => [
    for (final row in (await UltimateDatabase.open()).select(
      'SELECT * FROM play_sessions WHERE is_open = 1 ORDER BY started_at',
    ))
      PlaySession.fromRow(row),
  ];

  /// Emulator sessions cut short by a crash or by iOS keep the time already
  /// measured. Sessions of external games stay open: they are confirmed by
  /// the user on return.
  static Future<void> recoverInterrupted() async {
    final db = await UltimateDatabase.open();
    db.execute(
      "DELETE FROM play_sessions WHERE is_open = 1 AND kind = 'emulated' "
      'AND seconds = 0',
    );
    db.execute(
      "UPDATE play_sessions SET is_open = 0 WHERE is_open = 1 "
      "AND kind = 'emulated'",
    );
  }
}
