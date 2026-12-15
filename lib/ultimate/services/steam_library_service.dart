import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:neostation/services/logger_service.dart';

import '../data/external_game.dart';
import '../data/external_games_repository.dart';
import '../data/game_ref.dart';

class SteamOwnedGame {
  const SteamOwnedGame(this.appId, this.name, this.minutes);
  final String appId;
  final String name;
  final int minutes;
}

/// Optional import through Valve's documented Web API
/// (`IPlayerService/GetOwnedGames`). It needs the user's own Web API key and
/// SteamID64, never a password; both stay in the iOS Keychain.
class SteamLibraryService {
  SteamLibraryService._();

  static final _log = LoggerService.instance;
  static const _storage = FlutterSecureStorage();
  static const _keyName = 'ultimate_steam_web_api_key';
  static const _idName = 'ultimate_steam_id64';
  static const _timeout = Duration(seconds: 20);

  static Future<({String key, String steamId})> credentials() async => (
    key: await _storage.read(key: _keyName) ?? '',
    steamId: await _storage.read(key: _idName) ?? '',
  );

  static Future<void> saveCredentials(String key, String steamId) async {
    await _storage.write(key: _keyName, value: key.trim());
    await _storage.write(key: _idName, value: steamId.trim());
  }

  static Future<void> forgetCredentials() async {
    await _storage.delete(key: _keyName);
    await _storage.delete(key: _idName);
  }

  static Future<List<SteamOwnedGame>> ownedGames() async {
    final saved = await credentials();
    if (!RegExp(r'^[0-9A-Fa-f]{32}$').hasMatch(saved.key)) {
      throw const FormatException('The Steam Web API key has 32 characters.');
    }
    if (!RegExp(r'^\d{17}$').hasMatch(saved.steamId)) {
      throw const FormatException('The SteamID64 has 17 digits.');
    }
    final http.Response response;
    try {
      response = await http
          .get(
            Uri.https(
              'api.steampowered.com',
              '/IPlayerService/GetOwnedGames/v1/',
              {
                'key': saved.key,
                'steamid': saved.steamId,
                'include_appinfo': '1',
                'include_played_free_games': '1',
              },
            ),
          )
          .timeout(_timeout);
    } on Exception {
      // The request contains the key: never pass its details on.
      throw const FormatException('Steam could not be reached.');
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const FormatException('Steam refused the Web API key.');
    }
    if (response.statusCode != 200) {
      throw FormatException('Steam answered ${response.statusCode}.');
    }
    return parseOwnedGames(utf8.decode(response.bodyBytes));
  }

  static List<SteamOwnedGame> parseOwnedGames(String body) {
    final root = jsonDecode(body);
    final answer = root is Map ? root['response'] : null;
    final games = answer is Map ? answer['games'] : null;
    if (games is! List) {
      throw const FormatException(
        'No games returned. Set "Game details" to public in your Steam '
        'privacy settings.',
      );
    }
    return [
      for (final game in games)
        if (game is Map && game['appid'] != null && game['name'] != null)
          SteamOwnedGame(
            '${game['appid']}',
            '${game['name']}',
            int.tryParse('${game['playtime_forever']}') ?? 0,
          ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// Adds [owned] to PC / Steam, or refreshes the Steam minutes of a game
  /// already there. Minutes are shown apart and never added to playtime:
  /// they already contain time streamed from this device.
  static Future<bool> importGame(SteamOwnedGame owned) async {
    for (final game in await ExternalGamesRepository.all()) {
      if (game.system != ExternalSystems.pc ||
          game.steamAppId != owned.appId) {
        continue;
      }
      await ExternalGamesRepository.save(
        game.copyWith(steamMinutes: owned.minutes),
      );
      return false;
    }
    await ExternalGamesRepository.save(
      await withStoreDetails(
        ExternalGamesRepository.draft(
          system: ExternalSystems.pc,
          title: owned.name,
        ).copyWith(steamAppId: owned.appId, steamMinutes: owned.minutes),
      ),
    );
    return true;
  }

  /// Fills empty fields of [game] from the public Steam store page. Missing
  /// data is not an error: the game is returned with what was found.
  static Future<ExternalGame> withStoreDetails(ExternalGame game) async {
    final id = game.steamAppId.trim();
    if (!RegExp(r'^\d+$').hasMatch(id)) return game;
    var result = game;
    try {
      final response = await http
          .get(
            Uri.https('store.steampowered.com', '/api/appdetails', {
              'appids': id,
            }),
          )
          .timeout(_timeout);
      final root = response.statusCode == 200
          ? jsonDecode(utf8.decode(response.bodyBytes))
          : null;
      final entry = root is Map ? root[id] : null;
      final data = entry is Map ? entry['data'] : null;
      if (data is Map) {
        final developers = data['developers'];
        final release = data['release_date'];
        final date = release is Map ? '${release['date'] ?? ''}' : '';
        result = result.copyWith(
          title: game.title.trim().isEmpty ? '${data['name'] ?? ''}' : null,
          description: game.description.isEmpty
              ? '${data['short_description'] ?? ''}'
              : null,
          developer:
              game.developer.isEmpty &&
                  developers is List &&
                  developers.isNotEmpty
              ? '${developers.first}'
              : null,
          releaseYear: game.releaseYear.isEmpty
              ? RegExp(r'\d{4}').firstMatch(date)?.group(0)
              : null,
        );
      }
    } on Exception catch (error) {
      _log.w('Ultimate: Steam store details of $id unavailable: $error');
    }
    if (result.coverFile.isEmpty) {
      final cover = await _image(result, 'cover', id, 'library_600x900.jpg');
      if (cover != null) result = result.copyWith(coverFile: cover);
    }
    if (result.backgroundFile.isEmpty) {
      final hero = await _image(result, 'background', id, 'library_hero.jpg');
      if (hero != null) result = result.copyWith(backgroundFile: hero);
    }
    return result;
  }

  static Future<String?> _image(
    ExternalGame game,
    String role,
    String appId,
    String file,
  ) async {
    try {
      final response = await http
          .get(
            Uri.https(
              'shared.fastly.steamstatic.com',
              '/store_item_assets/steam/apps/$appId/$file',
            ),
          )
          .timeout(_timeout);
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) return null;
      return await ExternalGamesRepository.importArtwork(
        game,
        role,
        response.bodyBytes,
        'jpg',
      );
    } on Exception catch (error) {
      _log.w('Ultimate: $file of $appId unavailable: $error');
      return null;
    }
  }
}
