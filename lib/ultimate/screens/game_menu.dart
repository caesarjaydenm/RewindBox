import 'package:flutter/material.dart';
import 'package:neostation/repositories/game_repository.dart';

import '../data/backlog_repository.dart';
import '../data/collections_repository.dart';
import '../data/external_games_repository.dart';
import '../data/game_ref.dart';
import '../data/play_sessions_repository.dart';
import '../services/boot_animation_service.dart';
import '../services/play_statistics.dart';
import '../widgets/ultimate_ui.dart';
import 'backlog_screen.dart';
import 'boot_settings_page.dart';
import 'external_game_editor.dart';

/// Ultimate actions of one game (L3 in the games lists).
class GameMenu {
  GameMenu._();

  /// Returns true when the library row may have changed.
  static Future<bool> show(
    BuildContext context, {
    required GameRef ref,
    required String title,
  }) async {
    final added = ExternalSystems.all.contains(ref.system)
        ? (await ExternalGamesRepository.all())
              .where((game) => game.ref == ref)
              .firstOrNull
        : null;
    final backlog = await BacklogRepository.find(ref);
    if (!context.mounted) return false;
    final choice = await pickUltimate<String>(
      context,
      title: title,
      options: [
        (value: 'collections', label: 'Collections'),
        (
          value: 'backlog',
          label: backlog == null
              ? 'Backlog'
              : 'Backlog: ${backlog.status.label}',
        ),
        (value: 'boot', label: 'Boot animation'),
        if (added != null) ...[
          (value: 'time', label: 'Add playtime'),
          (value: 'edit', label: 'Edit or remove this entry'),
        ],
      ],
    );
    if (choice == null || !context.mounted) return false;
    switch (choice) {
      case 'collections':
        await _collections(context, ref, title);
        return false;
      case 'backlog':
        await BacklogEditor.show(context, ref: ref, title: title);
        return false;
      case 'boot':
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => BootChoicePage(
              scope: BootAnimationService.gameScope,
              target: ref.key,
              system: ref.system,
              title: title,
            ),
          ),
        );
        return false;
      case 'time':
        return _addTime(context, ref, title, added!.romPath);
      case 'edit':
        return ExternalGameEditor.show(
          context,
          system: ref.system,
          game: added,
        );
    }
    return false;
  }

  static Future<void> _collections(
    BuildContext context,
    GameRef ref,
    String title,
  ) async {
    final collections = await CollectionsRepository.all();
    final inside = await CollectionsRepository.containing(ref);
    if (!context.mounted) return;
    const create = '';
    final id = await pickUltimate<String>(
      context,
      title: 'Collections of $title',
      options: [
        (value: create, label: 'New collection'),
        for (final collection in collections)
          (
            value: collection.id,
            label: inside.contains(collection.id)
                ? 'Remove from ${collection.name}'
                : 'Add to ${collection.name}',
          ),
      ],
    );
    if (id == null || !context.mounted) return;
    try {
      if (id == create) {
        final name = await promptUltimate(context, title: 'New collection');
        if (name == null) return;
        final created = await CollectionsRepository.create(name);
        await CollectionsRepository.add(created, ref, title);
      } else if (inside.contains(id)) {
        await CollectionsRepository.remove(id, ref);
      } else {
        await CollectionsRepository.add(id, ref, title);
      }
      if (context.mounted) notify(context, 'Collections updated.');
    } catch (error) {
      if (context.mounted) notify(context, describeError(error), error: true);
    }
  }

  static Future<bool> _addTime(
    BuildContext context,
    GameRef ref,
    String title,
    String romPath,
  ) async {
    final minutes = await pickUltimate<int>(
      context,
      title: 'Add playtime to $title',
      options: [
        for (final minutes in const [5, 15, 30, 60, 120, 180, 240, 360])
          (value: minutes, label: formatPlayTime(minutes * 60)),
      ],
    );
    if (minutes == null) return false;
    final seconds = minutes * 60;
    await PlaySessionsRepository.addManual(
      ref: ref,
      title: title,
      seconds: seconds,
      endedAt: DateTime.now(),
    );
    await GameRepository.updatePlayTime(romPath, seconds);
    return true;
  }
}
