import 'package:flutter/foundation.dart';
import 'package:neostation/models/database_game_model.dart';
import 'package:neostation/models/game_model.dart';

/// How a game runs; the statistics keep the three apart.
enum GameKind {
  emulated('emulated', 'Emulated'),
  native('native', 'Native iOS'),
  streamed('streamed', 'Streamed');

  const GameKind(this.value, this.label);
  final String value;
  final String label;

  static GameKind parse(String? value) => GameKind.values.firstWhere(
    (kind) => kind.value == value,
    orElse: () => GameKind.emulated,
  );

  static GameKind ofSystem(String folder) => switch (folder.toLowerCase()) {
    ExternalSystems.ios => GameKind.native,
    ExternalSystems.pc => GameKind.streamed,
    _ => GameKind.emulated,
  };
}

/// The two platforms whose games run outside RewindBox.
abstract final class ExternalSystems {
  static const String ios = 'ios';

  /// The existing `steam` definition, shown as "PC / Steam".
  static const String pc = 'steam';
  static const List<String> all = [ios, pc];

  /// Console menu entry that opens the collections. It holds no games.
  static const String collections = 'collections';

  /// Shown in the console menu even without games.
  static const List<String> alwaysVisible = [ios, pc, collections];

  static const String pathPrefix = 'rewindbox-ext://';

  static bool isExternalPath(String? romPath) =>
      romPath != null && romPath.toLowerCase().startsWith(pathPrefix);

  static String pathFor(String system, String id) => '$pathPrefix$system/$id';

  static String? idFromPath(String? romPath) {
    if (!isExternalPath(romPath)) return null;
    final parts = romPath!.substring(pathPrefix.length).split('/');
    return parts.length == 2 && parts[1].isNotEmpty ? parts[1] : null;
  }
}

/// Stable reference to a library row. File paths are not stable on iOS (the
/// container moves when the app is updated), so nothing here stores one.
@immutable
class GameRef {
  const GameRef(this.system, this.filename);

  final String system;
  final String filename;

  static GameRef? ofDatabase(DatabaseGameModel game) {
    final system = game.systemFolderName;
    return system == null || system.isEmpty
        ? null
        : GameRef(system, game.filename);
  }

  static GameRef ofGame(GameModel game, String fallbackSystem) {
    final own = game.systemFolderName;
    return GameRef(
      own == null || own.isEmpty ? fallbackSystem : own,
      game.romname,
    );
  }

  GameKind get kind => GameKind.ofSystem(system);
  String get key => '$system|$filename';

  @override
  bool operator ==(Object other) =>
      other is GameRef && other.system == system && other.filename == filename;

  @override
  int get hashCode => Object.hash(system, filename);
}
