import '../data/game_ref.dart';
import '../data/play_session.dart';

/// A library row, reduced to what the statistics need.
class LibraryGame {
  const LibraryGame({
    required this.ref,
    required this.title,
    required this.systemName,
    required this.playTime,
    this.lastPlayed,
  });

  final GameRef ref;
  final String title;
  final String systemName;

  /// Lifetime seconds, including playtime from before session history.
  final int playTime;
  final DateTime? lastPlayed;
}

enum StatsPeriod {
  today('Today'),
  week('Last 7 days'),
  month('Last 30 days'),
  year('This year'),
  all('All time');

  const StatsPeriod(this.label);
  final String label;

  /// First day included, or null for no limit.
  DateTime? start(DateTime now) => switch (this) {
    StatsPeriod.today => DateTime(now.year, now.month, now.day),
    StatsPeriod.week => DateTime(now.year, now.month, now.day - 6),
    StatsPeriod.month => DateTime(now.year, now.month, now.day - 29),
    StatsPeriod.year => DateTime(now.year),
    StatsPeriod.all => null,
  };
}

enum ChartGrain { daily, weekly, monthly }

class ChartBar {
  const ChartBar(this.start, this.seconds);
  final DateTime start;
  final int seconds;
}

class GameTotals {
  GameTotals(this.ref, this.title, this.systemName);
  final GameRef ref;
  final String title;
  final String systemName;
  int seconds = 0;
  int launches = 0;
  int longestSession = 0;
  DateTime? firstPlayed;
  DateTime? lastPlayed;
}

class PlatformTotals {
  PlatformTotals(this.system, this.name);
  final String system;
  final String name;
  int seconds = 0;
  int games = 0;
}

/// Every figure of the Statistics page. Plain data in, plain data out.
class PlayStatistics {
  PlayStatistics({
    required this.library,
    required this.sessions,
    required this.now,
  }) : _days = _split(sessions);

  final List<LibraryGame> library;

  /// Closed sessions, any order.
  final List<PlaySession> sessions;
  final DateTime now;

  /// Seconds per local calendar day.
  final Map<DateTime, int> _days;

  static DateTime dayOf(DateTime time) =>
      DateTime(time.year, time.month, time.day);

  /// Shares a session that crosses midnight between its days. The recorded
  /// seconds are kept exactly; only their position in time is proportional.
  static Map<DateTime, int> _split(Iterable<PlaySession> sessions) {
    final days = <DateTime, int>{};
    for (final session in sessions) {
      var left = session.seconds;
      if (left <= 0) continue;
      var cursor = session.startedAt;
      while (left > 0) {
        final day = dayOf(cursor);
        final next = DateTime(day.year, day.month, day.day + 1);
        final room = next.difference(cursor).inSeconds;
        final part = room <= 0 || left < room ? left : room;
        days[day] = (days[day] ?? 0) + part;
        left -= part;
        cursor = next;
      }
    }
    return days;
  }

  int get lifetimeSeconds =>
      library.fold(0, (sum, game) => sum + game.playTime);

  int get trackedSeconds =>
      sessions.fold(0, (sum, session) => sum + session.seconds);

  /// Lifetime playtime that predates session history.
  int get untrackedSeconds {
    final rest = lifetimeSeconds - trackedSeconds;
    return rest < 0 ? 0 : rest;
  }

  int get totalGames => library.length;
  int get playedGames => library
      .where((game) => game.playTime > 0 || game.lastPlayed != null)
      .length;
  int get sessionCount => sessions.length;
  int get averageSession =>
      sessions.isEmpty ? 0 : trackedSeconds ~/ sessions.length;

  int secondsWith(SessionConfidence confidence) => sessions
      .where((session) => session.confidence == confidence)
      .fold(0, (sum, session) => sum + session.seconds);

  List<GameTotals> lifetimeGames() => _ranked(_collect(sessions, true));

