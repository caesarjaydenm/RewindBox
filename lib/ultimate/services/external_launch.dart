import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:neostation/models/game_model.dart';
import 'package:neostation/models/system_model.dart';
import 'package:neostation/repositories/game_repository.dart';
import 'package:neostation/services/game_service.dart';
import 'package:neostation/services/logger_service.dart';
import 'package:neostation/services/music_player_service.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/backlog_repository.dart';
import '../data/external_game.dart';
import '../data/external_games_repository.dart';
import '../data/game_ref.dart';
import '../data/play_session.dart';
import '../data/play_sessions_repository.dart';
import '../data/ultimate_database.dart';
import '../widgets/boot_animation_overlay.dart';
import '../widgets/ultimate_ui.dart';
import 'boot_animation_service.dart';
import 'direct_app_launcher.dart';
import 'pc_helper.dart';
import 'launch_providers.dart';
import 'play_statistics.dart';

/// What to do with the time spent in another app.
enum ExternalTimeMode {
  estimate('estimate', 'Automatic: the time you were away'),
  ask('ask', 'Ask me when I return'),
  off('off', 'Do not record it');

  const ExternalTimeMode(this.value, this.label);
  final String value;
  final String label;

  static Future<ExternalTimeMode> load() async {
    final saved = await UltimateDatabase.setting('external_time');
    return values.firstWhere((mode) => mode.value == saved, orElse: () => estimate);
  }
}

/// Notices when RewindBox leaves and returns to the foreground. Created before
/// the other app opens: iOS can suspend RewindBox at any point after that.
class AwayWatch with WidgetsBindingObserver {
  AwayWatch() {
    WidgetsBinding.instance.addObserver(this);
  }

  DateTime? leftAt;
  DateTime? returnedAt;
  VoidCallback? onReturn;

  Duration get away {
    final left = leftAt, returned = returnedAt;
    return left == null || returned == null
        ? Duration.zero
        : returned.difference(left);
  }

  /// Whether the other app came up within [limit].
  Future<bool> left(Duration limit) async {
    final end = DateTime.now().add(limit);
    while (leftAt == null && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return leftAt != null;
  }

  void dispose() => WidgetsBinding.instance.removeObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      leftAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed &&
        leftAt != null &&
        returnedAt == null) {
      returnedAt = DateTime.now();
      onReturn?.call();
    }
  }
}

/// Boot animation of [game], if one is enabled. Never throws.
Future<void> playBootAnimationFor(
  BuildContext context,
  SystemModel system,
  GameModel game,
) async {
  BootAnimation? animation;
  try {
    animation = await BootAnimationService.resolve(
      system: system.folderName,
      systemName: system.realName,
      game: GameRef.ofGame(game, system.folderName),
    );
  } catch (error) {
    LoggerService.instance.w('Ultimate: boot settings unreadable: $error');
  }
  if (animation != null && context.mounted) {
    await playBootAnimation(context, animation);
  }
}

