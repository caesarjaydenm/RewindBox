import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:neostation/providers/file_provider.dart';
import 'package:provider/provider.dart';

import '../data/game_ref.dart';
import '../data/playtime_ledger.dart';
import '../services/game_library.dart';
import '../services/play_statistics.dart';
import '../widgets/ultimate_ui.dart';

/// Sets the total playtime of one game. Returns true when it was changed.
Future<bool> editPlaytime(
  BuildContext context, {
  required GameRef ref,
  required String title,
  int? seconds,
}) async {
  var total = seconds;
  if (total == null) {
    total = 0;
    for (final game in await GameLibrary.load()) {
      if (game.ref == ref && game.playTime > total!) total = game.playTime;
    }
  }
  if (!context.mounted) return false;
  final minutes = await showDialog<int>(
    context: context,
    builder: (_) => _PlaytimeDialog(title: title, minutes: total! ~/ 60),
  );
  if (minutes == null || minutes == total! ~/ 60) return false;
  await PlaytimeLedger.set(ref, minutes * 60);
  return true;
}

class _PlaytimeDialog extends StatefulWidget {
  const _PlaytimeDialog({required this.title, required this.minutes});
  final String title;
  final int minutes;

  @override
  State<_PlaytimeDialog> createState() => _PlaytimeDialogState();
}

class _PlaytimeDialogState extends State<_PlaytimeDialog> {
  late int _minutes = widget.minutes;

  @override
  Widget build(BuildContext context) => UltimateNavScope(
    child: Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: 40.r, vertical: 16.r),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 420.r),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(16.r),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Total playtime of ${widget.title}',
                style: TextStyle(fontSize: 14.r, fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 10.r),
              Center(
                child: Text(
                  formatPlayTime(_minutes * 60),
                  style: TextStyle(fontSize: 26.r, fontWeight: FontWeight.w700),
                ),
              ),
              SizedBox(height: 10.r),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 6.r,
                runSpacing: 6.r,
                children: [
                  for (final (step, label) in const [
                    (-600, '10 h'),
                    (-60, '1 h'),
                    (-10, '10 min'),
                    (-1, '1 min'),
                    (1, '1 min'),
                    (10, '10 min'),
                    (60, '1 h'),
                    (600, '10 h'),
                  ])
                    UltimateButton(
                      icon: step < 0 ? Icons.remove_rounded : Icons.add_rounded,
                      label: label,
                      onTap: () => setState(
                        () => _minutes = (_minutes + step).clamp(0, 6000000),
                      ),
                    ),
                ],
              ),
              SizedBox(height: 12.r),
              UltimateTile(
                icon: Icons.check_rounded,
                title: 'Save',
                onTap: () => Navigator.of(context).pop(_minutes),
              ),
              UltimateTile(
                icon: Icons.close_rounded,
                title: 'Cancel',
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Every game with its total, most played first.
class PlaytimesPage extends StatefulWidget {
  const PlaytimesPage({super.key});

  @override
  State<PlaytimesPage> createState() => _PlaytimesPageState();
}

class _PlaytimesPageState extends State<PlaytimesPage> {
  List<LibraryEntry>? _games;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final games = await GameLibrary.load()
      ..sort((a, b) {
        final order = b.playTime.compareTo(a.playTime);
        return order != 0
            ? order
            : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
    if (mounted) setState(() => _games = games);
  }

  @override
  Widget build(BuildContext context) {
    final all = _games;
    final filter = _filter.toLowerCase();
    final games = [
      for (final game in all ?? const <LibraryEntry>[])
        if (filter.isEmpty || game.title.toLowerCase().contains(filter)) game,
    ];
    final files = context.read<FileProvider>();
    return UltimatePage(
      title: 'Edit playtime',
      actions: [
        UltimateButton(
          icon: Icons.search_rounded,
          label: _filter.isEmpty ? 'Find a game' : _filter,
          onTap: () async {
            final text = await promptUltimate(
              context,
              title: 'Find a game',
              initial: _filter,
            );
            if (text != null && mounted) setState(() => _filter = text.trim());
          },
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
                return UltimateTile(
                  leading: UltimateArt(
                    file: game.cover(files),
                    width: 28.r,
                    height: 36.r,
                  ),
                  title: game.title,
                  subtitle: game.systemName,
                  trailing: Text(
                    formatPlayTime(game.playTime),
                    style: TextStyle(fontSize: 12.r),
                  ),
                  onTap: () async {
                    if (await editPlaytime(
                      context,
                      ref: game.ref,
                      title: game.title,
                      seconds: game.playTime,
                    )) {
                      await _load();
                    }
                  },
                );
              },
            ),
    );
  }
}
