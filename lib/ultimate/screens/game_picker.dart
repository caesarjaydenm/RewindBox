import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:neostation/providers/file_provider.dart';
import 'package:provider/provider.dart';

import '../data/game_ref.dart';
import '../services/game_library.dart';
import '../widgets/ultimate_ui.dart';

/// Multiple selection over the whole library, with a title filter.
class GamePicker extends StatefulWidget {
  const GamePicker({super.key, required this.title, this.exclude = const {}});

  final String title;
  final Set<GameRef> exclude;

  static Future<List<LibraryEntry>?> show(
    BuildContext context, {
    required String title,
    Set<GameRef> exclude = const {},
  }) => Navigator.of(context).push<List<LibraryEntry>>(
    MaterialPageRoute(
      builder: (_) => GamePicker(title: title, exclude: exclude),
    ),
  );

  @override
  State<GamePicker> createState() => _GamePickerState();
}

class _GamePickerState extends State<GamePicker> {
  List<LibraryEntry>? _games;
  final Set<GameRef> _chosen = {};
  String _filter = '';

  @override
  void initState() {
    super.initState();
    GameLibrary.load().then((games) {
      if (!mounted) return;
      setState(
        () => _games = [
          for (final game in games)
            if (!widget.exclude.contains(game.ref)) game,
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final all = _games;
    final filter = _filter.toLowerCase();
    final games = [
      for (final game in all ?? const <LibraryEntry>[])
        if (filter.isEmpty ||
            game.title.toLowerCase().contains(filter) ||
            game.systemName.toLowerCase().contains(filter))
          game,
    ];
    final files = context.read<FileProvider>();
    return UltimatePage(
      title: widget.title,
      actions: [
        UltimateButton(
          icon: Icons.search_rounded,
          label: _filter.isEmpty ? 'Filter' : _filter,
          onTap: () async {
            final text = await promptUltimate(
              context,
              title: 'Filter by title or platform',
              initial: _filter,
            );
            if (text != null && mounted) setState(() => _filter = text.trim());
          },
        ),
        UltimateButton(
          icon: Icons.check_rounded,
          label: 'Add ${_chosen.length}',
          onTap: _chosen.isEmpty
              ? null
              : () => Navigator.of(context).pop([
                  for (final game in all ?? const <LibraryEntry>[])
                    if (_chosen.contains(game.ref)) game,
                ]),
        ),
      ],
      child: all == null
          ? const Center(child: CircularProgressIndicator())
          : games.isEmpty
          ? const UltimateEmpty('No games to show.')
          : ListView.builder(
              itemCount: games.length,
              itemBuilder: (context, index) {
                final game = games[index];
                final chosen = _chosen.contains(game.ref);
                return UltimateTile(
                  leading: UltimateArt(
                    file: game.cover(files),
                    width: 28.r,
                    height: 36.r,
                  ),
                  title: game.title,
                  subtitle: game.systemName,
                  selected: chosen,
                  trailing: Icon(
                    chosen
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 18.r,
                  ),
                  onTap: () => setState(
                    () => chosen
                        ? _chosen.remove(game.ref)
                        : _chosen.add(game.ref),
                  ),
                );
              },
            ),
    );
  }
}
