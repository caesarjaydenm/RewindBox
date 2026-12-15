import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:neostation/models/game_model.dart';
import 'package:neostation/models/system_model.dart';
import 'package:neostation/services/logger_service.dart';

import '../data/backlog_repository.dart';
import '../data/game_ref.dart';
import '../data/play_session.dart';
import '../data/play_sessions_repository.dart';

/// Foreground time of an engine that runs inside RewindBox.
///
/// Pure arithmetic, so it can be tested without a device: [credit] takes the
/// wall time since the previous credit and removes what was spent in the
/// background.
class ForegroundClock {
  DateTime? _awaySince;
  Duration _away = Duration.zero;

  void leave(DateTime now) => _awaySince ??= now;

  void comeBack(DateTime now) {
    final since = _awaySince;
    if (since == null) return;
    if (now.isAfter(since)) _away += now.difference(since);
    _awaySince = null;
  }

  int credit(int elapsedSeconds, DateTime now) {
    final since = _awaySince;
    if (since != null) {
      // The timer can fire before iOS reports the return to the foreground.
      if (now.isAfter(since)) _away += now.difference(since);
      _awaySince = now;
    }
    final away = _away.inSeconds;
    _away -= Duration(seconds: away);
    final active = elapsedSeconds - away;
    return active < 0 ? 0 : active;
  }
}

/// Records one row per emulator session next to the existing playtime.
///
/// Driven by `GameSessionManager`; a failure here is logged and never
/// affects the game or its lifetime playtime.
class PlaySessionRecorder with WidgetsBindingObserver {
  PlaySessionRecorder._();
  static final PlaySessionRecorder instance = PlaySessionRecorder._();
  static final _log = LoggerService.instance;

  ForegroundClock? _clock;
  GameRef? _ref;
  Future<String?>? _session;
  int _seconds = 0;

  static bool isEmbeddedEngine(String? executable) =>
      executable != null &&
      executable.startsWith('ios_') &&
      executable.endsWith('_internal');

  void begin(SystemModel system, GameModel game, String? executable) {
    _detach();
    final embedded = isEmbeddedEngine(executable);
    if (embedded) {
      _clock = ForegroundClock();
      WidgetsBinding.instance.addObserver(this);
    }
    _seconds = 0;
    final ref = _ref = GameRef.ofGame(game, system.folderName);
    _session = _guard(
      () => PlaySessionsRepository.start(
        ref: ref,
        title: game.name,
        confidence: embedded
            ? SessionConfidence.verified
            : SessionConfidence.estimated,
        at: DateTime.now(),
      ),
    );
  }

  /// Returns the seconds to add to the lifetime playtime.
  int credit(int elapsedSeconds) {
    final now = DateTime.now();
    final active = _clock?.credit(elapsedSeconds, now) ?? elapsedSeconds;
    if (active > 0) {
      _seconds += active;
      final total = _seconds;
      final session = _session;
      unawaited(
        _guard<void>(() async {
          final id = await session;
          if (id != null) await PlaySessionsRepository.update(id, total, now);
        }),
      );
    }
    return active;
  }

  Future<void> finish() async {
    final session = _session;
    final seconds = _seconds;
    final ref = _ref;
    _detach();
    await _guard<void>(() async {
      final id = await session;
      if (id == null) return;
      if (seconds == 0) {
        await PlaySessionsRepository.discard(id);
      } else {
        await PlaySessionsRepository.close(
          id,
          seconds: seconds,
          at: DateTime.now(),
        );
        if (ref != null) await BacklogRepository.notePlayed(ref);
      }
    });
  }

  void cancel() {
    final session = _session;
    _detach();
    unawaited(
      _guard<void>(() async {
        final id = await session;
        if (id != null) await PlaySessionsRepository.discard(id);
      }),
    );
  }

  void _detach() {
    if (_clock != null) WidgetsBinding.instance.removeObserver(this);
    _clock = null;
    _ref = null;
    _session = null;
    _seconds = 0;
  }

  static Future<T?> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (error) {
      _log.e('Ultimate: session history not written: $error');
      return null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final now = DateTime.now();
    if (state == AppLifecycleState.resumed) {
      _clock?.comeBack(now);
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _clock?.leave(now);
    }
  }
}
