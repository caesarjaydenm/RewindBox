import 'dart:io';

import 'package:flutter/material.dart';
import 'package:neostation/data/datasources/sqlite_service.dart';
import 'package:neostation/models/database_game_model.dart';
import 'package:neostation/models/game_model.dart';
import 'package:neostation/providers/file_provider.dart';
import 'package:neostation/repositories/game_repository.dart';
import 'package:neostation/services/game_service.dart';
import 'package:neostation/utils/game_launch_utils.dart';
import 'package:provider/provider.dart';

import '../data/game_ref.dart';
import '../widgets/ultimate_ui.dart';
import 'play_statistics.dart';

/// One library row with the names already resolved for display.
class LibraryEntry {
  LibraryEntry._(this.row, this.ref)
    : game = GameModel.fromDatabaseModel(row);

  final DatabaseGameModel row;
  final GameModel game;
  final GameRef ref;

  String get title => game.name;
  String get systemName =>
      row.systemShortName ?? row.systemRealName ?? ref.system;
  int get playTime => row.playTime ?? 0;

  LibraryGame get forStatistics => LibraryGame(
    ref: ref,
    title: title,
    systemName: systemName,
    playTime: playTime,
    lastPlayed: row.lastPlayed,
  );

  File? cover(FileProvider files) {
    final file = File(game.getImagePath(ref.system, 'box2d', files));
    return file.existsSync() ? file : null;
  }

  File? background(FileProvider files) {
    for (final type in const ['fanarts', 'screenshots']) {
      final file = File(game.getImagePath(ref.system, type, files));
      if (file.existsSync()) return file;
    }
    return null;
  }
}

class GameLibrary {
  GameLibrary._();

  static const Set<String> _notGames = {'music', 'android'};

  static Future<List<LibraryEntry>> load() async {
    final entries = <LibraryEntry>[];
    for (final row in await GameRepository.getAllGames()) {
      final ref = GameRef.ofDatabase(row);
      if (ref == null || _notGames.contains(ref.system)) continue;
      entries.add(LibraryEntry._(row, ref));
    }
    entries.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );
    return entries;
  }

  /// Launches through the same path as the games lists, then runs
  /// [onReturn] once the game is closed.
  static Future<void> launch(
    BuildContext context,
    LibraryEntry entry, {
    required VoidCallback onReturn,
  }) async {
    final files = context.read<FileProvider>();
    final system = await SqliteService.getSystemByFolderName(entry.ref.system);
    if (!context.mounted) return;
    GamepadNavigationManager.deactivateAll();
    await launchGameWithDialog(
      context: context,
      game: entry.game,
      system: system,
      fileProvider: files,
      onGameClosed: () {
        GamepadNavigationManager.reactivate();
        onReturn();
      },
      onLaunchFailed: (failed, result) async {
        GamepadNavigationManager.reactivate();
        if (result.cancelled || !failed.mounted) return;
        notify(
          failed,
          result.errorMessage ?? 'The game could not be launched.',
          error: true,
        );
      },
    );
  }
}
