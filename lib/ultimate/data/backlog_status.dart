// Adapted from Tonkatsu Box 0.47.0, packages/core/lib/models/item_status.dart
// and item_status_logic.dart
// https://github.com/hacan359/tonkatsu_box
// (commit 182d7b1b9960ccb14ec39b053e989a1cfaf2c748).
//
// MIT License. Copyright (c) 2025 hacan359.
// The full notice is in assets/legal/Tonkatsu-Box-MIT.txt.
//
// Changes: only the game-related labels are kept, and the transition rules of
// the start and finish dates are gathered in [BacklogDates].

/// Place of a game in the backlog.
enum BacklogStatus {
  notStarted('not_started', 'Not started'),
  inProgress('in_progress', 'Playing'),
  completed('completed', 'Completed'),
  dropped('dropped', 'Dropped'),
  planned('planned', 'Up next'),

  /// A bare indicator: the start and finish dates of the first playthrough
  /// are kept.
  replaying('replaying', 'Replaying'),

  /// Out of the way; nothing moves a game into or out of it automatically.
  ignored('ignored', 'Ignored');

  const BacklogStatus(this.value, this.label);

  /// Stored value, the same as in Tonkatsu Box.
  final String value;
  final String label;

  static BacklogStatus? tryParse(String? value) {
    for (final status in BacklogStatus.values) {
      if (status.value == value) return status;
    }
    return null;
  }

  /// Active games first, finished ones last.
  int get sortPriority => switch (this) {
    BacklogStatus.inProgress => 0,
    BacklogStatus.replaying => 1,
    BacklogStatus.planned => 2,
    BacklogStatus.notStarted => 3,
    BacklogStatus.completed => 4,
    BacklogStatus.dropped => 5,
    BacklogStatus.ignored => 6,
  };
}

/// Start and finish dates that follow a change of status.
class BacklogDates {
  const BacklogDates(this.startedAt, this.completedAt);
  final DateTime? startedAt;
  final DateTime? completedAt;

  BacklogDates after(BacklogStatus status, DateTime now) => switch (status) {
    BacklogStatus.notStarted => const BacklogDates(null, null),
    BacklogStatus.inProgress => BacklogDates(startedAt ?? now, null),
    BacklogStatus.completed => BacklogDates(startedAt ?? now, now),
    BacklogStatus.planned ||
    BacklogStatus.dropped ||
    BacklogStatus.replaying ||
    BacklogStatus.ignored => this,
  };
}

/// Status of a tracked game once it has been played. Deliberate choices
/// (dropped, completed, ignored) are left alone: null means no change.
BacklogStatus? statusAfterPlaying(BacklogStatus current) => switch (current) {
  BacklogStatus.notStarted ||
  BacklogStatus.planned => BacklogStatus.inProgress,
  _ => null,
};
