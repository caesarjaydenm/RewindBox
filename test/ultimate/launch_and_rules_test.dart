import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neostation/data/datasources/sqlite_database_service.dart';
import 'package:neostation/themes/glacier_theme.dart';
import 'package:neostation/ultimate/data/backlog_status.dart';
import 'package:neostation/ultimate/data/external_game.dart';
import 'package:neostation/ultimate/data/game_ref.dart';
import 'package:neostation/ultimate/services/boot_animation_service.dart';
import 'package:neostation/ultimate/services/direct_app_launcher.dart';
import 'package:neostation/ultimate/services/launch_providers.dart';
import 'package:neostation/ultimate/services/steam_library_service.dart';
import 'package:neostation/utils/nav_tabs.dart';

ExternalGame entry(
  String system,
  LaunchMethod method, {
  String url = '',
  String shortcut = '',
  String appId = '',
}) => ExternalGame(
  id: 'g1',
  system: system,
  filename: 'g1.x',
  title: 'Game',
  method: method,
  launchUrl: url,
  shortcutName: shortcut,
  steamAppId: appId,
);

void main() {
  test('the NFS shortcut gives the expected address', () {
    final game = entry('ios', LaunchMethod.shortcut, shortcut: 'NFSMW');
    expect(LaunchPlanner.problem(game), isNull);
    expect(
      LaunchPlanner.plan(game).single.uri.toString(),
      'shortcuts://run-shortcut?name=NFSMW',
    );
    expect(
      LaunchPlanner.shortcut('My Game & Co').toString(),
      'shortcuts://run-shortcut?name=My%20Game%20%26%20Co',
    );
  });

  test('a full shortcut address also works as a custom URL', () {
    const address = 'shortcuts://run-shortcut?name=NFSMW';
    final plan = LaunchPlanner.plan(
      entry('ios', LaunchMethod.url, url: address),
    );
    expect(plan.single.uri.toString(), address);
  });

  test('unusable entries are explained before launching', () {
    expect(LaunchPlanner.problem(entry('ios', LaunchMethod.shortcut)), isNotNull);
    expect(LaunchPlanner.problem(entry('ios', LaunchMethod.provider)), isNotNull);
    for (final url in ['', 'game', 'tel:123', 'javascript:alert(1)', 'file:///x']) {
      expect(
        LaunchPlanner.problem(entry('ios', LaunchMethod.url, url: url)),
        isNotNull,
        reason: url,
      );
    }
  });

  test('Steam Link opens the app and does not claim to start the game', () {
    final plan = LaunchPlanner.plan(
      entry('steam', LaunchMethod.provider, appId: '620'),
      appShortcut: 'Steam Link',
    );
    expect(plan.first.uri, isNull);
    expect(plan.first.bundleId, 'com.valvesoftware.SteamLink17');
    expect(plan.last.uri.toString(), contains('name=Steam%20Link'));
    // That address belongs to Remote Play invitations.
    expect(plan.any((attempt) => attempt.uri?.scheme == 'steamlink'), isFalse);
    expect(plan.every((attempt) => !attempt.opensGame), isTrue);
  });

  test('a PC game falls back from its own link to Steam Link', () {
    final plan = LaunchPlanner.plan(
      entry('steam', LaunchMethod.url, url: 'moonlight://x'),
    );
    expect(plan.first.uri!.scheme, 'moonlight');
    expect(plan.first.opensGame, isTrue);
    expect(plan.last.uri!.scheme, 'shortcuts');
  });

  test('a native game with an identifier is opened directly first', () {
    const game = ExternalGame(
      id: 'g1',
      system: 'ios',
      filename: 'g1.x',
      title: 'NFS',
      method: LaunchMethod.shortcut,
      shortcutName: 'NFSMW',
      bundleId: 'com.bep1s.nfsmwios',
    );
    final plan = LaunchPlanner.plan(game);
    expect(plan.first.bundleId, 'com.bep1s.nfsmwios');
    expect(plan.last.uri!.scheme, 'shortcuts');
  });

  test('the identifier also takes the team added by the sideloading tool', () {
    expect(
      DirectAppLauncher.candidates(
        'com.bep1s.nfsmwios',
        'com.rewindbox.ultimate.test.ABCDE12345',
      ),
      ['com.bep1s.nfsmwios', 'com.bep1s.nfsmwios.ABCDE12345'],
    );
    expect(
      DirectAppLauncher.candidates('a.b', 'com.neogamelab.neostation'),
      ['a.b'],
    );
  });

  test('a library scan never removes native or streamed games', () {
    final path = ExternalSystems.pathFor('ios', 'g1');
    expect(
      SqliteDatabaseService.isPersistentExternalLibraryPath(path),
      isTrue,
    );
    expect(ExternalSystems.idFromPath(path), 'g1');
    expect(ExternalSystems.idFromPath('/roms/ps2/a.iso'), isNull);
  });

  test('boot animation: game, then platform, then default', () {
    bool play(
      String system, {
      bool global = true,
      bool? platform,
      bool? game,
    }) => BootAnimationService.shouldPlay(
      global: global,
      system: system,
      platform: BootChoice(enabled: platform),
      game: BootChoice(enabled: game),
    );
    expect(play('ios'), isTrue);
    expect(play('ios', global: false, game: true), isFalse);
    expect(play('ps2'), isFalse, reason: 'it shows its own start-up');
    expect(play('ps2', platform: true), isTrue);
    expect(play('ps2', platform: true, game: false), isFalse);
  });

  test('backlog dates follow the rules of Tonkatsu Box', () {
    final day1 = DateTime(2026), day2 = DateTime(2026, 2);
    const none = BacklogDates(null, null);
    final started = none.after(BacklogStatus.inProgress, day1);
    expect(started.startedAt, day1);
    final done = started.after(BacklogStatus.completed, day2);
    expect((done.startedAt, done.completedAt), (day1, day2));
    final again = done.after(BacklogStatus.replaying, DateTime(2027));
    expect((again.startedAt, again.completedAt), (day1, day2));
    expect(done.after(BacklogStatus.notStarted, day2).startedAt, isNull);
    expect(
      statusAfterPlaying(BacklogStatus.planned),
      BacklogStatus.inProgress,
    );
    expect(statusAfterPlaying(BacklogStatus.completed), isNull);
    expect(statusAfterPlaying(BacklogStatus.dropped), isNull);
  });

  test('the Steam answer is read, and an empty one is explained', () {
    final games = SteamLibraryService.parseOwnedGames(
      '{"response":{"game_count":2,"games":['
      '{"appid":620,"name":"Portal 2","playtime_forever":90},'
      '{"appid":400,"name":"Portal"}]}}',
    );
    expect(games.map((game) => game.name), ['Portal', 'Portal 2']);
    expect(games.last.minutes, 90);
    expect(
      () => SteamLibraryService.parseOwnedGames('{"response":{}}'),
      throwsFormatException,
    );
  });

  test('every tab has its glyph in the Glacier style', () {
    for (final tab in NavTab.values) {
      expect(File(glacierNavGlyphAsset(tab.name)).existsSync(), isTrue);
    }
  });
}
