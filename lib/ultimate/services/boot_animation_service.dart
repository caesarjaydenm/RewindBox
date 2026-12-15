import 'dart:io';

import 'package:path/path.dart' as path;

import '../data/game_ref.dart';
import '../data/ultimate_database.dart';

class BootSettings {
  const BootSettings({
    this.enabled = false,
    this.audio = true,
    this.volume = 70,
  });

  /// Off by default: launches stay as they were until the user asks.
  final bool enabled;
  final bool audio;

  /// 0 to 100.
  final int volume;
}

/// Choice for one platform or one game. A null [enabled] follows the level
/// above it.
class BootChoice {
  const BootChoice({this.enabled, this.file = ''});
  final bool? enabled;
  final String file;
}

/// What plays before a launch: user media, or the built-in animation drawn
/// from the platform logo when [media] is null.
class BootAnimation {
  const BootAnimation({
    required this.system,
    required this.systemName,
    this.media,
    this.volume = 0,
  });

  final String system;
  final String systemName;
  final File? media;

  /// 0 to 1.
  final double volume;

  static const Set<String> videoExtensions = {'mp4', 'mov', 'm4v'};
  static const Set<String> imageExtensions = {
    'gif', 'webp', 'png', 'jpg', 'jpeg', //
  };

  static bool isVideo(String file) => videoExtensions.contains(
    path.extension(file).replaceFirst('.', '').toLowerCase(),
  );
}

class BootAnimationService {
  BootAnimationService._();

  static const String platformScope = 'platform';
  static const String gameScope = 'game';

  /// Platforms whose own BIOS start-up is normally shown by the emulator.
  /// They start switched off, to avoid two animations in a row.
  static const Set<String> showsOwnBoot = {
    'ps1', 'ps2', 'dc', 'sat', 'scd', 'mcd', '3do', 'gba', 'pccd', 'ngcd', //
  };

  static Future<BootSettings> settings() async => BootSettings(
    enabled: await UltimateDatabase.setting('boot_enabled') == '1',
    audio: await UltimateDatabase.setting('boot_audio') != '0',
    volume:
        (int.tryParse(await UltimateDatabase.setting('boot_volume') ?? '') ??
                70)
            .clamp(0, 100),
  );

  static Future<void> saveSettings(BootSettings settings) async {
    await UltimateDatabase.saveSetting(
      'boot_enabled',
      settings.enabled ? '1' : '0',
    );
    await UltimateDatabase.saveSetting(
      'boot_audio',
      settings.audio ? '1' : '0',
    );
    await UltimateDatabase.saveSetting('boot_volume', '${settings.volume}');
  }

  static Future<BootChoice> choice(String scope, String target) async {
    final rows = (await UltimateDatabase.open()).select(
      'SELECT enabled, file FROM boot_animations WHERE scope = ? AND target = ?',
      [scope, target],
    );
    if (rows.isEmpty) return const BootChoice();
    final enabled = rows.first['enabled'];
    return BootChoice(
      enabled: enabled == null ? null : '$enabled' == '1',
      file: '${rows.first['file']}',
    );
  }

  static Future<void> saveChoice(
    String scope,
    String target,
    BootChoice choice,
  ) async {
    final enabled = choice.enabled;
    (await UltimateDatabase.open()).execute(
      'INSERT OR REPLACE INTO boot_animations (scope, target, enabled, file) '
      'VALUES (?, ?, ?, ?)',
      [scope, target, enabled == null ? null : (enabled ? 1 : 0), choice.file],
    );
  }

  static bool platformDefault(String system) =>
      !showsOwnBoot.contains(system.toLowerCase());

  /// Game over platform over default; nothing while the global switch is off.
  static bool shouldPlay({
    required bool global,
    required String system,
    required BootChoice platform,
    required BootChoice game,
  }) =>
      global && (game.enabled ?? platform.enabled ?? platformDefault(system));

  static Future<BootAnimation?> resolve({
    required String system,
    required String systemName,
    GameRef? game,
  }) async {
    final global = await settings();
    if (!global.enabled) return null;
    final platform = await choice(platformScope, system);
    final own = game == null
        ? const BootChoice()
        : await choice(gameScope, game.key);
    if (!shouldPlay(
      global: global.enabled,
      system: system,
      platform: platform,
      game: own,
    )) {
      return null;
    }
    return animation(
      system: system,
      systemName: systemName,
      files: [own.file, platform.file],
      settings: global,
    );
  }

  /// First existing file of [files]; a missing one falls through to the
  /// built-in animation.
  static Future<BootAnimation> animation({
    required String system,
    required String systemName,
    required List<String> files,
    required BootSettings settings,
  }) async {
    final directory = await UltimateDatabase.subdirectory('boot');
    File? media;
    for (final name in files) {
      if (name.isEmpty) continue;
      final file = File(path.join(directory.path, path.basename(name)));
      if (await file.exists()) {
        media = file;
        break;
      }
    }
    return BootAnimation(
      system: system,
      systemName: systemName,
      media: media,
      volume: settings.audio ? settings.volume / 100 : 0,
    );
  }

  static Future<String> importMedia(File source, String originalName) async {
    final extension = path
        .extension(originalName)
        .replaceFirst('.', '')
        .toLowerCase();
    if (!BootAnimation.videoExtensions.contains(extension) &&
        !BootAnimation.imageExtensions.contains(extension)) {
      throw const FormatException('Choose an MP4, MOV, GIF, WebP or image.');
    }
    if (await source.length() > 200 * 1024 * 1024) {
      throw const FormatException('Choose a file smaller than 200 MB.');
    }
    final directory = await UltimateDatabase.subdirectory('boot');
    final name = '${UltimateDatabase.newId('b')}.$extension';
    await source.copy(path.join(directory.path, name));
    return name;
  }
}