  /// Games of [period]. All time uses lifetime playtime; the others can only
  /// know what was recorded since session history exists.
  List<GameTotals> games(StatsPeriod period) => period == StatsPeriod.all
      ? lifetimeGames()
      : _ranked(_collect(_within(period), false));

  Iterable<PlaySession> _within(StatsPeriod period) {
    final start = period.start(now);
    return start == null
        ? sessions
        : sessions.where((session) => !session.startedAt.isBefore(start));
  }

  Iterable<GameTotals> _collect(Iterable<PlaySession> source, bool lifetime) {
    final totals = <GameRef, GameTotals>{};
    final known = {for (final game in library) game.ref: game};
    for (final session in source) {
      final game = known[session.ref];
      final entry = totals[session.ref] ??= GameTotals(
        session.ref,
        game?.title ?? session.title,
        game?.systemName ?? session.ref.system,
      );
      entry.seconds += session.seconds;
      entry.launches++;
      if (session.seconds > entry.longestSession) {
        entry.longestSession = session.seconds;
      }
      final first = entry.firstPlayed;
      if (first == null || session.startedAt.isBefore(first)) {
        entry.firstPlayed = session.startedAt;
      }
      final last = entry.lastPlayed;
      if (last == null || session.startedAt.isAfter(last)) {
        entry.lastPlayed = session.startedAt;
      }
    }
    if (lifetime) {
      for (final game in library) {
        if (game.playTime <= 0 &&
            game.lastPlayed == null &&
            !totals.containsKey(game.ref)) {
          continue;
        }
        final entry = totals[game.ref] ??= GameTotals(
          game.ref,
          game.title,
          game.systemName,
        );
        // Lifetime playtime already contains the recorded sessions.
        entry.seconds = game.playTime;
        entry.lastPlayed = game.lastPlayed ?? entry.lastPlayed;
      }
    }
    return totals.values;
  }

  static List<GameTotals> _ranked(Iterable<GameTotals> totals) =>
      totals.toList()..sort((a, b) {
        final bySeconds = b.seconds.compareTo(a.seconds);
        return bySeconds != 0 ? bySeconds : a.title.compareTo(b.title);
      });

  List<PlatformTotals> platforms(StatsPeriod period) {
    final totals = <String, PlatformTotals>{};
    for (final game in library) {
      final entry = totals[game.ref.system] ??= PlatformTotals(
        game.ref.system,
        game.systemName,
      );
      entry.games++;
    }
    for (final game in games(period)) {
      final entry = totals[game.ref.system] ??= PlatformTotals(
        game.ref.system,
        game.systemName,
      );
      entry.seconds += game.seconds;
    }
    return totals.values.toList()..sort((a, b) {
      final bySeconds = b.seconds.compareTo(a.seconds);
      return bySeconds != 0 ? bySeconds : b.games.compareTo(a.games);
    });
  }

  Map<GameKind, ({int seconds, int games})> kinds(StatsPeriod period) {
    final result = {
      for (final kind in GameKind.values) kind: (seconds: 0, games: 0),
    };
    for (final platform in platforms(period)) {
      final kind = GameKind.ofSystem(platform.system);
      final before = result[kind]!;
      result[kind] = (
        seconds: before.seconds + platform.seconds,
        games: before.games + platform.games,
      );
    }
    return result;
  }

  int recordedSeconds(StatsPeriod period) {
    final start = period.start(now);
    return _days.entries
        .where((entry) => start == null || !entry.key.isBefore(start))
        .fold(0, (sum, entry) => sum + entry.value);
  }

  static bool _follows(DateTime earlier, DateTime later) =>
      DateTime(earlier.year, earlier.month, earlier.day + 1) == later;

  List<DateTime> get _playedDays =>
      _days.keys.where((day) => _days[day]! > 0).toList()..sort();

  int get longestStreak {
    var best = 0, run = 0;
    DateTime? previous;
    for (final day in _playedDays) {
      run = previous != null && _follows(previous, day) ? run + 1 : 1;
      if (run > best) best = run;
      previous = day;
    }
    return best;
  }

