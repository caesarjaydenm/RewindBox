import 'backlog_status.dart';
import 'game_ref.dart';
import 'ultimate_database.dart';

class BacklogEntry {
  const BacklogEntry({
    required this.ref,
    required this.title,
    required this.status,
    this.rating,
    this.notes = '',
    this.dates = const BacklogDates(null, null),
  });

  final GameRef ref;
  final String title;
  final BacklogStatus status;

  /// 1 to 10, as in Tonkatsu Box.
  final int? rating;
  final String notes;
  final BacklogDates dates;

  /// A wanted game that is not in the library.
  bool get isWishlist => ref.system == BacklogRepository.wishlistSystem;
}

class BacklogRepository {
  BacklogRepository._();

  static const String wishlistSystem = 'wishlist';

  static BacklogEntry _entry(Map<String, Object?> row) => BacklogEntry(
    ref: GameRef('${row['system_folder']}', '${row['filename']}'),
    title: '${row['title']}',
    status:
        BacklogStatus.tryParse('${row['status']}') ?? BacklogStatus.notStarted,
    rating: int.tryParse('${row['rating']}'),
    notes: '${row['notes'] ?? ''}',
    dates: BacklogDates(
      DateTime.tryParse('${row['started_at']}'),
      DateTime.tryParse('${row['completed_at']}'),
    ),
  );

  static Future<List<BacklogEntry>> all() async => [
    for (final row in (await UltimateDatabase.open()).select(
      'SELECT * FROM backlog ORDER BY title COLLATE NOCASE',
    ))
      _entry(row),
  ];

  static Future<BacklogEntry?> find(GameRef ref) async {
    final rows = (await UltimateDatabase.open()).select(
      'SELECT * FROM backlog WHERE system_folder = ? AND filename = ?',
      [ref.system, ref.filename],
    );
    return rows.isEmpty ? null : _entry(rows.first);
  }

  static Future<void> setStatus(
    GameRef ref,
    String title,
    BacklogStatus status,
  ) async {
    final before = await find(ref);
    await _write(
      BacklogEntry(
        ref: ref,
        title: title,
        status: status,
        rating: before?.rating,
        notes: before?.notes ?? '',
        dates: (before?.dates ?? const BacklogDates(null, null)).after(
          status,
          DateTime.now(),
        ),
      ),
    );
  }

  /// Moves a tracked game to "Playing" once it has been played. Games that
  /// are not in the backlog are never added by themselves.
  static Future<void> notePlayed(GameRef ref) async {
    final entry = await find(ref);
    if (entry == null) return;
    final next = statusAfterPlaying(entry.status);
    if (next != null) await setStatus(ref, entry.title, next);
  }

  static Future<void> setRating(BacklogEntry entry, int? rating) => _write(
    BacklogEntry(
      ref: entry.ref,
      title: entry.title,
      status: entry.status,
      rating: rating == null ? null : rating.clamp(1, 10),
      notes: entry.notes,
      dates: entry.dates,
    ),
  );

  static Future<void> setNotes(BacklogEntry entry, String notes) => _write(
    BacklogEntry(
      ref: entry.ref,
      title: entry.title,
      status: entry.status,
      rating: entry.rating,
      notes: notes.trim(),
      dates: entry.dates,
    ),
  );

  static Future<void> addWish(String title) async {
    final clean = title.trim();
    if (clean.isEmpty) throw const FormatException('Enter a title.');
    await setStatus(
      GameRef(wishlistSystem, clean.toLowerCase()),
      clean,
      BacklogStatus.planned,
    );
  }

  static Future<void> remove(GameRef ref) async {
    (await UltimateDatabase.open()).execute(
      'DELETE FROM backlog WHERE system_folder = ? AND filename = ?',
      [ref.system, ref.filename],
    );
  }

  static Future<void> _write(BacklogEntry entry) async {
    (await UltimateDatabase.open()).execute(
      'INSERT OR REPLACE INTO backlog (system_folder, filename, title, '
      'status, rating, notes, started_at, completed_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        entry.ref.system,
        entry.ref.filename,
        entry.title,
        entry.status.value,
        entry.rating,
        entry.notes,
        entry.dates.startedAt?.toIso8601String(),
        entry.dates.completedAt?.toIso8601String(),
        DateTime.now().toIso8601String(),
      ],
    );
  }
}
