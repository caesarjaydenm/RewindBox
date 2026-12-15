import 'package:flutter_test/flutter_test.dart';
import 'package:neostation/ultimate/data/game_ref.dart';
import 'package:neostation/ultimate/data/play_session.dart';
import 'package:neostation/ultimate/services/play_session_recorder.dart';
import 'package:neostation/ultimate/services/play_statistics.dart';

const nfs = GameRef('ios', 'nfs.iosapp');
const gow = GameRef('ps2', 'gow.iso');
const pc = GameRef('steam', 'pc.pcstream');

int _id = 0;

PlaySession session(
  GameRef ref,
  DateTime start,
  int minutes, {
  SessionConfidence confidence = SessionConfidence.verified,
}) => PlaySession(
  id: '${_id++}',
  ref: ref,
  title: ref.filename,
  kind: ref.kind,
  startedAt: start,
  seconds: minutes * 60,
  confidence: confidence,
);

LibraryGame game(GameRef ref, int minutes) => LibraryGame(
  ref: ref,
  title: ref.filename,
  systemName: ref.system,
  playTime: minutes * 60,
);

void main() {
  // A Wednesday.
  final now = DateTime(2026, 12, 16, 12);

  PlayStatistics stats(List<PlaySession> sessions, [List<LibraryGame>? games]) =>
      PlayStatistics(library: games ?? const [], sessions: sessions, now: now);

  test('lifetime playtime is kept and never counted twice', () {
    final result = stats(
      [session(gow, DateTime(2026, 12, 16, 9), 30)],
      [game(gow, 600), game(nfs, 0)],
    );
    expect(result.lifetimeSeconds, 600 * 60);
    expect(result.trackedSeconds, 30 * 60);
    expect(result.untrackedSeconds, 570 * 60);
    final top = result.games(StatsPeriod.all).first;
    expect(top.ref, gow);
    expect(top.seconds, 600 * 60, reason: 'the session is already inside it');
    expect(top.launches, 1);
    expect(result.totalGames, 2);
    expect(result.playedGames, 1);
  });

  test('a reset playtime does not make history negative', () {
    final result = stats(
      [session(gow, DateTime(2026, 12, 16, 9), 30)],
      [game(gow, 0)],
    );
    expect(result.untrackedSeconds, 0);
  });

  test('periods only contain recorded sessions', () {
    final sessions = [
      session(gow, DateTime(2026, 12, 16, 9), 10),
      session(gow, DateTime(2026, 12, 10, 9), 20),
      session(gow, DateTime(2026, 12, 9, 9), 40),
      session(gow, DateTime(2025, 12, 31, 9), 80),
    ];
    final result = stats(sessions, [game(gow, 5000)]);
    expect(result.recordedSeconds(StatsPeriod.today), 10 * 60);
    expect(result.recordedSeconds(StatsPeriod.week), 30 * 60);
    expect(result.recordedSeconds(StatsPeriod.month), 150 * 60);
    expect(result.recordedSeconds(StatsPeriod.year), 70 * 60);
    expect(result.games(StatsPeriod.week).single.seconds, 30 * 60);
  });

  test('a session across midnight belongs to both days', () {
    final result = stats([session(gow, DateTime(2026, 12, 15, 23, 30), 90)]);
    final bars = result.chart(ChartGrain.daily);
    expect(bars, hasLength(14));
    expect(bars[12].seconds, 30 * 60);
    expect(bars[13].seconds, 60 * 60);
    expect(result.currentStreak, 2);
  });

  test('streaks', () {
    final days = [1, 2, 3, 14, 15];
    final result = stats([
      for (final day in days) session(gow, DateTime(2026, 12, day, 9), 10),
    ]);
    expect(result.longestStreak, 3);
    expect(result.currentStreak, 2, reason: 'today is not over yet');
    expect(
      stats([session(gow, DateTime(2026, 12, 14, 9), 10)]).currentStreak,
      0,
    );
    expect(stats(const []).longestStreak, 0);
  });

  test('weeks start on Monday and months on the first', () {
    final result = stats([session(gow, DateTime(2026, 12, 14, 9), 10)]);
    final weeks = result.chart(ChartGrain.weekly);
    expect(weeks.last.start, DateTime(2026, 12, 14));
    expect(weeks.last.seconds, 600);
    final months = result.chart(ChartGrain.monthly);
    expect(months.first.start, DateTime(2026));
    expect(months.last.seconds, 600);
  });

  test('emulated, native and streamed games stay apart', () {
    final kinds = stats(const [], [
      game(gow, 10),
      game(nfs, 20),
      game(pc, 30),
    ]).kinds(StatsPeriod.all);
    expect(kinds[GameKind.emulated], (seconds: 600, games: 1));
    expect(kinds[GameKind.native], (seconds: 1200, games: 1));
    expect(kinds[GameKind.streamed], (seconds: 1800, games: 1));
  });

  test('a game that left the library keeps its history', () {
    final result = stats([session(gow, DateTime(2026, 12, 16, 9), 10)]);
    expect(result.games(StatsPeriod.today).single.title, 'gow.iso');
  });

  test('the recap covers one year', () {
    final recap = stats([
      session(gow, DateTime(2026, 3, 1, 9), 50),
      session(nfs, DateTime(2026, 5, 1, 9), 70),
      session(nfs, DateTime(2025, 5, 1, 9), 500),
    ]).recap(2026);
    expect(recap.seconds, 120 * 60);
    expect(recap.sessions, 2);
    expect(recap.games.first.ref, nfs);
    expect(recap.longestSession!.seconds, 70 * 60);
    expect(recap.months, hasLength(12));
    expect(recap.months[2].seconds, 50 * 60);
  });

  test('time in the background is not playtime', () {
    final start = DateTime(2026, 12, 16, 12);
    DateTime at(int seconds) => start.add(Duration(seconds: seconds));
    final clock = ForegroundClock();
    expect(clock.credit(10, at(10)), 10);
    clock
      ..leave(at(15))
      ..comeBack(at(75));
    expect(clock.credit(70, at(80)), 10);
    // The timer fires before the return is reported.
    clock.leave(at(80));
    expect(clock.credit(100, at(180)), 0);
    clock.comeBack(at(181));
    expect(clock.credit(10, at(190)), 9);
  });

  test('only built-in engines are verified', () {
    expect(PlaySessionRecorder.isEmbeddedEngine('ios_rpcs3_internal'), isTrue);
    expect(PlaySessionRecorder.isEmbeddedEngine('retroarch'), isFalse);
    expect(PlaySessionRecorder.isEmbeddedEngine(null), isFalse);
  });

  test('durations', () {
    expect(formatPlayTime(45), '45s');
    expect(formatPlayTime(720), '12m');
    expect(formatPlayTime(3900), '1h 05m');
  });
}
