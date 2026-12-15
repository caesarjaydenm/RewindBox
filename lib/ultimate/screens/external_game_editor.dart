import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:path/path.dart' as path;

import '../data/external_game.dart';
import '../data/external_games_repository.dart';
import '../data/game_ref.dart';
import '../data/ultimate_database.dart';
import '../services/artwork_picker.dart';
import '../services/launch_providers.dart';
import '../services/play_statistics.dart';
import '../services/steam_library_service.dart';
import '../widgets/ultimate_ui.dart';

/// Adds or edits a native iOS or PC / Steam game.
class ExternalGameEditor extends StatefulWidget {
  const ExternalGameEditor({super.key, required this.system, this.game});

  final String system;
  final ExternalGame? game;

  /// Returns true when something was saved or removed.
  static Future<bool> show(
    BuildContext context, {
    required String system,
    ExternalGame? game,
  }) async =>
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ExternalGameEditor(system: system, game: game),
        ),
      ) ??
      false;

  @override
  State<ExternalGameEditor> createState() => _ExternalGameEditorState();
}

class _ExternalGameEditorState extends State<ExternalGameEditor> {
  late ExternalGame _game =
      widget.game ??
      ExternalGamesRepository.draft(system: widget.system, title: '');
  Directory? _artwork;
  bool _busy = false;

  bool get _isNew => widget.game == null;
  bool get _isPc => widget.system == ExternalSystems.pc;

