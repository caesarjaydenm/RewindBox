import 'package:flutter/widgets.dart';
import 'package:neostation/services/logger_service.dart';

import 'data/external_game.dart';
import 'data/external_games_repository.dart';
import 'data/game_ref.dart';
import 'data/collections_repository.dart';
import 'data/play_sessions_repository.dart';
import 'data/playtime_ledger.dart';
import 'data/ultimate_database.dart';
import 'services/backup_service.dart';
import 'services/external_launch.dart';

/// Hooks called by the original app. Each one isolates its failures: the
/// library works as before when the additive storage does not.
abstract final class UltimateStartup {
  static bool _started = false;

  /// Before a library scan, once the platform definitions are in place.
  static Future<void> beforeScan() async {
    await _guard('library snapshot', BackupService.firstRunSnapshot);
    await _guard('added games', ExternalGamesRepository.reconcile);
    await _guard('first game', _addFirstGame);
    await _guard('playtime record', PlaytimeLedger.capture);
    await _guard('collections', CollectionsRepository.all);
  }

  /// After a library scan, which may have recreated rows at new paths.
  static Future<void> afterScan() async {
    await _guard('playtime restoration', () async {
      final restored = await PlaytimeLedger.restore();
      if (restored > 0) {
        LoggerService.instance.i('Ultimate: $restored playtimes restored.');
      }
    });
  }

  /// The test game of the development plan, added once. Removing it is final.
  static Future<void> _addFirstGame() async {
    const flag = 'first_game_added';
    if (await UltimateDatabase.setting(flag) != null) return;
    await ExternalGamesRepository.save(
      ExternalGamesRepository.draft(
        system: ExternalSystems.ios,
        title: 'Need for Speed: Most Wanted (2005)',
        method: LaunchMethod.shortcut,
      ).copyWith(
        shortcutName: 'NFSMW',
        releaseYear: '2005',
        originalPlatform: 'Xbox 360',
        bundleId: 'com.bep1s.nfsmwios',
      ),
    );
    await UltimateDatabase.saveSetting(flag, '1');
  }

  /// Once, when the main screen is shown.
  static Future<void> onMainScreen(BuildContext context) async {
    if (_started) return;
    _started = true;
    await _guard('session recovery', PlaySessionsRepository.recoverInterrupted);
    if (!context.mounted) return;
    await _guard(
      'open sessions',
      () => resolveOpenExternalSessions(context),
    );
    // Once the first scan and its artwork had time to settle.
    await Future<void>.delayed(const Duration(seconds: 30));
    await _guard('automatic backup', BackupService.automatic);
  }

  static Future<void> _guard(
    String what,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (error, stack) {
      LoggerService.instance.e(
        'Ultimate: $what failed',
        error: error,
        stackTrace: stack,
      );
    }
  }
}
