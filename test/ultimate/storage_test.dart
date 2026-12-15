import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neostation/repositories/game_repository.dart';
import 'package:neostation/ultimate/data/backlog_repository.dart';
import 'package:neostation/ultimate/data/backlog_status.dart';
import 'package:neostation/ultimate/data/collections_repository.dart';
import 'package:neostation/ultimate/data/external_games_repository.dart';
import 'package:neostation/ultimate/data/game_ref.dart';
import 'package:neostation/ultimate/data/play_session.dart';
import 'package:neostation/ultimate/data/play_sessions_repository.dart';
import 'package:neostation/ultimate/data/playtime_ledger.dart';
import 'package:neostation/ultimate/data/ultimate_database.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../database_test_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final helper = DatabaseTestHelper();
  late dynamic library;
  late Directory root;
  late sqlite.Database own;

  setUp(() async {
    library = await helper.setUp();
    root = await Directory.systemTemp.createTemp('ultimate');
    own = sqlite.sqlite3.openInMemory();
    UltimateDatabase.useForTesting(own, root: root);
    await library.execute(
      "INSERT INTO app_systems (id, real_name, folder_name) "
      "VALUES ('ios', 'iOS', 'ios')",
    );
  });

  tearDown(() async {
    UltimateDatabase.resetForTesting();
    own.close();
    await root.delete(recursive: true);
    await helper.tearDown();
  });

  test('an iOS game is a library row, and survives losing that row', () async {
    final draft = ExternalGamesRepository.draft(
      system: ExternalSystems.ios,
      title: 'Need for Speed: Most Wanted (2005)',
    ).copyWith(shortcutName: 'NFSMW', originalPlatform: 'Xbox 360');
    await ExternalGamesRepository.save(draft);
    var games = await GameRepository.getGamesBySystem('ios');
    expect(games.single.titleName, 'Need for Speed: Most Wanted (2005)');

    await GameRepository.updatePlayTime(draft.romPath, 600);
    await GameRepository.toggleRomFavoriteByPath(draft.romPath);
    await ExternalGamesRepository.reconcile();

    // What the original RewindBox does with a platform it does not know.
    await library.execute("DELETE FROM user_roms WHERE app_system_id = 'ios'");
    await ExternalGamesRepository.reconcile();
    games = await GameRepository.getGamesBySystem('ios');
    expect(games.single.playTime, 600);
    expect(games.single.isFavorite, isTrue);
  });

  test('removing an entry keeps its history and clears references', () async {
    final game = ExternalGamesRepository.draft(
      system: ExternalSystems.ios,
      title: 'Game',
    ).copyWith(shortcutName: 'Game');
    await ExternalGamesRepository.save(game);
    final collection = await CollectionsRepository.create('Racing');
    await CollectionsRepository.add(collection, game.ref, game.title);
    await PlaySessionsRepository.addManual(
      ref: game.ref,
      title: game.title,
      seconds: 300,
      endedAt: DateTime(2026, 12, 15),
    );
    await ExternalGamesRepository.delete(game);
    expect(await GameRepository.getGamesBySystem('ios'), isEmpty);
    expect(await CollectionsRepository.entries(collection), isEmpty);
    expect((await PlaySessionsRepository.closed()).single.seconds, 300);
  });

  test('a game can be in several collections, in a chosen order', () async {
    const a = GameRef('ps2', 'a'), b = GameRef('ios', 'b');
    final first = await CollectionsRepository.create('One');
    final second = await CollectionsRepository.create('Two');
    await CollectionsRepository.add(first, a, 'A');
    await CollectionsRepository.add(first, b, 'B');
    await CollectionsRepository.add(first, b, 'B');
    await CollectionsRepository.add(second, a, 'A');
    expect(await CollectionsRepository.containing(a), {first, second});
    await CollectionsRepository.reorder(first, [b, a]);
    expect(
      (await CollectionsRepository.entries(first)).map((entry) => entry.ref),
      [b, a],
    );
    await CollectionsRepository.move(second, -1);
    expect((await CollectionsRepository.all()).first.id, second);
    await CollectionsRepository.delete(first);
    expect(await CollectionsRepository.containing(a), {second});
    expect(() => CollectionsRepository.create('  '), throwsFormatException);
  });

  test('interrupted sessions: emulators are kept, others stay open', () async {
    final at = DateTime(2026, 12, 15);
    Future<String> start(GameRef ref) => PlaySessionsRepository.start(
      ref: ref,
      title: ref.filename,
      confidence: SessionConfidence.verified,
      at: at,
    );
    final played = await start(const GameRef('ps2', 'played'));
    await PlaySessionsRepository.update(played, 120, at);
    await start(const GameRef('ps2', 'crashed at once'));
    await start(const GameRef('ios', 'native'));
    await PlaySessionsRepository.recoverInterrupted();
    expect((await PlaySessionsRepository.closed()).single.seconds, 120);
    expect((await PlaySessionsRepository.open()).single.ref.system, 'ios');
  });

  test('playing moves a tracked game to Playing, and adds no other', () async {
    const ref = GameRef('ps2', 'a');
    await BacklogRepository.notePlayed(ref);
    expect(await BacklogRepository.all(), isEmpty);
    await BacklogRepository.setStatus(ref, 'A', BacklogStatus.planned);
    await BacklogRepository.notePlayed(ref);
    final entry = (await BacklogRepository.find(ref))!;
    expect(entry.status, BacklogStatus.inProgress);
    expect(entry.dates.startedAt, isNotNull);
    await BacklogRepository.setRating(entry, 14);
    expect((await BacklogRepository.find(ref))!.rating, 10);
  });

  test('playtime survives an update that moves every file', () async {
    const ref = GameRef('ios', 'game.iso');
    Future<void> row(String folder, int seconds, int favorite) =>
        library.execute(
          "INSERT INTO user_roms (app_system_id, filename, rom_path, "
          "play_time, is_favorite) VALUES ('ios', 'game.iso', ?, ?, ?)",
          ['/$folder/game.iso', seconds, favorite],
        );
    Future<(int?, bool)> stored() async {
      final game = (await GameRepository.getGamesBySystem('ios')).single;
      return (game.playTime, game.isFavorite);
    }

    await row('old', 7200, 1);
    await PlaytimeLedger.capture();
    await library.execute('DELETE FROM user_roms');
    await row('new', 0, 0);
    expect(await PlaytimeLedger.restore(), 1);
    expect(await stored(), (7200, true));
    expect(await PlaytimeLedger.restore(), 0, reason: 'nothing left to do');

    // A few minutes in an emptied library do not replace the record.
    await library.execute('UPDATE user_roms SET play_time = 60');
    await PlaytimeLedger.capture();
    await PlaytimeLedger.restore();
    expect((await stored()).$1, 7200);

    // The reset of RewindBox's own game options does.
    await library.execute('UPDATE user_roms SET play_time = 0');
    await PlaytimeLedger.note(ref, 0);
    await PlaytimeLedger.capture();
    await PlaytimeLedger.restore();
    expect((await stored()).$1, 0);
  });
}
