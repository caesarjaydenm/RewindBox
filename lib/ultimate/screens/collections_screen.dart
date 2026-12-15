import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:neostation/providers/file_provider.dart';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';

import '../data/collections_repository.dart';
import '../data/ultimate_database.dart';
import '../services/artwork_picker.dart';
import '../services/game_library.dart';
import '../widgets/backlog_widgets.dart';
import '../widgets/ultimate_ui.dart';
import 'game_menu.dart';
import 'game_picker.dart';

/// The collections, as a top-level tab or opened from the console menu.
class CollectionsScreen extends StatefulWidget {
  const CollectionsScreen({super.key, this.asPage = false});

  final bool asPage;

  @override
  State<CollectionsScreen> createState() => _CollectionsScreenState();
}

class _CollectionsScreenState extends State<CollectionsScreen> {
  List<GameCollection>? _collections;
  String _artwork = '';

  /// Covers of the first games, for collections without artwork.
  Map<String, List<File>> _covers = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final collections = await CollectionsRepository.all();
    final artwork = await UltimateDatabase.subdirectory('artwork');
    if (!mounted) return;
    final files = context.read<FileProvider>();
    final games = {
      for (final game in await GameLibrary.load()) game.ref: game,
    };
    final covers = <String, List<File>>{};
    for (final collection in collections) {
      if (collection.artworkFile.isNotEmpty) continue;
      covers[collection.id] = [
        for (final entry in await CollectionsRepository.entries(collection.id))
          ?games[entry.ref]?.cover(files),
      ].take(4).toList();
    }
    if (!mounted) return;
    setState(() {
      _collections = collections;
      _artwork = artwork.path;
      _covers = covers;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      await _load();
    } catch (error) {
      if (mounted) notify(context, describeError(error), error: true);
    }
  }

  Future<void> _create() async {
    final name = await promptUltimate(context, title: 'New collection');
    if (name != null) await _run(() => CollectionsRepository.create(name));
  }

