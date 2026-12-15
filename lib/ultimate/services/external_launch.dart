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
import '../data/external_games_repository.dart';
import '../data/game_ref.dart';
import '../data/play_session.dart';
import '../data/play_sessions_repository.dart';
import '../data/ultimate_database.dart';
import '../widgets/boot_animation_overlay.dart';
import '../widgets/ultimate_ui.dart';
import 'boot_animation_service.dart';
import 'launch_providers.dart';
import 'play_statistics.dart';

/// What to do with the time spent in another app.
enum ExternalTimeMode {
  ask('ask', 'Ask me when I return'),
  estimate('estimate', 'Save the time away as an estimate'),
  off('off', 'Do not record it');

  const ExternalTimeMode(this.value, this.label);
  final String value;
  final String label;

  static Future<ExternalTimeMode> load() async {
    final saved = await UltimateDatabase.setting('external_time');
    return values.firstWhere((mode) => mode.value == saved, orElse: () => ask);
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
  try {
    if (!context.mounted) return;
    await playBootAnimationFor(context, system, game);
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
    final used = await _open(attempts);
    if (used == null) {
      await PlaySessionsRepository.discard(session);
      session = null;
      await fail(
        'iOS refused every launch method of this game.',
        attempts.map((attempt) => '${attempt.label}: ${attempt.uri}').join('\n'),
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
    GameService.clearLaunchPending();
    await music.resumeAfterGame();
  }
}

Future<LaunchAttempt?> _open(List<LaunchAttempt> attempts) async {
  for (final attempt in attempts) {
    try {
      if (await launchUrl(attempt.uri, mode: LaunchMode.externalApplication)) {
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
  bool returned = false,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _ExternalSessionDialog(
    session: session,
    romPath: romPath,
    used: used,
    returned: returned,
  ),
);

class _ExternalSessionDialog extends StatefulWidget {
  const _ExternalSessionDialog({
    required this.session,
    required this.romPath,
    required this.used,
    required this.returned,
  });

  final PlaySession session;
  final String? romPath;
  final LaunchAttempt? used;
  final bool returned;

  @override
  State<_ExternalSessionDialog> createState() => _ExternalSessionDialogState();
}

class _ExternalSessionDialogState extends State<_ExternalSessionDialog>
    with WidgetsBindingObserver {
  /// Longer absences are proposed as zero: the app was most likely left
  /// open, not played.
  static const int _plausibleMinutes = 12 * 60;

  DateTime? _leftAt;
  late bool _returned = widget.returned;
  int _minutes = 0;
  int _awayMinutes = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_returned) _propose(DateTime.now().difference(widget.session.startedAt));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _propose(Duration away) {
    _awayMinutes = away.inMinutes < 0 ? 0 : away.inMinutes;
    _minutes = _awayMinutes > _plausibleMinutes ? 0 : _awayMinutes;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_returned) return;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _leftAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed && _leftAt != null) {
      unawaited(_onReturn());
    }
  }

  Future<void> _onReturn() async {
    if (_returned || !mounted) return;
    final left = _leftAt;
    setState(() {
      _returned = true;
      _propose(left == null ? Duration.zero : DateTime.now().difference(left));
    });
    final mode = await ExternalTimeMode.load();
    if (!mounted) return;
    if (mode == ExternalTimeMode.off) {
      await _finish(0, SessionConfidence.estimated);
    } else if (mode == ExternalTimeMode.estimate &&
        _awayMinutes <= _plausibleMinutes) {
      await _finish(_minutes, SessionConfidence.estimated);
    }
  }

  Future<void> _finish(int minutes, SessionConfidence confidence) async {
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