/// Hands over to the app of a native iOS or streamed game, waits for the
/// return and records the playtime the user agrees to.
Future<void> launchExternalGame({
  required BuildContext context,
  required GameModel game,
  required SystemModel system,
  required VoidCallback onGameClosed,
  Future<void> Function(BuildContext context, GameLaunchResult result)?
  onLaunchFailed,
}) async {
  Future<void> fail(String message, [String? details]) async {
    GameService.clearLaunchPending();
    if (onLaunchFailed != null && context.mounted) {
      await onLaunchFailed(context, GameLaunchResult.failure(message, details));
    }
  }

  GameService.beginLaunchPending();
  final entry = await ExternalGamesRepository.byPath(game.romPath);
  if (!context.mounted) return GameService.clearLaunchPending();
  if (entry == null) {
    return fail('This entry is no longer in the library.', game.romPath);
  }
  final problem = LaunchPlanner.problem(entry);
  if (problem != null) return fail(problem);

  final music = MusicPlayerService();
  await music.pauseForGame();
  String? session;
  final watch = AwayWatch();
  try {
    if (!context.mounted) return;
    // The PC starts the game during the boot animation.
    final onPc = await PcHelper.handles(entry) ? _PcLaunch(entry) : null;
    if (!context.mounted) return;
    await playBootAnimationFor(context, system, game);
    if (!context.mounted) return;
    if (onPc != null && !await _waitForPc(context, onPc)) {
      onGameClosed();
      return;
    }
    if (!context.mounted) return;

    final attempts = LaunchPlanner.plan(
      entry,
      appShortcut: await UltimateDatabase.setting('steam_link_shortcut') ?? '',
    );
    final startedAt = DateTime.now();
    // Stored before leaving: iOS may end RewindBox while the game runs. The
    // question is then asked at the next start.
    session = await PlaySessionsRepository.start(
      ref: entry.ref,
      title: entry.title,
      confidence: SessionConfidence.estimated,
      at: startedAt,
    );
    final used = await _open(attempts, watch);
    if (used == null) {
      await PlaySessionsRepository.discard(session);
      session = null;
      await fail(
        'iOS refused every launch method of this game.',
        attempts
            .map((attempt) => '${attempt.label}: '
                '${attempt.uri ?? attempt.bundleId}')
            .join('\n'),
      );
      return;
    }
    await GameService.recordGamePlayed(game);
    if (!context.mounted) return;
    await showExternalSession(
      context,
      session: PlaySession(
        id: session,
        ref: entry.ref,
        title: entry.title,
        kind: entry.ref.kind,
        startedAt: startedAt,
        seconds: 0,
        confidence: SessionConfidence.estimated,
        isOpen: true,
      ),
      romPath: entry.romPath,
      used: used,
      watch: watch,
      onPc: onPc?.result != null,
    );
    onGameClosed();
  } catch (error, stack) {
    LoggerService.instance.e(
      'Ultimate: external launch failed',
      error: error,
      stackTrace: stack,
    );
    if (session != null) await PlaySessionsRepository.discard(session);
    await fail('The game could not be launched.', '$error');
  } finally {
    watch.dispose();
    GameService.clearLaunchPending();
    await music.resumeAfterGame();
  }
}

/// The request to the PC, kept for the dialog and for what follows.
class _PcLaunch {
  _PcLaunch(ExternalGame game) : title = game.title {
    done = PcHelper.launch(game).then<void>(
      (value) => result = value,
      onError: (Object error) => problem = error is FormatException
          ? error.message
          : 'The PC did not answer.',
    );
  }

  final String title;
  late final Future<void> done;
  PcLaunchResult? result;
  String? problem;
}

/// Waits for the PC. False when the user gives up.
Future<bool> _waitForPc(BuildContext context, _PcLaunch launch) async {
  if (launch.result == PcLaunchResult.running) return true;
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _PcDialog(launch),
      ) ??
      false;
}

class _PcDialog extends StatefulWidget {
  const _PcDialog(this.launch);
  final _PcLaunch launch;

  @override
  State<_PcDialog> createState() => _PcDialogState();
}

