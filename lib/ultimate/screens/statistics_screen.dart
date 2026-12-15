import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../data/game_ref.dart';
import '../data/play_session.dart';
import '../data/play_sessions_repository.dart';
import '../services/game_library.dart';
import '../services/play_statistics.dart';
import '../widgets/ultimate_ui.dart';
import 'playtime_editor.dart';

const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _days(int count) => count == 1 ? '1 day' : '$count days';

String _date(DateTime? date) => date == null
    ? 'unknown'
    : '${date.day} ${_months[date.month - 1]} ${date.year}';

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({super.key});

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  PlayStatistics? _stats;
  StatsPeriod _period = StatsPeriod.all;
  ChartGrain _grain = ChartGrain.daily;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final library = await GameLibrary.load();
    final sessions = await PlaySessionsRepository.closed();
    if (!mounted) return;
    setState(
      () => _stats = PlayStatistics(
        library: [for (final game in library) game.forStatistics],
        sessions: sessions,
        now: DateTime.now(),
      ),
    );
  }

  Future<void> _choosePeriod() async {
    final period = await pickUltimate<StatsPeriod>(
      context,
      title: 'Period',
      selected: _period,
      options: [
        for (final period in StatsPeriod.values)
          (value: period, label: period.label),
      ],
    );
    if (period != null && mounted) setState(() => _period = period);
  }

  Future<void> _openRecap(PlayStatistics stats) async {
    final years = stats.recapYears;
    if (years.isEmpty) {
      notify(context, 'The recap appears after your first recorded session.');
      return;
    }
    var year = years.first;
    if (years.length > 1) {
      final choice = await pickUltimate<int>(
        context,
        title: 'Year',
        options: [for (final year in years) (value: year, label: '$year')],
      );
      if (choice == null) return;
      year = choice;
    }
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => RecapPage(stats.recap(year))),
    );
  }

  void _openGame(GameTotals game) {
    unawaited(
      showUltimateDialog<void>(
        context,
        title: game.title,
        children: (dialog) => [
          _Figures([
            ('Platform', game.systemName),
            ('Playtime', formatPlayTime(game.seconds)),
            ('Recorded launches', '${game.launches}'),
            ('Last played', _date(game.lastPlayed)),
            ('First recorded', _date(game.firstPlayed)),
            (
              'Longest session',
              game.longestSession == 0
                  ? 'none recorded'
                  : formatPlayTime(game.longestSession),
            ),
          ]),
          SizedBox(height: 10.r),
          UltimateTile(
            icon: Icons.timer_rounded,
            title: 'Edit total playtime',
            onTap: () async {
              Navigator.of(dialog).pop();
              if (await editPlaytime(
                context,
                ref: game.ref,
                title: game.title,
              )) {
                await _load();
              }
            },
          ),
          UltimateTile(
            icon: Icons.check_rounded,
            title: 'Close',
            onTap: () => Navigator.of(dialog).pop(),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stats = _stats;
    return UltimateTabHost(
      title: 'Statistics',
      actions: [
        UltimateButton(
          icon: Icons.date_range_rounded,
          label: _period.label,
          onTap: _choosePeriod,
        ),
        UltimateButton(
          icon: Icons.auto_awesome_rounded,
          label: 'Yearly recap',
          onTap: stats == null ? null : () => _openRecap(stats),
        ),
      ],
      child: stats == null
          ? const Center(child: CircularProgressIndicator())
          : _content(stats),
    );
  }

  Widget _content(PlayStatistics stats) {
    final lifetime = stats.lifetimeGames();
    final best = lifetime.isNotEmpty && lifetime.first.seconds > 0
        ? lifetime.first
        : null;
    final platforms = stats.platforms(_period);
    final lifetimePlatforms = stats.platforms(StatsPeriod.all);
    final games = stats
        .games(_period)
        .where((game) => game.seconds > 0)
        .take(10)
        .toList();
    final kinds = stats.kinds(_period);
    return ListView(
      children: [
        _Figures([
          ('Lifetime playtime', formatPlayTime(stats.lifetimeSeconds)),
          ('Games in library', '${stats.totalGames}'),
          ('Games played', '${stats.playedGames}'),
          ('Recorded sessions', '${stats.sessionCount}'),
          (
            'Average session',
            stats.sessionCount == 0
                ? 'none yet'
                : formatPlayTime(stats.averageSession),
          ),
          ('Current streak', _days(stats.currentStreak)),
          ('Longest streak', _days(stats.longestStreak)),
          ('Most played game', best?.title ?? 'none yet'),
          (
            'Most played platform',
            lifetimePlatforms.isEmpty || lifetimePlatforms.first.seconds == 0
                ? 'none yet'
                : lifetimePlatforms.first.name,
          ),
        ]),
        const _Section('Activity'),
        Row(
          children: [
            for (final (grain, label) in const [
              (ChartGrain.daily, 'Days'),
              (ChartGrain.weekly, 'Weeks'),
              (ChartGrain.monthly, 'Months'),
            ]) ...[
              UltimateButton(
                icon: _grain == grain
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                label: label,
                onTap: () => setState(() => _grain = grain),
              ),
              SizedBox(width: 6.r),
            ],
          ],
        ),
        SizedBox(height: 8.r),
        PlayChart(stats.chart(_grain), _grain),
        _Section('Most played · ${_period.label}'),
        if (games.isEmpty)
          const _Note('No playtime in this period.')
        else
          for (final (index, game) in games.indexed)
            UltimateTile(
              leading: SizedBox(
                width: 20.r,
                child: Text('${index + 1}', style: TextStyle(fontSize: 12.r)),
              ),
              title: game.title,
              subtitle: game.systemName,
              trailing: Text(
                formatPlayTime(game.seconds),
                style: TextStyle(fontSize: 12.r),
              ),
              onTap: () => _openGame(game),
            ),
        _Section('Platforms · ${_period.label}'),
        for (final platform in platforms)
          UltimateTile(
            title: platform.name,
            subtitle: platform.games == 1 ? '1 game' : '${platform.games} games',
            trailing: Text(
              formatPlayTime(platform.seconds),
              style: TextStyle(fontSize: 12.r),
            ),
            onTap: () {},
          ),
        _Section('How you play · ${_period.label}'),
        _Figures([
          for (final kind in GameKind.values)
            (
              kind.label,
              '${formatPlayTime(kinds[kind]!.seconds)} · '
                  '${kinds[kind]!.games} in library',
            ),
        ]),
        const _Section('How this is measured'),
        _Figures([
          for (final confidence in SessionConfidence.values)
            (
              confidence.label,
              formatPlayTime(stats.secondsWith(confidence)),
            ),
          ('Before session history', formatPlayTime(stats.untrackedSeconds)),
        ]),
        const _Note(
          'Session history started with this version. Earlier playtime is '
          'kept in the lifetime totals, without dates. "Verified" is '
          'foreground time of a built-in engine. Time in other apps is '
          'estimated; you can correct any total.',
        ),
        SizedBox(height: 20.r),
      ],
    );
  }
}

class RecapPage extends StatelessWidget {
  const RecapPage(this.recap, {super.key});
  final YearRecap recap;

  @override
  Widget build(BuildContext context) {
    final longest = recap.longestSession;
    final hours = recap.seconds ~/ 3600;
    final milestone = [1000, 500, 250, 100, 50, 25, 10, 1].firstWhere(
      (step) => hours >= step,
      orElse: () => 0,
    );
    return UltimatePage(
      title: 'Your ${recap.year} in games',
      child: ListView(
        children: [
          _Figures([
            ('Played', formatPlayTime(recap.seconds)),
            ('Sessions', '${recap.sessions}'),
            ('Games', '${recap.games.length}'),
            ('Days with a game', '${recap.activeDays}'),
            ('Longest streak', _days(recap.longestStreak)),
            if (longest != null)
              (
                'Longest session',
                '${formatPlayTime(longest.seconds)} · ${longest.title}',
              ),
            if (milestone > 0)
              (
                'Milestone',
                milestone == 1 ? 'First hour' : '$milestone hours reached',
              ),
          ]),
          const _Section('Month by month'),
          PlayChart(recap.months, ChartGrain.monthly),
          const _Section('Favorite games'),
          for (final game in recap.games.take(5))
            UltimateTile(
              title: game.title,
              subtitle: game.launches == 1
                  ? '${game.systemName} · 1 session'
                  : '${game.systemName} · ${game.launches} sessions',
              trailing: Text(
                formatPlayTime(game.seconds),
                style: TextStyle(fontSize: 12.r),
              ),
              onTap: () {},
            ),
          const _Section('Favorite platforms'),
          for (final platform in recap.platforms.take(5))
            UltimateTile(
              title: platform.name,
              subtitle: platform.games == 1
                  ? '1 game played'
                  : '${platform.games} games played',
              trailing: Text(
                formatPlayTime(platform.seconds),
                style: TextStyle(fontSize: 12.r),
              ),
              onTap: () {},
            ),
          const _Note('Counts the sessions recorded since this version.'),
          SizedBox(height: 20.r),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: 16.r, bottom: 6.r),
    child: Text(
      title,
      style: TextStyle(fontSize: 13.r, fontWeight: FontWeight.w700),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: 6.r),
    child: Text(text, style: TextStyle(fontSize: 10.r)),
  );
}

class _Figures extends StatelessWidget {
  const _Figures(this.figures);
  final List<(String, String)> figures;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 18.r,
    runSpacing: 10.r,
    children: [
      for (final (label, value) in figures)
        SizedBox(
          width: 150.r,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14.r, fontWeight: FontWeight.w700),
              ),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.r,
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

/// Bars of playtime in one colour, with the peak written above its bar.
class PlayChart extends StatelessWidget {
  const PlayChart(this.bars, this.grain, {super.key});
  final List<ChartBar> bars;
  final ChartGrain grain;

  String _label(DateTime start) => switch (grain) {
    ChartGrain.daily => '${start.day}',
    ChartGrain.weekly => '${start.day}/${start.month}',
    ChartGrain.monthly => _months[start.month - 1],
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final peak = bars.fold(0, (best, bar) => math.max(best, bar.seconds));
    final small = TextStyle(
      fontSize: 9.r,
      color: colors.onSurface.withValues(alpha: 0.7),
    );
    var peakShown = false;
    return SizedBox(
      height: 110.r,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final bar in bars)
            Expanded(
              child: Semantics(
                label: '${_date(bar.start)}: ${formatPlayTime(bar.seconds)}',
                excludeSemantics: true,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (peak > 0 &&
                        bar.seconds == peak &&
                        !peakShown &&
                        (peakShown = true))
                      FittedBox(
                        child: Text(formatPlayTime(peak), style: small),
                      ),
                    Container(
                      height: peak == 0
                          ? 2.r
                          : math.max(2.0, 78 * bar.seconds / peak).r,
                      margin: EdgeInsets.symmetric(
                        horizontal: 2.r,
                        vertical: 3.r,
                      ),
                      decoration: BoxDecoration(
                        color: bar.seconds == 0
                            ? colors.onSurface.withValues(alpha: 0.15)
                            : colors.primary,
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(3.r),
                        ),
                      ),
                    ),
                    FittedBox(child: Text(_label(bar.start), style: small)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
