import 'game_ref.dart';
import 'ultimate_database.dart';

enum CollectionSort {
  manual('manual', 'Custom order'),
  title('title', 'Title'),
  system('system', 'Platform'),
  added('added', 'Recently added'),
  played('played', 'Last played'),
  playTime('play_time', 'Playtime');

  const CollectionSort(this.value, this.label);
  final String value;
  final String label;

  static CollectionSort parse(String? value) => CollectionSort.values
      .firstWhere((sort) => sort.value == value, orElse: () => title);
}

class GameCollection {
  const GameCollection({
    required this.id,
    required this.name,
    required this.artworkFile,
    required this.sort,
    required this.pinned,
    required this.gameCount,
  });

  final String id;
  final String name;

  /// File name inside `ultimate/artwork`.
  final String artworkFile;
  final CollectionSort sort;
  final bool pinned;
  final int gameCount;
}

class CollectionEntry {
  const CollectionEntry(this.ref, this.title, this.position, this.addedAt);
  final GameRef ref;

  /// Title when it was added; shown if the game leaves the library.
  final String title;
  final int position;
  final String addedAt;
}

/// Collections hold references: a game can be in several of them, and
/// deleting a collection never deletes a game.
class CollectionsRepository {
  CollectionsRepository._();

  /// Number of collections when they were last read, for the console menu.
  static int knownCount = 0;

  static Future<List<GameCollection>> all() async {
    final collections = await _all();
    knownCount = collections.length;
    return collections;
  }

  static Future<List<GameCollection>> _all() async => [
    for (final row in (await UltimateDatabase.open()).select('''
SELECT c.*, (SELECT COUNT(*) FROM collection_games g
             WHERE g.collection_id = c.id) AS game_count
FROM collections c
ORDER BY c.pinned DESC, c.position, c.name COLLATE NOCASE'''))
      GameCollection(
        id: '${row['id']}',
        name: '${row['name']}',
        artworkFile: '${row['artwork_file']}',
        sort: CollectionSort.parse('${row['sort_by']}'),
        pinned: '${row['pinned']}' == '1',
        gameCount: int.tryParse('${row['game_count']}') ?? 0,
      ),
  ];

  static Future<String> create(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) throw const FormatException('Enter a name.');
    final db = await UltimateDatabase.open();
    final id = UltimateDatabase.newId('c');
    db.execute(
      'INSERT INTO collections (id, name, position, created_at) VALUES '
      '(?, ?, (SELECT COALESCE(MAX(position), 0) + 1 FROM collections), ?)',
      [id, clean, DateTime.now().toIso8601String()],
    );
    return id;
  }

  static Future<void> rename(String id, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) throw const FormatException('Enter a name.');
    await _set(id, 'name', clean);
  }

  static Future<void> setPinned(String id, bool pinned) =>
      _set(id, 'pinned', pinned ? 1 : 0);

  static Future<void> setSort(String id, CollectionSort sort) =>
      _set(id, 'sort_by', sort.value);

  static Future<void> setArtwork(String id, String file) =>
      _set(id, 'artwork_file', file);

  static Future<void> _set(String id, String column, Object value) async {
    (await UltimateDatabase.open()).execute(
      'UPDATE collections SET $column = ? WHERE id = ?',
      [value, id],
    );
  }

  static Future<void> delete(String id) async {
    final db = await UltimateDatabase.open();
    db.execute('DELETE FROM collection_games WHERE collection_id = ?', [id]);
    db.execute('DELETE FROM collections WHERE id = ?', [id]);
  }

  /// Moves a collection one place among those with the same pin state.
  static Future<void> move(String id, int step) async {
    final collections = await all();
    final from = collections.indexWhere((entry) => entry.id == id);
    final to = from + step;
    if (from < 0 || to < 0 || to >= collections.length) return;
    if (collections[from].pinned != collections[to].pinned) return;
    collections.insert(to, collections.removeAt(from));
    final db = await UltimateDatabase.open();
    for (var i = 0; i < collections.length; i++) {
      db.execute('UPDATE collections SET position = ? WHERE id = ?', [
        i,
        collections[i].id,
      ]);
    }
  }

  static Future<List<CollectionEntry>> entries(String id) async => [
    for (final row in (await UltimateDatabase.open()).select(
      'SELECT * FROM collection_games WHERE collection_id = ? '
      'ORDER BY position, title COLLATE NOCASE',
      [id],
    ))
      CollectionEntry(
        GameRef('${row['system_folder']}', '${row['filename']}'),
        '${row['title']}',
        int.tryParse('${row['position']}') ?? 0,
        '${row['added_at']}',
      ),
  ];

  static Future<void> add(String id, GameRef ref, String title) async {
    (await UltimateDatabase.open()).execute(
      'INSERT OR IGNORE INTO collection_games (collection_id, system_folder, '
      'filename, title, position, added_at) VALUES (?, ?, ?, ?, (SELECT '
      'COALESCE(MAX(position), 0) + 1 FROM collection_games '
      'WHERE collection_id = ?), ?)',
      [id, ref.system, ref.filename, title, id, DateTime.now().toIso8601String()],
    );
  }

  static Future<void> remove(String id, GameRef ref) async {
    (await UltimateDatabase.open()).execute(
      'DELETE FROM collection_games WHERE collection_id = ? '
      'AND system_folder = ? AND filename = ?',
      [id, ref.system, ref.filename],
    );
  }

  static Future<void> reorder(String id, List<GameRef> order) async {
    final db = await UltimateDatabase.open();
    for (var i = 0; i < order.length; i++) {
      db.execute(
        'UPDATE collection_games SET position = ? WHERE collection_id = ? '
        'AND system_folder = ? AND filename = ?',
        [i, id, order[i].system, order[i].filename],
      );
    }
  }

  /// Collections that contain [ref].
  static Future<Set<String>> containing(GameRef ref) async => {
    for (final row in (await UltimateDatabase.open()).select(
      'SELECT collection_id FROM collection_games '
      'WHERE system_folder = ? AND filename = ?',
      [ref.system, ref.filename],
    ))
      '${row['collection_id']}',
  };
}
