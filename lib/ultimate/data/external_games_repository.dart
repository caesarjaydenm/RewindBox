import 'dart:io';

import 'package:neostation/data/datasources/sqlite_service.dart';
import 'package:neostation/repositories/scraper_repository.dart';
import 'package:neostation/repositories/system_repository.dart';
import 'package:neostation/services/config_service.dart';
import 'package:neostation/services/logger_service.dart';
import 'package:path/path.dart' as path;

import 'external_game.dart';
import 'game_ref.dart';
import 'ultimate_database.dart';

/// Native iOS and streamed PC games.
///
/// `external_games` is the source of truth. Each game is mirrored as an
/// ordinary `user_roms` row with a virtual path, so lists, sorting, search,
/// themes, favorites and artwork work through the existing code.
class ExternalGamesRepository {
  ExternalGamesRepository._();

  static final _log = LoggerService.instance;

  static Future<List<ExternalGame>> all() async => [
    for (final row in (await UltimateDatabase.open()).select(
      'SELECT * FROM external_games ORDER BY title COLLATE NOCASE',
    ))
      ExternalGame.fromRow(row),
  ];

  static Future<ExternalGame?> byId(String? id) async {
    if (id == null) return null;
    final rows = (await UltimateDatabase.open()).select(
      'SELECT * FROM external_games WHERE id = ?',
      [id],
    );
    return rows.isEmpty ? null : ExternalGame.fromRow(rows.first);
  }

  static Future<ExternalGame?> byPath(String? romPath) =>
      byId(ExternalSystems.idFromPath(romPath));

