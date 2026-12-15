import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:neostation/providers/file_provider.dart';
import 'package:provider/provider.dart';

import '../data/backlog_repository.dart';
import '../data/backlog_status.dart';
import '../data/game_ref.dart';
import '../services/game_library.dart';
import '../services/play_statistics.dart';
import '../widgets/ultimate_ui.dart';
import 'game_picker.dart';

/// Backlog manager. The status model and its date rules come from Tonkatsu
/// Box (MIT, see `backlog_status.dart`).
class BacklogScreen extends StatefulWidget {
  const BacklogScreen({super.key});

  @override
  State<BacklogScreen> createState() => _BacklogScreenState();
}

class _BacklogScreenState extends State<BacklogScreen> {
  List<BacklogEntry>? _entries;
  Map<GameRef, LibraryEntry> _games = const {};
  BacklogStatus? _filter;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final entries = await BacklogRepository.all();
    final games = await GameLibrary.load();
    if (!mounted) return;
    setState(() {
      _games = {for (final game in games) game.ref: game};
      _entries = entries
        ..sort((a, b) {
          final order = a.status.sortPriority.compareTo(b.status.sortPriority);
          return order != 0
              ? order
              : a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
    });
  }

  Future<void> _add() async {
    final chosen = await GamePicker.show(
      context,
      title: 'Add to the backlog',
      exclude: {
        for (final entry in _entries ?? const <BacklogEntry>[]) entry.ref,
      },
    );
    for (final game in chosen ?? const <LibraryEntry>[]) {
      await BacklogRepository.setStatus(
        game.ref,
        game.title,
        BacklogStatus.notStarted,
      );
    }
    if (chosen != null && mounted) await _load();
  }

  Future<void> _wish() async {
    final title = await promptUltimate(
      context,
      title: 'Game you want but do not have yet',
    );
    if (title == null) return;
    try {
      await BacklogRepository.addWish(title);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) notify(context, describeError(error), error: true);
    }
  }

  Future<void> _chooseFilter() async {
    const everything = 'all';
    final choice = await pickUltimate<String>(
      context,
      title: 'Show',
      selected: _filter?.value ?? everything,
      options: [
        (value: everything, label: 'Everything'),
        for (final status in BacklogStatus.values)
          (value: status.value, label: status.label),
      ],
    );
    if (choice == null || !mounted) return;
    setState(() => _filter = BacklogStatus.tryParse(choice));
  }

  /// Picks an unfinished game at random, for when nothing stands out.
  Future<void> _suggest() async {
    final candidates = [
      for (final entry in _entries ?? const <BacklogEntry>[])
        if (_games.containsKey(entry.ref) &&
            (entry.status == BacklogStatus.notStarted ||
                entry.status == BacklogStatus.planned ||
                entry.status == BacklogStatus.inProgress))
          entry,
    ]..shuffle();
    if (candidates.isEmpty) {
      notify(context, 'No unfinished library game in the backlog.');
      return;
    }
    final entry = candidates.first;
    final play = await confirmUltimate(
      context,
      title: 'How about ${entry.title}?',
      message: _games[entry.ref]!.systemName,
      action: 'Play it now',
    );
    if (play && mounted) _play(entry);
  }

  void _play(BacklogEntry entry) {
    final game = _games[entry.ref];
    if (game == null) return;
    unawaited(
      GameLibrary.launch(
        context,
        game,
        onReturn: () {
          if (mounted) unawaited(_load());
        },
      ),
    );
  }

