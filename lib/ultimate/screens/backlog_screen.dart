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
import '../widgets/backlog_widgets.dart';
import '../widgets/ultimate_ui.dart';
import 'game_picker.dart';
import 'playtime_editor.dart';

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
  bool _wishlist = false;

  static const List<BacklogStatus> _order = [
    BacklogStatus.inProgress,
    BacklogStatus.planned,
    BacklogStatus.notStarted,
    BacklogStatus.completed,
    BacklogStatus.replaying,
    BacklogStatus.dropped,
    BacklogStatus.ignored,
  ];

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

  /// Entries of each filter; the wishlist is apart from the library.
  List<BacklogEntry> _shown(List<BacklogEntry> entries) => [
    for (final entry in entries)
      if (_wishlist
          ? entry.isWishlist
          : !entry.isWishlist && (_filter == null || entry.status == _filter))
        entry,
  ];

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    return UltimateTabHost(
      title: 'Backlog',
      actions: [
        UltimateButton(
          icon: Icons.casino_rounded,
          label: 'Pick for me',
          onTap: _suggest,
        ),
        UltimateButton(
          icon: Icons.bookmark_add_rounded,
          label: 'Add a wish',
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
          : entries.isEmpty
          ? const UltimateEmpty(
              'Track what you are playing, what comes next and what you '
              'finished. Games move to "Playing" when you launch them.',
            )
          : _content(entries),
    );
  }

  Widget _content(List<BacklogEntry> entries) {
    final files = context.read<FileProvider>();
    final owned = [
      for (final entry in entries)
        if (!entry.isWishlist) entry,
    ];
    final counts = <BacklogStatus, int>{};
    for (final entry in owned) {
      counts[entry.status] = (counts[entry.status] ?? 0) + 1;
    }
    final wishes = entries.length - owned.length;
    final playing = [
      for (final entry in owned)
        if (entry.status == BacklogStatus.inProgress ||
            entry.status == BacklogStatus.replaying)
          entry,
    ];
    final shown = _shown(entries);
    final done = counts[BacklogStatus.completed] ?? 0;
    final total = owned.length - (counts[BacklogStatus.ignored] ?? 0);
    final everything = _filter == null && !_wishlist;
    return CustomScrollView(
      slivers: [
        if (total > 0)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: 10.r),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$done of $total completed · '
                    '${(100 * done / total).round()}%',
                    style: TextStyle(fontSize: 11.r),
                  ),
                  SizedBox(height: 6.r),
                  StatusBar(counts),
                ],
              ),
            ),
          ),
        if (everything && playing.isNotEmpty) ...[
          const SliverToBoxAdapter(child: PartTitle('Keep playing')),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 112.r,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: playing.length,
                separatorBuilder: (_, _) => SizedBox(width: 10.r),
                itemBuilder: (context, index) {
                  final entry = playing[index];
                  final game = _games[entry.ref];
                  final played = game?.playTime ?? 0;
                  return NowPlayingCard(
                    title: entry.title,
                    subtitle: [
                      game?.systemName ?? 'Not installed',
                      if (played > 0) formatPlayTime(played),
                    ].join(' · '),
                    status: entry.status,
                    cover: game?.cover(files),
                    background: game?.background(files),
                    onTap: () => _edit(entry),
                  );
                },
              ),
            ),
          ),
        ],
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 12.r),
            child: Wrap(
              spacing: 6.r,
              runSpacing: 6.r,
              children: [
                StatusChip(
                  label: 'All',
                  icon: Icons.apps_rounded,
                  color: Theme.of(context).colorScheme.primary,
                  count: owned.length,
                  selected: everything,
                  onTap: () => setState(() {
                    _filter = null;
                    _wishlist = false;
                  }),
                ),
                for (final status in _order)
                  if ((counts[status] ?? 0) > 0 || _filter == status)
                    StatusChip(
                      label: status.label,
                      icon: status.icon,
                      color: status.color,
                      count: counts[status] ?? 0,
                      selected: !_wishlist && _filter == status,
                      onTap: () => setState(() {
                        _filter = status;
                        _wishlist = false;
                      }),
                    ),
                if (wishes > 0 || _wishlist)
                  StatusChip(
                    label: 'Wishlist',
                    icon: Icons.favorite_rounded,
                    color: const Color(0xFFE58CFF),
                    count: wishes,
                    selected: _wishlist,
                    onTap: () => setState(() => _wishlist = true),
                  ),
              ],
            ),
          ),
        ),
        if (shown.isEmpty)
          const SliverToBoxAdapter(child: UltimateEmpty('Nothing here yet.'))
        else
          SliverGrid.builder(
            gridDelegate: coverGrid(),
            itemCount: shown.length,
            itemBuilder: (context, index) {
              final entry = shown[index];
              final game = _games[entry.ref];
              final played = game?.playTime ?? 0;
              return BacklogCard(
                cover: game?.cover(files),
                title: entry.title,
                status: entry.status,
                rating: entry.rating,
                footnote: entry.isWishlist
                    ? 'Wishlist'
                    : [
                        game?.systemName ?? 'Not installed',
                        if (played > 0) formatPlayTime(played),
                      ].join(' · '),
                onTap: () => _edit(entry),
              );
            },
          ),
        SliverToBoxAdapter(child: SizedBox(height: 24.r)),
      ],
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
  LibraryEntry? _game;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final entry = await BacklogRepository.find(widget.gameRef);
    final game = (await GameLibrary.load())
        .where((game) => game.ref == widget.gameRef)
        .firstOrNull;
    if (!mounted) return;
    setState(() {
      _entry = entry;
      _game = game;
    });
  }

  Future<void> _setStatus(BacklogStatus status) async {
    await BacklogRepository.setStatus(widget.gameRef, widget.title, status);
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
    final game = _game;
    final started = entry?.dates.startedAt;
    final completed = entry?.dates.completedAt;
    final play = widget.onPlay;
    final files = context.read<FileProvider>();
    final cover = game?.cover(files);
    return UltimatePage(
      title: 'Backlog',
      child: ListView(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16.r),
            child: SizedBox(
              height: 150.r,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Poster(
                    file: game?.background(files) ?? cover,
                    title: widget.title,
                    cacheWidth: 1400,
                    showTitle: false,
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xE6000000), Color(0x40000000)],
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.all(14.r),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10.r),
                          child: AspectRatio(
                            aspectRatio: 0.72,
                            child: Poster(file: cover, title: widget.title),
                          ),
                        ),
                        SizedBox(width: 14.r),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 20.r,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              SizedBox(height: 4.r),
                              Text(
                                [
                                  if (game != null) ...[
                                    game.systemName,
                                    formatPlayTime(game.playTime),
                                  ] else
                                    'Not in the library',
                                  if (started != null)
                                    'Started ${_date(started)}',
                                  if (completed != null)
                                    'Finished ${_date(completed)}',
                                ].join(' · '),
                                style: TextStyle(
                                  fontSize: 11.r,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (play != null)
                          UltimateButton(
                            icon: Icons.play_arrow_rounded,
                            label: 'Play',
                            onTap: () {
                              Navigator.of(context).pop();
                              play();
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const PartTitle('Status'),
          Wrap(
            spacing: 6.r,
            runSpacing: 6.r,
            children: [
              for (final status in _BacklogScreenState._order)
                StatusChip(
                  label: status.label,
                  icon: status.icon,
                  color: status.color,
                  selected: entry?.status == status,
                  onTap: () => _setStatus(status),
                ),
            ],
          ),
          if (entry != null) ...[
            const PartTitle('Rating'),
            RatingRow(
              rating: entry.rating,
              onChanged: (rating) async {
                await BacklogRepository.setRating(entry, rating);
                await _load();
              },
            ),
            SizedBox(height: 12.r),
            UltimateTile(
              icon: Icons.notes_rounded,
              title: 'Notes',
              subtitle: entry.notes.isEmpty ? 'None' : entry.notes,
              onTap: () => _note(entry),
            ),
          ] else
            SizedBox(height: 12.r),
          if (game != null)
            UltimateTile(
              icon: Icons.timer_rounded,
              title: 'Edit playtime',
              subtitle: formatPlayTime(game.playTime),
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
            ),
          if (entry != null)
            UltimateTile(
              icon: Icons.remove_circle_outline_rounded,
              title: 'Remove from the backlog',
              subtitle: entry.isWishlist ? '' : 'The game stays in the library.',
              onTap: () async {
                await BacklogRepository.remove(widget.gameRef);
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
        ],
      ),
    );
  }
}