  /// New, unsaved game with its permanent identity.
  static ExternalGame draft({
    required String system,
    required String title,
    LaunchMethod? method,
  }) {
    final id = UltimateDatabase.newId('g');
    final slug = title
        .replaceAll(RegExp(r'[^A-Za-z0-9 ]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final extension = system == ExternalSystems.ios ? 'iosapp' : 'pcstream';
    return ExternalGame(
      id: id,
      system: system,
      filename: '${slug.isEmpty ? 'Game' : slug} $id.$extension',
      title: title,
      method:
          method ??
          (system == ExternalSystems.ios
              ? LaunchMethod.shortcut
              : LaunchMethod.provider),
      provider: system == ExternalSystems.pc ? 'steam_link' : '',
    );
  }

  static Future<void> save(ExternalGame game) async {
    final db = await UltimateDatabase.open();
    final now = DateTime.now().toIso8601String();
    db.execute(
      '''
INSERT INTO external_games (id, system_folder, filename, title, description,
  release_year, developer, original_platform, bundle_id, launch_method,
  launch_url, shortcut_name, provider, steam_app_id, cover_file,
  background_file, is_favorite, play_time, last_played, steam_minutes,
  created_at, updated_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (id) DO UPDATE SET
  title = excluded.title, description = excluded.description,
  release_year = excluded.release_year, developer = excluded.developer,
  original_platform = excluded.original_platform,
  bundle_id = excluded.bundle_id, launch_method = excluded.launch_method,
  launch_url = excluded.launch_url, shortcut_name = excluded.shortcut_name,
  provider = excluded.provider, steam_app_id = excluded.steam_app_id,
  cover_file = excluded.cover_file, background_file = excluded.background_file,
  steam_minutes = excluded.steam_minutes, updated_at = excluded.updated_at
''',
      [
        game.id,
        game.system,
        game.filename,
        game.title,
        game.description,
        game.releaseYear,
        game.developer,
        game.originalPlatform,
        game.bundleId,
        game.method.value,
        game.launchUrl,
        game.shortcutName,
        game.provider,
        game.steamAppId,
        game.coverFile,
        game.backgroundFile,
        game.isFavorite ? 1 : 0,
        game.playTime,
        game.lastPlayed,
        game.steamMinutes,
        now,
        now,
      ],
    );
    await _mirror(game);
  }

  /// Removes the entry and its artwork. The installed app is never touched.
  static Future<void> delete(ExternalGame game) async {
    final main = await SqliteService.getDatabase();
    await main.delete(
      'user_roms',
      where: 'rom_path = ?',
      whereArgs: [game.romPath],
    );
    final systemId = await _systemId(game.system);
    if (systemId != null) {
      await main.delete(
        'user_screenscraper_metadata',
        where: 'app_system_id = ? AND filename = ?',
        whereArgs: [systemId, game.filename],
      );
    }
    final db = await UltimateDatabase.open();
    db.execute('DELETE FROM external_games WHERE id = ?', [game.id]);
    for (final table in const ['collection_games', 'backlog']) {
      db.execute(
        'DELETE FROM $table WHERE system_folder = ? AND filename = ?',
        [game.system, game.filename],
      );
    }
    final artwork = await UltimateDatabase.subdirectory('artwork');
    for (final name in [game.coverFile, game.backgroundFile]) {
      if (name.isNotEmpty) await _remove(File(path.join(artwork.path, name)));
    }
    for (final folder in const ['box2d', 'fanarts']) {
      await _clearMedia(game, folder);
    }
  }

  /// Runs before each library scan. Copies favorite and playtime of the
  /// library rows back here, and recreates rows that disappeared (after a
  /// session in the original RewindBox, which prunes systems it does not know).
  static Future<void> reconcile() async {
    final main = await SqliteService.getDatabase();
    final db = await UltimateDatabase.open();
    for (final game in await all()) {
      try {
        final rows = await main.query(
          'user_roms',
          columns: ['is_favorite', 'play_time', 'last_played'],
          where: 'rom_path = ?',
          whereArgs: [game.romPath],
          limit: 1,
        );
        if (rows.isEmpty) {
          await _mirror(game);
          continue;
        }
        final row = rows.first;
        db.execute(
          'UPDATE external_games SET is_favorite = ?, play_time = ?, '
          'last_played = ? WHERE id = ?',
          [
            int.tryParse('${row['is_favorite']}') ?? 0,
            int.tryParse('${row['play_time']}') ?? 0,
            row['last_played']?.toString(),
            game.id,
          ],
        );
      } catch (error) {
        _log.e('Ultimate: could not reconcile ${game.title}: $error');
      }
    }
  }

  static Future<String?> _systemId(String folder) async =>
      (await SystemRepository.getSystemByFolderName(folder))?.id;

  static Future<void> _mirror(ExternalGame game) async {
    final systemId = await _systemId(game.system);
    if (systemId == null || systemId.isEmpty) {
      throw StateError('The ${game.system} platform is not available.');
    }
    final main = await SqliteService.getDatabase();
    await main.execute(
      '''
INSERT INTO user_roms (app_system_id, filename, rom_path, title_name,
  description, year, developer, is_favorite, play_time, last_played)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (rom_path) DO UPDATE SET
  title_name = excluded.title_name, description = excluded.description,
  year = excluded.year, developer = excluded.developer
''',
      [
        systemId,
        game.filename,
        game.romPath,
        game.title,
        game.description,
        game.releaseYear,
        game.developer,
        game.isFavorite ? 1 : 0,
        game.playTime,
        game.lastPlayed,
      ],
    );
    await ScraperRepository.upsertSteamMetadata({
      'app_system_id': systemId,
      'filename': game.filename,
      'real_name': game.title,
      'description_en': game.description,
      'release_date': game.releaseYear.isEmpty ? null : game.releaseYear,
      'developer': game.developer.isEmpty ? null : game.developer,
      'is_fully_scraped': 1,
    });
    await SystemRepository.addDetectedSystem(systemId, game.system);
    await _publishArtwork(game, 'box2d', game.coverFile);
    await _publishArtwork(game, 'fanarts', game.backgroundFile);
  }

  static const Set<String> imageExtensions = {'png', 'jpg', 'jpeg'};

  /// Copies a picked or downloaded image in; returns its stored name.
  static Future<String> importArtwork(
    ExternalGame game,
    String role,
    List<int> bytes,
    String extension,
  ) async {
    final clean = extension.toLowerCase().replaceAll('.', '');
    if (!imageExtensions.contains(clean)) {
      throw const FormatException('Choose a PNG or JPEG image.');
    }
    if (bytes.length > 25 * 1024 * 1024) {
      throw const FormatException('Choose an image smaller than 25 MB.');
    }
    final directory = await UltimateDatabase.subdirectory('artwork');
    final stamp = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    final name = '${game.id}-$role-$stamp.$clean';
    await File(path.join(directory.path, name)).writeAsBytes(bytes);
    return name;
  }

  static Future<String> _mediaDirectory(ExternalGame game, String folder) async =>
      path.join(await ConfigService.getMediaPath(), game.system, folder);

  static Future<void> _clearMedia(ExternalGame game, String folder) async {
    final directory = await _mediaDirectory(game, folder);
    final base = path.basenameWithoutExtension(game.filename);
    for (final extension in imageExtensions) {
      await _remove(File(path.join(directory, '$base.$extension')));
    }
  }

  static Future<void> _publishArtwork(
    ExternalGame game,
    String folder,
    String name,
  ) async {
    if (name.isEmpty) return;
    try {
      final artwork = await UltimateDatabase.subdirectory('artwork');
      final source = File(path.join(artwork.path, name));
      if (!await source.exists()) return;
      await _clearMedia(game, folder);
      final directory = Directory(await _mediaDirectory(game, folder));
      await directory.create(recursive: true);
      final base = path.basenameWithoutExtension(game.filename);
      await source.copy(
        path.join(directory.path, '$base${path.extension(name)}'),
      );
    } catch (error) {
      // Artwork is decoration: the game stays usable without it.
      _log.w('Ultimate: artwork of ${game.title} not published: $error');
    }
  }

  static Future<void> _remove(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (error) {
      _log.w('Ultimate: could not remove ${file.path}: $error');
    }
  }
}
