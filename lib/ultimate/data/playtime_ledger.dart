import 'package:neostation/data/datasources/sqlite_service.dart';

import 'game_ref.dart';
import 'ultimate_database.dart';

/// Second record of playtime, last played and favorites, by platform and file
/// name.
///
/// RewindBox keeps them on library rows identified by a full path. When iOS
/// moves the app container during an update, every path changes, the scan
/// removes the old rows as missing files and their playtime with them. This
/// record does not depend on paths: [capture] runs before a scan and
/// [restore] after it.
class PlaytimeLedger {
  PlaytimeLedger._();

  static Future<List<Map<String, Object?>>> _library() async =>
      (await SqliteService.getDatabase()).rawQuery('''
SELECT r.rom_path, r.filename, s.folder_name, r.play_time, r.last_played,
       r.is_favorite
FROM user_roms r JOIN app_systems s ON s.id = r.app_system_id''');

  static int _int(Object? value) => int.tryParse('$value') ?? 0;

  /// Playtime only grows here. A lower value comes from [set] alone, so a
  /// library that was emptied and played for a minute cannot overwrite it.
  static Future<void> capture() async {
    final rows = await _library();
    final db = await UltimateDatabase.open();
    final known = {
      for (final row in db.select(
        'SELECT system_folder, filename FROM playtime_ledger',
      ))
        GameRef('${row['system_folder']}', '${row['filename']}'),
    };
    db.execute('BEGIN');
    try {
      for (final row in rows) {
        final ref = GameRef('${row['folder_name']}', '${row['filename']}');
        final seconds = _int(row['play_time']);
        final favorite = _int(row['is_favorite']);
        final played = row['last_played']?.toString() ?? '';
        if (seconds == 0 &&
            favorite == 0 &&
            played.isEmpty &&
            !known.contains(ref)) {
          continue;
        }
        db.execute(
          '''
INSERT INTO playtime_ledger (system_folder, filename, play_time, last_played,
  is_favorite)
VALUES (?, ?, ?, ?, ?)
ON CONFLICT (system_folder, filename) DO UPDATE SET
  play_time = MAX(play_time, excluded.play_time),
  last_played = MAX(last_played, excluded.last_played),
  is_favorite = excluded.is_favorite''',
          [ref.system, ref.filename, seconds, played, favorite],
        );
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Gives rows recreated by the scan their values back. Returns how many.
  static Future<int> restore() async {
    final rows = <GameRef, List<Map<String, Object?>>>{};
    for (final row in await _library()) {
      (rows[GameRef('${row['folder_name']}', '${row['filename']}')] ??= []).add(
        row,
      );
    }
    final main = await SqliteService.getDatabase();
    var restored = 0;
    for (final entry in (await UltimateDatabase.open()).select(
      'SELECT * FROM playtime_ledger',
    )) {
      final games =
          rows[GameRef('${entry['system_folder']}', '${entry['filename']}')];
      if (games == null) continue;
      final seconds = _int(entry['play_time']);
      final favorite = _int(entry['is_favorite']);
      final best = games.fold(0, (most, row) {
        final value = _int(row['play_time']);
        return value > most ? value : most;
      });
      final liked = games.any((row) => _int(row['is_favorite']) == 1);
      if (best >= seconds && (liked || favorite == 0)) continue;
      // The same file name can be in two folders: one row gets the time.
      await main.rawUpdate(
        '''
UPDATE user_roms SET
  play_time = MAX(COALESCE(play_time, 0), ?),
  last_played = NULLIF(MAX(COALESCE(last_played, ''), ?), ''),
  is_favorite = MAX(COALESCE(is_favorite, 0), ?)
WHERE rom_path = ?''',
        [
          seconds,
          '${entry['last_played'] ?? ''}',
          favorite,
          games.first['rom_path'],
        ],
      );
      restored++;
    }
    return restored;
  }

  /// Sets the total by hand, also to a lower value.
  static Future<void> set(GameRef ref, int seconds) async {
    final main = await SqliteService.getDatabase();
    await main.rawUpdate(
      'UPDATE user_roms SET play_time = ? WHERE filename = ? AND '
      'app_system_id IN (SELECT id FROM app_systems WHERE folder_name = ?)',
      [seconds, ref.filename, ref.system],
    );
    await note(ref, seconds);
  }

  static Future<void> note(GameRef ref, int seconds) async {
    (await UltimateDatabase.open()).execute(
      'INSERT INTO playtime_ledger (system_folder, filename, play_time) '
      'VALUES (?, ?, ?) ON CONFLICT (system_folder, filename) '
      'DO UPDATE SET play_time = excluded.play_time',
      [ref.system, ref.filename, seconds],
    );
  }
}
