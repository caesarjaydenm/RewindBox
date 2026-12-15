import 'game_ref.dart';

/// How far a duration can be trusted.
enum SessionConfidence {
  /// Measured while an embedded engine ran in the foreground.
  verified('verified', 'Verified'),

  /// The user confirmed or corrected the duration.
  confirmed('confirmed', 'Confirmed by you'),

  /// Time away from RewindBox; may include other apps.
  estimated('estimated', 'Estimated'),

  /// Entered by hand, without a launch.
  manual('manual', 'Entered by hand');

  const SessionConfidence(this.value, this.label);
  final String value;
  final String label;

  static SessionConfidence parse(String? value) =>
      SessionConfidence.values.firstWhere(
        (confidence) => confidence.value == value,
        orElse: () => SessionConfidence.estimated,
      );
}

class PlaySession {
  const PlaySession({
    required this.id,
    required this.ref,
    required this.title,
    required this.kind,
    required this.startedAt,
    required this.seconds,
    required this.confidence,
    this.endedAt,
    this.isOpen = false,
  });

  final String id;
  final GameRef ref;
  final String title;
  final GameKind kind;
  final DateTime startedAt;
  final DateTime? endedAt;
  final int seconds;
  final SessionConfidence confidence;
  final bool isOpen;

  factory PlaySession.fromRow(Map<String, Object?> row) {
    DateTime? time(Object? value) {
      final ms = int.tryParse('$value');
      return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    }

    return PlaySession(
      id: '${row['id']}',
      ref: GameRef('${row['system_folder']}', '${row['filename']}'),
      title: '${row['title']}',
      kind: GameKind.parse('${row['kind']}'),
      startedAt: time(row['started_at']) ?? DateTime(1970),
      endedAt: time(row['ended_at']),
      seconds: int.tryParse('${row['seconds']}') ?? 0,
      confidence: SessionConfidence.parse('${row['confidence']}'),
      isOpen: '${row['is_open']}' == '1',
    );
  }
}