class _PcDialogState extends State<_PcDialog> {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.launch.done.then((_) {
        if (!mounted || _closed) return;
        widget.launch.problem == null ? _close(true) : setState(() {});
      }),
    );
  }

  void _close(bool open) {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop(open);
  }

  @override
  Widget build(BuildContext context) {
    final problem = widget.launch.problem;
    return UltimateNavScope(
      onBack: () => _close(false),
      child: Dialog(
        insetPadding: EdgeInsets.symmetric(horizontal: 40.r, vertical: 16.r),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 420.r),
          child: SingleChildScrollView(
            padding: EdgeInsets.all(16.r),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  problem == null
                      ? 'Starting ${widget.launch.title} on your PC'
                      : 'The game was not started on your PC',
                  style: TextStyle(fontSize: 14.r, fontWeight: FontWeight.w700),
                ),
                SizedBox(height: 10.r),
                if (problem == null)
                  const LinearProgressIndicator()
                else
                  Text(problem, style: TextStyle(fontSize: 11.r)),
                SizedBox(height: 12.r),
                UltimateTile(
                  icon: Icons.cast_rounded,
                  title: problem == null
                      ? 'Open Steam Link now'
                      : 'Open Steam Link anyway',
                  onTap: () => _close(true),
                ),
                UltimateTile(
                  icon: Icons.close_rounded,
                  title: 'Cancel',
                  onTap: () => _close(false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<LaunchAttempt?> _open(
  List<LaunchAttempt> attempts,
  AwayWatch watch,
) async {
  for (final attempt in attempts) {
    try {
      final uri = attempt.uri;
      if (uri == null) {
        // The private call can answer yes without opening anything.
        if (await DirectAppLauncher.open(attempt.bundleId) &&
            await watch.left(const Duration(milliseconds: 2500))) {
          return attempt;
        }
      } else if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return attempt;
      }
    } catch (error) {
      LoggerService.instance.w('Ultimate: ${attempt.label} refused: $error');
    }
  }
  return null;
}

/// Asks about sessions that were open when iOS ended RewindBox.
Future<void> resolveOpenExternalSessions(BuildContext context) async {
  for (final session in await PlaySessionsRepository.open()) {
    if (session.kind == GameKind.emulated) continue;
    if (!context.mounted) return;
    String? romPath;
    for (final game in await ExternalGamesRepository.all()) {
      if (game.ref == session.ref) romPath = game.romPath;
    }
    if (!context.mounted) return;
    await showExternalSession(
      context,
      session: session,
      romPath: romPath,
      returned: true,
    );
  }
}

Future<void> showExternalSession(
  BuildContext context, {
  required PlaySession session,
  required String? romPath,
  LaunchAttempt? used,
  AwayWatch? watch,
  bool onPc = false,
  bool returned = false,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _ExternalSessionDialog(
    session: session,
    romPath: romPath,
    used: used,
    watch: watch,
    onPc: onPc,
    returned: returned,
  ),
);

class _ExternalSessionDialog extends StatefulWidget {
  const _ExternalSessionDialog({
    required this.session,
    required this.romPath,
    required this.used,
    required this.watch,
    required this.onPc,
    required this.returned,
  });

  final PlaySession session;
  final String? romPath;
  final LaunchAttempt? used;
  final AwayWatch? watch;
  final bool onPc;
  final bool returned;

  @override
  State<_ExternalSessionDialog> createState() => _ExternalSessionDialogState();
}

class _ExternalSessionDialogState extends State<_ExternalSessionDialog> {
  /// After a longer absence the time is asked, whatever the setting: the
  /// game was most likely left open. Shorter when iOS closed RewindBox, as
  /// the end of the game is then unknown.
  int get _plausibleMinutes => (widget.returned ? 4 : 12) * 60;

  late bool _returned = widget.returned;
  int _minutes = 0;
  int _awayMinutes = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final watch = widget.watch;
    if (_returned) {
      _propose(DateTime.now().difference(widget.session.startedAt));
      WidgetsBinding.instance.addPostFrameCallback((_) => _settle());
    } else if (watch != null) {
      watch.onReturn = _onReturn;
      if (watch.returnedAt != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _onReturn());
      }
    }
  }

  @override
  void dispose() {
    widget.watch?.onReturn = null;
    super.dispose();
  }

  void _propose(Duration away) {
    _awayMinutes = away.inMinutes < 0 ? 0 : away.inMinutes;
    _minutes = _awayMinutes > _plausibleMinutes ? 0 : _awayMinutes;
  }

  Future<void> _onReturn() async {
    if (_returned || !mounted) return;
    setState(() {
      _returned = true;
      _propose(widget.watch?.away ?? Duration.zero);
    });
    await _settle();
  }

  /// Records without asking, unless the user wants to be asked or the time
  /// is not believable.
  Future<void> _settle() async {
    final mode = await ExternalTimeMode.load();
    if (!mounted) return;
    if (mode == ExternalTimeMode.off) {
      await _finish(0, SessionConfidence.estimated);
    } else if (mode == ExternalTimeMode.estimate &&
        _awayMinutes <= _plausibleMinutes) {
      await _finish(_minutes, SessionConfidence.estimated, automatic: true);
    }
  }

  Future<void> _finish(
    int minutes,
    SessionConfidence confidence, {
    bool automatic = false,
  }) async {
    if (_saving) return;
    setState(() => _saving = true);
    final session = widget.session;
    try {
      if (minutes <= 0) {
        await PlaySessionsRepository.discard(session.id);
      } else {
        final seconds = minutes * 60;
        await PlaySessionsRepository.close(
          session.id,
          seconds: seconds,
          at: session.startedAt.add(Duration(seconds: seconds)),
          confidence: confidence,
        );
        final romPath = widget.romPath;
        if (romPath != null) {
          await GameRepository.updatePlayTime(romPath, seconds);
        }
      }
      await BacklogRepository.notePlayed(session.ref);
      if (automatic && minutes > 0 && mounted) {
        notify(
          context,
          '${formatPlayTime(minutes * 60)} added to ${session.title}.',
        );
      }
    } catch (error) {
      LoggerService.instance.e('Ultimate: playtime not saved: $error');
      if (mounted) notify(context, describeError(error), error: true);
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _change(int step) => setState(
    () => _minutes = (_minutes + step).clamp(0, 24 * 60),
  );

  @override
  Widget build(BuildContext context) => UltimateNavScope(
    onBack: () {
      if (!_returned) unawaited(_onReturn());
    },
    child: PopScope(
      canPop: false,
      child: Dialog(
        insetPadding: EdgeInsets.symmetric(horizontal: 40.r, vertical: 16.r),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 420.r),
          child: SingleChildScrollView(
            padding: EdgeInsets.all(16.r),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _returned ? _question() : _waiting(),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _title(String text) => Padding(
    padding: EdgeInsets.only(bottom: 8.r),
    child: Text(
      text,
      style: TextStyle(fontSize: 14.r, fontWeight: FontWeight.w700),
    ),
  );

  List<Widget> _waiting() {
    final used = widget.used;
    final streamed = widget.session.kind == GameKind.streamed;
    return [
      Row(
        children: [
          Icon(
            streamed ? Icons.cast_connected_rounded : Icons.launch_rounded,
            size: 22.r,
            color: Theme.of(context).colorScheme.primary,
          ),
          SizedBox(width: 10.r),
          Expanded(
            child: _title(
              streamed
                  ? 'Streaming ${widget.session.title}'
                  : 'Playing ${widget.session.title}',
            ),
          ),
        ],
      ),
      if (used != null)
        Padding(
          padding: EdgeInsets.only(bottom: 10.r),
          child: Text(
            used.opensGame
                ? 'Opened with ${used.label}.'
                : widget.onPc
                ? 'Started on your PC. Opened ${used.label}.'
                : 'Opened ${used.label}. Choose the game there: '
                      'it cannot be started directly.',
            style: TextStyle(fontSize: 11.r),
          ),
        ),
      UltimateTile(
        icon: Icons.check_rounded,
        title: 'I am back',
        onTap: () => unawaited(_onReturn()),
      ),
    ];
  }

  List<Widget> _question() => [
    _title('How long did you play ${widget.session.title}?'),
    Text(
      _awayMinutes > _plausibleMinutes
          ? 'You were away for a long time, so nothing is proposed.'
          : 'Proposed from the time RewindBox was in the background. '
                'Correct it if you used other apps.',
      style: TextStyle(fontSize: 11.r),
    ),
    SizedBox(height: 10.r),
    Center(
      child: Text(
        formatPlayTime(_minutes * 60),
        style: TextStyle(fontSize: 24.r, fontWeight: FontWeight.w700),
      ),
    ),
    SizedBox(height: 10.r),
    Wrap(
      alignment: WrapAlignment.center,
      spacing: 6.r,
      runSpacing: 6.r,
      children: [
        for (final step in const [-60, -5, -1, 1, 5, 60])
          UltimateButton(
            icon: step < 0 ? Icons.remove_rounded : Icons.add_rounded,
            label: '${step.abs()} min',
            onTap: () => _change(step),
          ),
      ],
    ),
    SizedBox(height: 12.r),
    UltimateTile(
      icon: Icons.check_rounded,
      title: _minutes == 0 ? 'Close without playtime' : 'Save',
      onTap: _saving
          ? null
          : () => unawaited(_finish(_minutes, SessionConfidence.confirmed)),
    ),
    if (_minutes > 0)
      UltimateTile(
        icon: Icons.close_rounded,
        title: 'Do not record it',
        onTap: _saving
            ? null
            : () => unawaited(_finish(0, SessionConfidence.confirmed)),
      ),
  ];
}