  @override
  void initState() {
    super.initState();
    UltimateDatabase.subdirectory('artwork').then((directory) {
      if (mounted) setState(() => _artwork = directory);
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) notify(context, describeError(error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _text(
    String title,
    String value,
    ExternalGame Function(String text) change, {
    int maxLines = 1,
  }) async {
    final text = await promptUltimate(
      context,
      title: title,
      initial: value,
      maxLines: maxLines,
    );
    if (text != null && mounted) setState(() => _game = change(text.trim()));
  }

  Future<void> _image(String role) => _run(() async {
    final name = await ArtworkPicker.pick(_game.id, role);
    if (name == null || !mounted) return;
    setState(
      () => _game = role == 'cover'
          ? _game.copyWith(coverFile: name)
          : _game.copyWith(backgroundFile: name),
    );
  });

  Future<void> _method() async {
    final method = await pickUltimate<LaunchMethod>(
      context,
      title: 'Launch method',
      selected: _game.method,
      options: [
        for (final method in LaunchMethod.values)
          if (_isPc || method != LaunchMethod.provider)
            (
              value: method,
              label: method == LaunchMethod.provider
                  ? 'Open Steam Link'
                  : method.label,
            ),
      ],
    );
    if (method != null && mounted) {
      setState(() => _game = _game.copyWith(method: method));
    }
  }

  Future<void> _save() => _run(() async {
    final problem = LaunchPlanner.problem(_game);
    if (problem != null) throw FormatException(problem);
    var game = _game;
    if (_isNew) {
      // The library key is made from the final title.
      final named = ExternalGamesRepository.draft(
        system: widget.system,
        title: game.title,
      );
      game = named.copyWith(
        method: game.method,
        description: game.description,
        releaseYear: game.releaseYear,
        developer: game.developer,
        originalPlatform: game.originalPlatform,
        bundleId: game.bundleId,
        launchUrl: game.launchUrl,
        shortcutName: game.shortcutName,
        provider: game.provider,
        steamAppId: game.steamAppId,
        coverFile: game.coverFile,
        backgroundFile: game.backgroundFile,
        isFavorite: game.isFavorite,
        steamMinutes: game.steamMinutes,
      );
    }
    await ExternalGamesRepository.save(game);
    if (mounted) Navigator.of(context).pop(true);
  });

  Future<void> _delete() async {
    final sure = await confirmUltimate(
      context,
      title: 'Remove "${_game.title}"?',
      message:
          'The entry, its artwork and its place in collections are removed. '
          'The game itself stays installed. Its recorded sessions stay in '
          'the statistics.',
      action: 'Remove entry',
    );
    if (!sure) return;
    await _run(() async {
      await ExternalGamesRepository.delete(widget.game!);
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  File? _file(String name) {
    final directory = _artwork;
    return directory == null || name.isEmpty
        ? null
        : File(path.join(directory.path, name));
  }

  String _shown(String value) => value.isEmpty ? 'Not set' : value;

  @override
  Widget build(BuildContext context) {
    final game = _game;
    final steamMinutes = game.steamMinutes;
    return UltimatePage(
      title: _isNew
          ? (_isPc ? 'Add PC game' : 'Add iOS game')
          : 'Edit ${widget.game!.title}',
      actions: [
        UltimateButton(
          icon: Icons.check_rounded,
          label: _busy ? 'Working' : 'Save',
          onTap: _busy ? null : _save,
        ),
      ],
      child: ListView(
        children: [
          UltimateTile(
            icon: Icons.title_rounded,
            title: 'Title',
            subtitle: _shown(game.title),
            onTap: () => _text(
              'Title',
              game.title,
              (text) => _game.copyWith(title: text),
            ),
          ),
          UltimateTile(
            icon: Icons.launch_rounded,
            title: 'Launch method',
            subtitle: game.method == LaunchMethod.provider
                ? 'Open Steam Link. With a paired gaming PC, the game starts '
                      'there first.'
                : game.method.label,
            onTap: _method,
          ),
          if (game.method == LaunchMethod.shortcut)
            UltimateTile(
              icon: Icons.bolt_rounded,
              title: 'Apple Shortcut name',
              subtitle: game.shortcutName.isEmpty
                  ? 'Exact name of a shortcut whose action is "Open App"'
                  : game.shortcutName,
              onTap: () => _text(
                'Apple Shortcut name',
                game.shortcutName,
                (text) => _game.copyWith(shortcutName: text),
              ),
            ),
          if (game.method == LaunchMethod.url)
            UltimateTile(
              icon: Icons.link_rounded,
              title: 'Custom URL',
              subtitle: game.launchUrl.isEmpty
                  ? 'For example mygame:// or shortcuts://run-shortcut?name=Game'
                  : game.launchUrl,
              onTap: () => _text(
                'Custom URL',
                game.launchUrl,
                (text) => _game.copyWith(launchUrl: text),
              ),
            ),
          if (_isPc)
            UltimateTile(
              icon: Icons.tag_rounded,
              title: 'Steam App ID',
              subtitle: game.steamAppId.isEmpty
                  ? 'Needed to start the game on your PC. It is the number in '
                        'the address of its Steam store page.'
                  : game.steamAppId,
              onTap: () => _text(
                'Steam App ID',
                game.steamAppId,
                (text) => _game.copyWith(steamAppId: text),
              ),
            ),
          if (_isPc && game.steamAppId.isNotEmpty)
            UltimateTile(
              icon: Icons.cloud_download_rounded,
              title: 'Fill in from the Steam store',
              subtitle: 'Completes empty fields and artwork',
              onTap: _busy
                  ? null
                  : () => _run(() async {
                      final filled = await SteamLibraryService.withStoreDetails(
                        _game,
                      );
                      if (mounted) setState(() => _game = filled);
                    }),
            ),
          UltimateTile(
            leading: UltimateArt(
              file: _file(game.coverFile),
              width: 30.r,
              height: 40.r,
              fallback: Icons.image_rounded,
            ),
            title: 'Cover artwork',
            subtitle: game.coverFile.isEmpty ? 'Choose an image' : 'Set',
            onTap: _busy ? null : () => _image('cover'),
          ),
          UltimateTile(
            leading: UltimateArt(
              file: _file(game.backgroundFile),
              width: 48.r,
              height: 27.r,
              fallback: Icons.wallpaper_rounded,
            ),
            title: 'Background artwork',
            subtitle: game.backgroundFile.isEmpty ? 'Choose an image' : 'Set',
            onTap: _busy ? null : () => _image('background'),
          ),
          UltimateTile(
            icon: Icons.notes_rounded,
            title: 'Description',
            subtitle: _shown(game.description),
            onTap: () => _text(
              'Description',
              game.description,
              (text) => _game.copyWith(description: text),
              maxLines: 5,
            ),
          ),
          UltimateTile(
            icon: Icons.event_rounded,
            title: 'Release year',
            subtitle: _shown(game.releaseYear),
            onTap: () => _text(
              'Release year',
              game.releaseYear,
              (text) => _game.copyWith(releaseYear: text),
            ),
          ),
          UltimateTile(
            icon: Icons.groups_rounded,
            title: 'Developer',
            subtitle: _shown(game.developer),
            onTap: () => _text(
              'Developer',
              game.developer,
              (text) => _game.copyWith(developer: text),
            ),
          ),
          if (!_isPc) ...[
            UltimateTile(
              icon: Icons.history_rounded,
              title: 'Original platform',
              subtitle: _shown(game.originalPlatform),
              onTap: () => _text(
                'Original platform',
                game.originalPlatform,
                (text) => _game.copyWith(originalPlatform: text),
              ),
            ),
            UltimateTile(
              icon: Icons.fingerprint_rounded,
              title: 'Bundle identifier',
              subtitle: game.bundleId.isEmpty
                  ? 'Optional. Lets RewindBox try to open the app directly.'
                  : game.bundleId,
              onTap: () => _text(
                'Bundle identifier',
                game.bundleId,
                (text) => _game.copyWith(bundleId: text),
              ),
            ),
          ],
          if (steamMinutes != null)
            UltimateTile(
              icon: Icons.schedule_rounded,
              title: 'Playtime reported by Steam',
              subtitle:
                  '${formatPlayTime(steamMinutes * 60)}. Shown only; not '
                  'added to your totals, to avoid counting it twice.',
              onTap: () {},
            ),
          if (!_isNew)
            UltimateTile(
              icon: Icons.delete_outline_rounded,
              title: 'Remove from RewindBox',
              subtitle: 'The game itself stays installed',
              onTap: _busy ? null : _delete,
            ),
          SizedBox(height: 20.r),
        ],
      ),
    );
  }
}
