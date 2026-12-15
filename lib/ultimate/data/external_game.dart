import 'game_ref.dart';

/// How RewindBox hands over to an app it does not contain.
enum LaunchMethod {
  shortcut('shortcut', 'Apple Shortcut'),
  url('url', 'Custom URL'),
  provider('provider', 'Streaming app');

  const LaunchMethod(this.value, this.label);
  final String value;
  final String label;

  static LaunchMethod parse(String? value) => LaunchMethod.values.firstWhere(
    (method) => method.value == value,
    orElse: () => LaunchMethod.shortcut,
  );
}

/// A native iOS or streamed PC game added by the user.
class ExternalGame {
  const ExternalGame({
    required this.id,
    required this.system,
    required this.filename,
    required this.title,
    required this.method,
    this.description = '',
    this.releaseYear = '',
    this.developer = '',
    this.originalPlatform = '',
    this.bundleId = '',
    this.launchUrl = '',
    this.shortcutName = '',
    this.provider = '',
    this.steamAppId = '',
    this.coverFile = '',
    this.backgroundFile = '',
    this.isFavorite = false,
    this.playTime = 0,
    this.lastPlayed,
    this.steamMinutes,
  });

  final String id;
  final String system;

  /// Synthetic library key; fixed for life so artwork, collections and
  /// history survive a change of title.
  final String filename;
  final String title;
  final LaunchMethod method;
  final String description;
  final String releaseYear;
  final String developer;
  final String originalPlatform;
  final String bundleId;
  final String launchUrl;
  final String shortcutName;
  final String provider;
  final String steamAppId;

  /// File names inside `ultimate/artwork`.
  final String coverFile;
  final String backgroundFile;
  final bool isFavorite;
  final int playTime;
  final String? lastPlayed;

  /// Lifetime minutes reported by Steam; shown, never added to playtime.
  final int? steamMinutes;

  String get romPath => ExternalSystems.pathFor(system, id);
  GameRef get ref => GameRef(system, filename);

  factory ExternalGame.fromRow(Map<String, Object?> row) {
    String text(String name) => (row[name] ?? '').toString();
    int number(String name) => int.tryParse(text(name)) ?? 0;
    return ExternalGame(
      id: text('id'),
      system: text('system_folder'),
      filename: text('filename'),
      title: text('title'),
      method: LaunchMethod.parse(text('launch_method')),
      description: text('description'),
      releaseYear: text('release_year'),
      developer: text('developer'),
      originalPlatform: text('original_platform'),
      bundleId: text('bundle_id'),
      launchUrl: text('launch_url'),
      shortcutName: text('shortcut_name'),
      provider: text('provider'),
      steamAppId: text('steam_app_id'),
      coverFile: text('cover_file'),
      backgroundFile: text('background_file'),
      isFavorite: number('is_favorite') == 1,
      playTime: number('play_time'),
      lastPlayed: row['last_played']?.toString(),
      steamMinutes: int.tryParse(text('steam_minutes')),
    );
  }

  ExternalGame copyWith({
    String? title,
    LaunchMethod? method,
    String? description,
    String? releaseYear,
    String? developer,
    String? originalPlatform,
    String? bundleId,
    String? launchUrl,
    String? shortcutName,
    String? provider,
    String? steamAppId,
    String? coverFile,
    String? backgroundFile,
    bool? isFavorite,
    int? playTime,
    String? lastPlayed,
    int? steamMinutes,
  }) => ExternalGame(
    id: id,
    system: system,
    filename: filename,
    title: title ?? this.title,
    method: method ?? this.method,
    description: description ?? this.description,
    releaseYear: releaseYear ?? this.releaseYear,
    developer: developer ?? this.developer,
    originalPlatform: originalPlatform ?? this.originalPlatform,
    bundleId: bundleId ?? this.bundleId,
    launchUrl: launchUrl ?? this.launchUrl,
    shortcutName: shortcutName ?? this.shortcutName,
    provider: provider ?? this.provider,
    steamAppId: steamAppId ?? this.steamAppId,
    coverFile: coverFile ?? this.coverFile,
    backgroundFile: backgroundFile ?? this.backgroundFile,
    isFavorite: isFavorite ?? this.isFavorite,
    playTime: playTime ?? this.playTime,
    lastPlayed: lastPlayed ?? this.lastPlayed,
    steamMinutes: steamMinutes ?? this.steamMinutes,
  );
}