  /// Consecutive days up to today; yesterday still counts until midnight.
  int get currentStreak {
    final days = _playedDays;
    if (days.isEmpty) return 0;
    final today = dayOf(now);
    if (days.last != today && !_follows(days.last, today)) return 0;
    var run = 1;
    for (var i = days.length - 1; i > 0; i--) {
      if (!_follows(days[i - 1], days[i])) break;
      run++;
    }
    return run;
  }

  /// The last 14 days, 12 weeks (from Monday) or 12 months, oldest first.
  List<ChartBar> chart(ChartGrain grain) {
    final today = dayOf(now);
    final starts = switch (grain) {
      ChartGrain.daily => [
        for (var i = 13; i >= 0; i--)
          DateTime(today.year, today.month, today.day - i),
      ],
      ChartGrain.weekly => [
        for (var i = 11; i >= 0; i--)
          DateTime(
            today.year,
            today.month,
            today.day - (today.weekday - 1) - 7 * i,
          ),
      ],
      ChartGrain.monthly => [
        for (var i = 11; i >= 0; i--) DateTime(today.year, today.month - i),
      ],
    };
    return _bars(starts, DateTime(today.year, today.month, today.day + 1));
  }

  List<ChartBar> _bars(List<DateTime> starts, DateTime end) => [
    for (var i = 0; i < starts.length; i++)
      ChartBar(
        starts[i],
        _days.entries
            .where(
              (entry) =>
                  !entry.key.isBefore(starts[i]) &&
                  entry.key.isBefore(i + 1 < starts.length ? starts[i + 1] : end),
            )
            .fold(0, (sum, entry) => sum + entry.value),
      ),
  ];

  List<int> get recapYears =>
      {for (final session in sessions) session.startedAt.year}.toList()
        ..sort((a, b) => b.compareTo(a));

  YearRecap recap(int year) {
    final inYear = [
      for (final session in sessions)
        if (session.startedAt.year == year) session,
    ];
    final part = PlayStatistics(library: library, sessions: inYear, now: now);
    final games = _ranked(part._collect(inYear, false));
    final platforms = <String, PlatformTotals>{};
    for (final game in games) {
      final entry = platforms[game.ref.system] ??= PlatformTotals(
        game.ref.system,
        game.systemName,
      );
      entry.games++;
      entry.seconds += game.seconds;
    }
    PlaySession? longest;
    for (final session in inYear) {
      if (longest == null || session.seconds > longest.seconds) {
        longest = session;
      }
    }
    return YearRecap(
      year: year,
      seconds: part.trackedSeconds,
      sessions: inYear.length,
      activeDays: part._playedDays.length,
      longestStreak: part.longestStreak,
      longestSession: longest,
      games: games,
      platforms: platforms.values.toList()
        ..sort((a, b) => b.seconds.compareTo(a.seconds)),
      months: part._bars([
        for (var month = 1; month <= 12; month++) DateTime(year, month),
      ], DateTime(year + 1)),
    );
  }
}

class YearRecap {
  const YearRecap({
    required this.year,
    required this.seconds,
    required this.sessions,
    required this.activeDays,
    required this.longestStreak,
    required this.longestSession,
    required this.games,
    required this.platforms,
    required this.months,
  });

  final int year;
  final int seconds;
  final int sessions;
  final int activeDays;
  final int longestStreak;
  final PlaySession? longestSession;
  final List<GameTotals> games;
  final List<PlatformTotals> platforms;
  final List<ChartBar> months;
}

/// `1h 05m`, `12m` or `45s`.
String formatPlayTime(int seconds) {
  if (seconds < 60) return '${seconds < 0 ? 0 : seconds}s';
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  return hours == 0
      ? '${minutes}m'
      : '${hours}h ${minutes.toString().padLeft(2, '0')}m';
}