  Future<void> _edit(BacklogEntry entry) async {
    await BacklogEditor.show(
      context,
      ref: entry.ref,
      title: entry.title,
      onPlay: _games.containsKey(entry.ref) ? () => _play(entry) : null,
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final shown = [
      for (final entry in entries ?? const <BacklogEntry>[])
        if (_filter == null || entry.status == _filter) entry,
    ];
    final files = context.read<FileProvider>();
    final done = (entries ?? const <BacklogEntry>[])
        .where((entry) => entry.status == BacklogStatus.completed)
        .length;
    return UltimateTabHost(
      title: entries == null || entries.isEmpty
          ? 'Backlog'
          : 'Backlog · $done of ${entries.length} completed',
      actions: [
        UltimateButton(
          icon: Icons.filter_list_rounded,
          label: _filter?.label ?? 'Everything',
          onTap: _chooseFilter,
        ),
        UltimateButton(
          icon: Icons.casino_rounded,
          label: 'Pick for me',
          onTap: _suggest,
        ),
        UltimateButton(
          icon: Icons.bookmark_add_rounded,
          label: 'Wishlist',
          onTap: _wish,
        ),
        UltimateButton(
          icon: Icons.add_rounded,
          label: 'Add games',
          onTap: _add,
        ),
      ],
      child: entries == null
          ? const Center(child: CircularProgressIndicator())
          : shown.isEmpty
          ? UltimateEmpty(
              entries.isEmpty
                  ? 'Track what you are playing, what comes next and what you '
                        'finished. Games move to "Playing" when you launch '
                        'them.'
                  : 'No game with this status.',
            )
          : ListView.builder(
              itemCount: shown.length,
              itemBuilder: (context, index) {
                final entry = shown[index];
                final game = _games[entry.ref];
                final played = game?.playTime ?? 0;
                return UltimateTile(
                  leading: UltimateArt(
                    file: game?.cover(files),
                    width: 32.r,
                    height: 42.r,
                    fallback: entry.isWishlist
                        ? Icons.bookmark_rounded
                        : Icons.sports_esports_rounded,
                  ),
                  title: entry.title,
                  subtitle: [
                    if (entry.isWishlist)
                      'Wishlist'
                    else
                      game?.systemName ?? '${entry.ref.system} · not installed',
                    entry.status.label,
                    if (played > 0) formatPlayTime(played),
                    if (entry.rating != null) '${entry.rating}/10',
                  ].join(' · '),
                  onTap: () => _edit(entry),
                );
              },
            ),
    );
  }
}

/// Status, rating and notes of one game; also opened from the game menu.
class BacklogEditor extends StatefulWidget {
  const BacklogEditor({
    super.key,
    required this.gameRef,
    required this.title,
    this.onPlay,
  });

  final GameRef gameRef;
  final String title;
  final VoidCallback? onPlay;

  static Future<void> show(
    BuildContext context, {
    required GameRef ref,
    required String title,
    VoidCallback? onPlay,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) =>
          BacklogEditor(gameRef: ref, title: title, onPlay: onPlay),
    ),
  );

  @override
  State<BacklogEditor> createState() => _BacklogEditorState();
}

class _BacklogEditorState extends State<BacklogEditor> {
  BacklogEntry? _entry;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final entry = await BacklogRepository.find(widget.gameRef);
    if (mounted) setState(() => _entry = entry);
  }

  Future<void> _setStatus(BacklogStatus status) async {
    await BacklogRepository.setStatus(widget.gameRef, widget.title, status);
    await _load();
  }

  Future<void> _rate(BacklogEntry entry) async {
    final rating = await pickUltimate<int>(
      context,
      title: 'Rating',
      selected: entry.rating ?? 0,
      options: [
        (value: 0, label: 'No rating'),
        for (var value = 10; value >= 1; value--)
          (value: value, label: '$value'),
      ],
    );
    if (rating == null) return;
    await BacklogRepository.setRating(entry, rating == 0 ? null : rating);
    await _load();
  }

  Future<void> _note(BacklogEntry entry) async {
    final notes = await promptUltimate(
      context,
      title: 'Notes',
      initial: entry.notes,
      maxLines: 5,
    );
    if (notes == null) return;
    await BacklogRepository.setNotes(entry, notes);
    await _load();
  }

  static String _date(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final entry = _entry;
    final started = entry?.dates.startedAt;
    final completed = entry?.dates.completedAt;
    final play = widget.onPlay;
    return UltimatePage(
      title: widget.title,
      child: ListView(
        children: [
          if (play != null)
            UltimateTile(
              icon: Icons.play_arrow_rounded,
              title: 'Play',
              onTap: () {
                Navigator.of(context).pop();
                play();
              },
            ),
          for (final status in BacklogStatus.values)
            UltimateTile(
              icon: entry?.status == status
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              title: status.label,
              selected: entry?.status == status,
              onTap: () => _setStatus(status),
            ),
          if (entry != null) ...[
            if (started != null || completed != null)
              Padding(
                padding: EdgeInsets.only(bottom: 8.r),
                child: Text(
                  [
                    if (started != null) 'Started ${_date(started)}',
                    if (completed != null) 'Finished ${_date(completed)}',
                  ].join(' · '),
                  style: TextStyle(fontSize: 11.r),
                ),
              ),
            UltimateTile(
              icon: Icons.star_rounded,
              title: 'Rating',
              subtitle: entry.rating == null
                  ? 'Not rated'
                  : '${entry.rating}/10',
              onTap: () => _rate(entry),
            ),
            UltimateTile(
              icon: Icons.notes_rounded,
              title: 'Notes',
              subtitle: entry.notes.isEmpty ? 'None' : entry.notes,
              onTap: () => _note(entry),
            ),
            UltimateTile(
              icon: Icons.remove_circle_outline_rounded,
              title: 'Remove from the backlog',
              subtitle: 'The game stays in the library.',
              onTap: () async {
                await BacklogRepository.remove(widget.gameRef);
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
          ],
        ],
      ),
    );
  }
}
