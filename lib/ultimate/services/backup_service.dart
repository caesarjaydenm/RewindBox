import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:neostation/data/datasources/sqlite_service.dart';
import 'package:neostation/services/config_service.dart';
import 'package:neostation/services/logger_service.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../data/external_games_repository.dart';
import '../data/playtime_ledger.dart';
import '../data/ultimate_database.dart';

class RestoreReport {
  int libraryGames = 0;
  int sessions = 0;
  int collections = 0;
  int externalGames = 0;
  int files = 0;

  /// Library rows of the backup whose game is not installed here.
  int unmatched = 0;
}

/// Backup of the library metadata: favorites, playtime, scraped texts and
/// everything in `ultimate/`. ROMs, BIOS files, saves and save states are not
/// included; see docs/ultimate/BACKUP.md.
///
/// A restore only merges. It adds what is missing and keeps the higher
/// playtime; it never deletes a row or a file.
class BackupService {
  BackupService._();

  static final _log = LoggerService.instance;
  static const String _manifest = 'rewindbox-ultimate-backup.json';
  static const String _library = 'library.sqlite';
  static const List<String> _folders = ['artwork', 'boot'];

  static String _stamp(DateTime now) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
  }

  /// One copy of the library database before this build first changes
  /// anything. Returns at once when it already exists.
  static Future<void> firstRunSnapshot() async {
    if (await UltimateDatabase.setting('first_snapshot') != null) return;
    final directory = await UltimateDatabase.subdirectory('backups');
    final file = File(
      path.join(directory.path, 'before-ultimate-${_stamp(DateTime.now())}.sqlite'),
    );
    final main = await SqliteService.getDatabase();
    await main.execute('VACUUM INTO ?', [file.path]);
    await UltimateDatabase.saveSetting(
      'first_snapshot',
      path.basename(file.path),
    );
    _log.i('Ultimate: library snapshot written.');
  }

  static const int _automaticKept = 5;

  /// Once a day, without artwork and boot media. The last five are kept.
  static Future<void> automatic() async {
    final last = DateTime.tryParse(
      await UltimateDatabase.setting('last_automatic_backup') ?? '',
    );
    final now = DateTime.now();
    if (last != null && now.difference(last).inHours.abs() < 24) return;
    await create(automatic: true);
    await UltimateDatabase.saveSetting(
      'last_automatic_backup',
      now.toIso8601String(),
    );
    final directory = await UltimateDatabase.subdirectory('backups');
    final old = [
      await for (final entity in directory.list(followLinks: false))
        if (entity is File &&
            RegExp(
              r'^automatic-\d{8}-\d{6}\.zip$',
            ).hasMatch(path.basename(entity.path)))
          entity,
    ]..sort((a, b) => b.path.compareTo(a.path));
    for (final file in old.skip(_automaticKept)) {
      await file.delete();
    }
  }

  static Future<File> create({bool automatic = false}) async {
    final backups = await UltimateDatabase.subdirectory('backups');
    final stamp = _stamp(DateTime.now());
    final work = await backups.createTemp('work-');
    final target = File(
      path.join(
        backups.path,
        '${automatic ? 'automatic' : 'RewindBox-library'}-$stamp.zip',
      ),
    );
    final partial = File('${target.path}.part');
    final encoder = ZipFileEncoder();
    var open = false;
    try {
      final library = File(path.join(work.path, _library));
      final main = await SqliteService.getDatabase();
      await main.execute('VACUUM INTO ?', [library.path]);
      _removeSecrets(library.path);
      final own = File(path.join(work.path, UltimateDatabase.fileName));
      (await UltimateDatabase.open()).execute('VACUUM INTO ?', [own.path]);
      final manifest = File(path.join(work.path, _manifest));
      await manifest.writeAsString(
        jsonEncode({'format': 1, 'created': DateTime.now().toIso8601String()}),
      );

      encoder.create(partial.path);
      open = true;
      await encoder.addFile(manifest, _manifest);
      await encoder.addFile(library, _library);
      await encoder.addFile(own, UltimateDatabase.fileName);
      for (final folder in automatic ? const <String>[] : _folders) {
        final directory = await UltimateDatabase.subdirectory(folder);
        await for (final entity in directory.list(followLinks: false)) {
          if (entity is! File) continue;
          await encoder.addFile(
            entity,
            '$folder/${path.basename(entity.path)}',
          );
        }
      }
      await encoder.close();
      open = false;
      return await partial.rename(target.path);
    } finally {
      if (open) await encoder.close();
      if (await partial.exists()) await partial.delete();
      await work.delete(recursive: true);
    }
  }

  /// The copy can leave the device: it carries no scraper password.
  static void _removeSecrets(String file) {
    final db = sqlite.sqlite3.open(file);
    try {
      db.execute('DELETE FROM user_screenscraper_credentials');
      db.execute('VACUUM');
    } finally {
      db.close();
    }
  }

  static Future<RestoreReport> restore(File zip) async {
    final backups = await UltimateDatabase.subdirectory('backups');
    final work = await backups.createTemp('restore-');
    final input = InputFileStream(zip.path);
    final report = RestoreReport();
    try {
      final archive = ZipDecoder().decodeStream(input);
      if (archive.findFile(_manifest) == null) {
        throw const FormatException('This is not a RewindBox library backup.');
      }
      // A copy of the current state first, so a restore can be undone.
      await create();

      for (final name in const [_library, UltimateDatabase.fileName]) {
        final entry = archive.findFile(name);
        if (entry == null || !entry.isFile) continue;
        await _write(entry, File(path.join(work.path, name)));
      }
      for (final entry in archive) {
        final parts = entry.name.split('/');
        if (!entry.isFile ||
            parts.length != 2 ||
            !_folders.contains(parts[0]) ||
            path.basename(parts[1]) != parts[1] ||
            parts[1].startsWith('.')) {
          continue;
        }
        final directory = await UltimateDatabase.subdirectory(parts[0]);
        final target = File(path.join(directory.path, parts[1]));
        if (await target.exists()) continue;
        await _write(entry, target);
        report.files++;
      }

      final own = File(path.join(work.path, UltimateDatabase.fileName));
      if (await own.exists()) _mergeOwn(await UltimateDatabase.open(), own.path, report);
      // Recreates the library rows of native and streamed games.
      await ExternalGamesRepository.reconcile();
      final library = File(path.join(work.path, _library));
      if (await library.exists()) await _mergeLibrary(library.path, report);
      await PlaytimeLedger.capture();
      return report;
    } finally {
      await input.close();
      await work.delete(recursive: true);
    }
  }

  static Future<void> _write(ArchiveFile entry, File target) async {
    final bytes = entry.readBytes();
    if (bytes == null) throw FormatException('Damaged entry: ${entry.name}');
    await target.writeAsBytes(bytes, flush: true);
  }

  static void _mergeOwn(sqlite.Database db, String file, RestoreReport report) {
    int count(String table) =>
        db.select('SELECT COUNT(*) AS n FROM $table').first['n'] as int;
    final before = [
      count('external_games'),
      count('play_sessions'),
      count('collections'),
    ];
    db.execute('ATTACH DATABASE ? AS restored', [file]);
    try {
      db.execute('BEGIN');
      for (final table in const [
        'external_games',
        'play_sessions',
        'collections',
        'collection_games',
        'backlog',
        'boot_animations',
        'playtime_ledger',
      ]) {
        final columns = db
            .select('PRAGMA restored.table_info($table)')
            .map((row) => '${row['name']}')
            .toSet();
        final shared = db
            .select('PRAGMA main.table_info($table)')
            .map((row) => '${row['name']}')
            .where(columns.contains)
            .join(', ');
        if (shared.isEmpty) continue;
        db.execute(
          'INSERT OR IGNORE INTO main.$table ($shared) '
          'SELECT $shared FROM restored.$table',
        );
      }
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    } finally {
      db.execute('DETACH DATABASE restored');
    }
    report.externalGames = count('external_games') - before[0];
    report.sessions = count('play_sessions') - before[1];
    report.collections = count('collections') - before[2];
  }

  /// Matches games by platform folder and file name: absolute paths differ
  /// between installations.
  static Future<void> _mergeLibrary(String file, RestoreReport report) async {
    final source = sqlite.sqlite3.open(file, mode: sqlite.OpenMode.readOnly);
    try {
      final main = await SqliteService.getDatabase();
      for (final row in source.select('''
SELECT s.folder_name, r.filename, r.is_favorite, r.play_time, r.last_played
FROM user_roms r JOIN app_systems s ON s.id = r.app_system_id
WHERE r.is_favorite = 1 OR r.play_time > 0 OR r.last_played IS NOT NULL''')) {
        final changed = await main.rawUpdate(
          '''
UPDATE user_roms SET
  is_favorite = MAX(COALESCE(is_favorite, 0), ?),
  play_time = MAX(COALESCE(play_time, 0), ?),
  last_played = NULLIF(MAX(COALESCE(last_played, ''), ?), '')
WHERE filename = ? AND app_system_id IN
  (SELECT id FROM app_systems WHERE folder_name = ?)''',
          [
            int.tryParse('${row['is_favorite']}') ?? 0,
            int.tryParse('${row['play_time']}') ?? 0,
            row['last_played']?.toString() ?? '',
            row['filename'],
            row['folder_name'],
          ],
        );
        if (changed > 0) {
          report.libraryGames++;
        } else {
          report.unmatched++;
        }
      }
    } finally {
      source.close();
    }
  }

  static Future<String> displayFolder() async {
    final root = path.dirname(await ConfigService.getUserDataPath());
    final backups = await UltimateDatabase.subdirectory('backups');
    return path.relative(backups.path, from: root);
  }
}
