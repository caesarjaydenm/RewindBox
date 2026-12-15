import 'dart:io';

import 'package:neostation/services/config_service.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' as sqlite;

/// Additive storage of the RewindBox Ultimate features.
///
/// It is a separate file on purpose. `data.sqlite` drops every table when it
/// is opened by a build with a lower schema version (see
/// `SqliteService._onDowngrade`), so adding a migration there would make a
/// rollback to the original RewindBox erase the library. The original app
/// never opens this file, and this class never drops anything.
class UltimateDatabase {
  UltimateDatabase._();

  static const String fileName = 'ultimate.sqlite';
  static const int schemaVersion = 2;

  /// Every statement of the schema. Only `IF NOT EXISTS`: safe to run again.
  static const List<String> schema = [
    '''
CREATE TABLE IF NOT EXISTS external_games (
  id TEXT PRIMARY KEY,
  system_folder TEXT NOT NULL,
  filename TEXT NOT NULL,
  title TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  release_year TEXT NOT NULL DEFAULT '',
  developer TEXT NOT NULL DEFAULT '',
  original_platform TEXT NOT NULL DEFAULT '',
  bundle_id TEXT NOT NULL DEFAULT '',
  launch_method TEXT NOT NULL,
  launch_url TEXT NOT NULL DEFAULT '',
  shortcut_name TEXT NOT NULL DEFAULT '',
  provider TEXT NOT NULL DEFAULT '',
  steam_app_id TEXT NOT NULL DEFAULT '',
  cover_file TEXT NOT NULL DEFAULT '',
  background_file TEXT NOT NULL DEFAULT '',
  is_favorite INTEGER NOT NULL DEFAULT 0,
  play_time INTEGER NOT NULL DEFAULT 0,
  last_played TEXT,
  steam_minutes INTEGER,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (system_folder, filename)
)''',
    '''
CREATE TABLE IF NOT EXISTS play_sessions (
  id TEXT PRIMARY KEY,
  system_folder TEXT NOT NULL,
  filename TEXT NOT NULL,
  title TEXT NOT NULL,
  kind TEXT NOT NULL,
  started_at INTEGER NOT NULL,
  ended_at INTEGER,
  seconds INTEGER NOT NULL DEFAULT 0,
  confidence TEXT NOT NULL,
  is_open INTEGER NOT NULL DEFAULT 0
)''',
    'CREATE INDEX IF NOT EXISTS idx_sessions_started '
        'ON play_sessions (started_at)',
    'CREATE INDEX IF NOT EXISTS idx_sessions_game '
        'ON play_sessions (system_folder, filename)',
    '''
CREATE TABLE IF NOT EXISTS collections (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  artwork_file TEXT NOT NULL DEFAULT '',
  sort_by TEXT NOT NULL DEFAULT 'title',
  pinned INTEGER NOT NULL DEFAULT 0,
  position INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
)''',
    '''
CREATE TABLE IF NOT EXISTS collection_games (
  collection_id TEXT NOT NULL REFERENCES collections (id) ON DELETE CASCADE,
  system_folder TEXT NOT NULL,
  filename TEXT NOT NULL,
  title TEXT NOT NULL,
  position INTEGER NOT NULL DEFAULT 0,
  added_at TEXT NOT NULL,
  PRIMARY KEY (collection_id, system_folder, filename)
)''',
    '''
CREATE TABLE IF NOT EXISTS backlog (
  system_folder TEXT NOT NULL,
  filename TEXT NOT NULL,
  title TEXT NOT NULL,
  status TEXT NOT NULL,
  rating INTEGER,
  notes TEXT NOT NULL DEFAULT '',
  started_at TEXT,
  completed_at TEXT,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (system_folder, filename)
)''',
    '''
CREATE TABLE IF NOT EXISTS boot_animations (
  scope TEXT NOT NULL,
  target TEXT NOT NULL,
  enabled INTEGER,
  file TEXT NOT NULL DEFAULT '',
  PRIMARY KEY (scope, target)
)''',
    '''
CREATE TABLE IF NOT EXISTS ultimate_settings (
  name TEXT PRIMARY KEY,
  value TEXT NOT NULL
)''',
    '''
CREATE TABLE IF NOT EXISTS playtime_ledger (
  system_folder TEXT NOT NULL,
  filename TEXT NOT NULL,
  play_time INTEGER NOT NULL DEFAULT 0,
  last_played TEXT NOT NULL DEFAULT '',
  is_favorite INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (system_folder, filename)
)''',
  ];

  static sqlite.Database? _db;
  static Directory? _rootForTesting;

  /// `<user data>/ultimate`: artwork, boot media and backups.
  static Future<Directory> rootDirectory() async {
    final root =
        _rootForTesting ??
        Directory(path.join(await ConfigService.getUserDataPath(), 'ultimate'));
    if (!await root.exists()) await root.create(recursive: true);
    return root;
  }

  static Future<Directory> subdirectory(String name) async {
    final directory = Directory(path.join((await rootDirectory()).path, name));
    if (!await directory.exists()) await directory.create(recursive: true);
    return directory;
  }

  static Future<sqlite.Database> open() async {
    final existing = _db;
    if (existing != null) return existing;
    final root = await rootDirectory();
    final again = _db;
    if (again != null) return again;
    final db = sqlite.sqlite3.open(path.join(root.path, fileName));
    prepare(db);
    return _db = db;
  }

  /// Creates what is missing. A file written by a newer build is left as it
  /// is: the schema only ever grows, so this build still reads it.
  static void prepare(sqlite.Database db) {
    db.execute('PRAGMA foreign_keys = ON');
    for (final statement in schema) {
      db.execute(statement);
    }
    if (db.userVersion < schemaVersion) db.userVersion = schemaVersion;
  }

  static void useForTesting(sqlite.Database db, {Directory? root}) {
    prepare(db);
    _db = db;
    _rootForTesting = root;
  }

  static void resetForTesting() {
    _db = null;
    _rootForTesting = null;
  }

  static Future<String?> setting(String name) async {
    final rows = (await open()).select(
      'SELECT value FROM ultimate_settings WHERE name = ?',
      [name],
    );
    return rows.isEmpty ? null : rows.first['value'].toString();
  }

  static Future<void> saveSetting(String name, String value) async {
    (await open()).execute(
      'INSERT OR REPLACE INTO ultimate_settings (name, value) VALUES (?, ?)',
      [name, value],
    );
  }

  static int _sequence = 0;

  /// Unique without a dependency: time, process-local counter and prefix.
  static String newId(String prefix) {
    _sequence = (_sequence + 1) % 1296;
    final time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    return '$prefix$time${_sequence.toRadixString(36).padLeft(2, '0')}';
  }
}