  Future<void> _open(GameCollection collection) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => CollectionPage(collection)),
    );
    if (mounted) await _load();
  }

  Future<void> _options(GameCollection collection) async {
    final choice = await pickUltimate<String>(
      context,
      title: collection.name,
      options: [
        (value: 'pin', label: collection.pinned ? 'Unpin' : 'Pin to the top'),
        (value: 'rename', label: 'Rename'),
        (value: 'art', label: 'Choose artwork'),
        if (collection.artworkFile.isNotEmpty)
          (value: 'no_art', label: 'Remove artwork'),
        (value: 'up', label: 'Move earlier'),
        (value: 'down', label: 'Move later'),
        (value: 'delete', label: 'Delete collection'),
      ],
    );
    if (choice == null || !mounted) return;
    final id = collection.id;
    switch (choice) {
      case 'pin':
        await _run(
          () => CollectionsRepository.setPinned(id, !collection.pinned),
        );
      case 'rename':
        final name = await promptUltimate(
          context,
          title: 'Rename collection',
          initial: collection.name,
        );
        if (name != null) {
          await _run(() => CollectionsRepository.rename(id, name));
        }
      case 'art':
        await _run(() async {
          final file = await ArtworkPicker.pick(id, 'collection');
          if (file != null) await CollectionsRepository.setArtwork(id, file);
        });
      case 'no_art':
        await _run(() => CollectionsRepository.setArtwork(id, ''));
      case 'up':
        await _run(() => CollectionsRepository.move(id, -1));
      case 'down':
        await _run(() => CollectionsRepository.move(id, 1));
      case 'delete':
        final sure = await confirmUltimate(
          context,
          title: 'Delete "${collection.name}"?',
          message: 'Only the collection is deleted. Its games stay in the '
              'library.',
          action: 'Delete collection',
        );
        if (sure) await _run(() => CollectionsRepository.delete(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final actions = [
      UltimateButton(
        icon: Icons.add_rounded,
        label: 'New collection',
        onTap: _create,
      ),
    ];
    return widget.asPage
        ? UltimatePage(title: 'Collections', actions: actions, child: _content())
        : UltimateTabHost(
            title: 'Collections',
            actions: actions,
            child: _content(),
          );
  }

  Widget _content() {
    final collections = _collections;
    if (collections == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (collections.isEmpty) {
      return const UltimateEmpty(
        'Group games from any platform. Create a collection, then add '
        'games to it here or from a games list with L3.',
      );
    }
    return GridView.builder(
      padding: EdgeInsets.only(bottom: 24.r),
      gridDelegate: coverGrid(width: 170, ratio: 1.02),
      itemCount: collections.length,
      itemBuilder: (context, index) => _card(collections[index]),
    );
  }

  Widget _card(GameCollection collection) {
    final count = collection.gameCount;
    final covers = _covers[collection.id] ?? const <File>[];
    final Widget art;
    if (collection.artworkFile.isNotEmpty || covers.length < 2) {
      art = Poster(
        file: collection.artworkFile.isNotEmpty
            ? File(path.join(_artwork, collection.artworkFile))
            : covers.firstOrNull,
        title: collection.name,
        cacheWidth: 520,
      );
    } else {
      art = Row(
        children: [
          for (final cover in covers)
            Expanded(
              child: Poster(
                file: cover,
                title: collection.name,
                showTitle: false,
              ),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: FocusFrame(
            lift: 1.03,
            radius: 14.r,
            label: '${collection.name}, $count games',
            onTap: () => _open(collection),
            onLongPress: () => _options(collection),
            child: Stack(
              fit: StackFit.expand,
              children: [
                art,
                if (collection.pinned)
                  Positioned(
                    right: 6.r,
                    top: 6.r,
                    child: CircleAvatar(
                      radius: 10.r,
                      backgroundColor: Colors.black54,
                      child: Icon(
                        Icons.push_pin_rounded,
                        size: 12.r,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SizedBox(height: 5.r),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    collection.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.r,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    count == 1 ? '1 game' : '$count games',
                    style: TextStyle(fontSize: 10.r),
                  ),
                ],
              ),
            ),
            FocusFrame(
              radius: 14.r,
              label: 'Options of ${collection.name}',
              onTap: () => _options(collection),
              child: Padding(
                padding: EdgeInsets.all(5.r),
                child: Icon(Icons.more_horiz_rounded, size: 16.r),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class CollectionPage extends StatefulWidget {
  const CollectionPage(this.collection, {super.key});
  final GameCollection collection;

  @override
  State<CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends State<CollectionPage> {
  List<({CollectionEntry entry, LibraryEntry? game})>? _rows;
  late CollectionSort _sort = widget.collection.sort;

  String get _id => widget.collection.id;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final entries = await CollectionsRepository.entries(_id);
    final games = {
      for (final game in await GameLibrary.load()) game.ref: game,
    };
    if (!mounted) return;
    setState(
      () => _rows = _sorted([
        for (final entry in entries) (entry: entry, game: games[entry.ref]),
      ]),
    );
  }

  List<({CollectionEntry entry, LibraryEntry? game})> _sorted(
    List<({CollectionEntry entry, LibraryEntry? game})> rows,
  ) {
    String title(({CollectionEntry entry, LibraryEntry? game}) row) =>
        (row.game?.title ?? row.entry.title).toLowerCase();
    return rows..sort((a, b) {
      final order = switch (_sort) {
        CollectionSort.manual => a.entry.position.compareTo(b.entry.position),
        CollectionSort.title => 0,
        CollectionSort.system => (a.game?.systemName ?? a.entry.ref.system)
            .compareTo(b.game?.systemName ?? b.entry.ref.system),
        CollectionSort.added => b.entry.addedAt.compareTo(a.entry.addedAt),
        CollectionSort.played => (b.game?.row.lastPlayed ?? DateTime(0))
            .compareTo(a.game?.row.lastPlayed ?? DateTime(0)),
        CollectionSort.playTime => (b.game?.playTime ?? 0).compareTo(
          a.game?.playTime ?? 0,
        ),
      };
      return order != 0 ? order : title(a).compareTo(title(b));
    });
  }

  Future<void> _add() async {
    final chosen = await GamePicker.show(
      context,
      title: 'Add to ${widget.collection.name}',
      exclude: {
        for (final row
            in _rows ?? const <({CollectionEntry entry, LibraryEntry? game})>[])
          row.entry.ref,
      },
    );
    for (final game in chosen ?? const <LibraryEntry>[]) {
      await CollectionsRepository.add(_id, game.ref, game.title);
    }
    if (chosen != null && mounted) await _load();
  }

  Future<void> _chooseSort() async {
    final sort = await pickUltimate<CollectionSort>(
      context,
      title: 'Sort games',
      selected: _sort,
      options: [
        for (final sort in CollectionSort.values)
          (value: sort, label: sort.label),
      ],
    );
    if (sort == null) return;
    await CollectionsRepository.setSort(_id, sort);
    _sort = sort;
    if (mounted) await _load();
  }

  Future<void> _move(int index, int step) async {
    final rows = _rows!;
    final target = index + step;
    if (target < 0 || target >= rows.length) return;
    final order = [for (final row in rows) row.entry.ref];
    order.insert(target, order.removeAt(index));
    await CollectionsRepository.reorder(_id, order);
    if (mounted) await _load();
  }

  Future<void> _options(int index) async {
    final row = _rows![index];
    final game = row.game;
    final choice = await pickUltimate<String>(
      context,
      title: game?.title ?? row.entry.title,
      options: [
        if (game != null) (value: 'menu', label: 'Game options'),
        if (_sort == CollectionSort.manual) ...[
          (value: 'up', label: 'Move earlier'),
          (value: 'down', label: 'Move later'),
        ],
        (value: 'remove', label: 'Remove from this collection'),
      ],
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'menu':
        await GameMenu.show(context, ref: game!.ref, title: game.title);
        if (mounted) await _load();
      case 'up':
        await _move(index, -1);
      case 'down':
        await _move(index, 1);
      case 'remove':
        await CollectionsRepository.remove(_id, row.entry.ref);
        if (mounted) await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final files = context.read<FileProvider>();
    return UltimatePage(
      title: widget.collection.name,
      actions: [
        UltimateButton(
          icon: Icons.sort_rounded,
          label: _sort.label,
          onTap: _chooseSort,
        ),
        UltimateButton(
          icon: Icons.add_rounded,
          label: 'Add games',
          onTap: _add,
        ),
      ],
      child: rows == null
          ? const Center(child: CircularProgressIndicator())
          : rows.isEmpty
          ? const UltimateEmpty('This collection has no games yet.')
          : ListView.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index];
                final game = row.game;
                return Row(
                  children: [
                    Expanded(
                      child: UltimateTile(
                        leading: UltimateArt(
                          file: game?.cover(files),
                          width: 32.r,
                          height: 42.r,
                        ),
                        title: game?.title ?? row.entry.title,
                        subtitle:
                            game?.systemName ??
                            '${row.entry.ref.system} · not in the library',
                        onTap: game == null
                            ? null
                            : () => GameLibrary.launch(
                                context,
                                game,
                                onReturn: () {
                                  if (mounted) unawaited(_load());
                                },
                              ),
                        onLongPress: () => _options(index),
                      ),
                    ),
                    SizedBox(width: 6.r),
                    UltimateButton(
                      icon: Icons.more_horiz_rounded,
                      label: 'Options',
                      onTap: () => _options(index),
                    ),
                  ],
                );
              },
            ),
    );
  }
}
