// The pages of RewindBox Ultimate on an iPhone-sized landscape screen. The
// pictures are written to build/ultimate/screens for a person to look at.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neostation/providers/file_provider.dart';
import 'package:neostation/themes/glacier_theme.dart';
import 'package:neostation/ultimate/data/backlog_repository.dart';
import 'package:neostation/ultimate/data/backlog_status.dart';
import 'package:neostation/ultimate/data/collections_repository.dart';
import 'package:neostation/ultimate/data/game_ref.dart';
import 'package:neostation/ultimate/data/ultimate_database.dart';
import 'package:neostation/ultimate/screens/backlog_screen.dart';
import 'package:neostation/ultimate/screens/collections_screen.dart';
import 'package:neostation/ultimate/screens/playtime_editor.dart';
import 'package:neostation/ultimate/widgets/backlog_widgets.dart';
import 'package:neostation/ultimate/widgets/ultimate_ui.dart';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../database_test_helper.dart';

class _Files extends FileProvider {
  _Files(this.root);
  final String root;
  @override
  bool get isInitialized => true;
  @override
  String getMediaPath(String system, String type, String rom, String ext) =>
      path.join(
        root,
        'media',
        system,
        type,
        '${FileProvider.stripRomExtension(rom)}.$ext',
      );
  @override
  String getMediaDirectoryPath() => path.join(root, 'media');
  @override
  List<String> getEsdeMediaCandidates(String s, String t, String r) => const [];
}

const _games = [
  ('Need for Speed Most Wanted', BacklogStatus.inProgress, 9, 45240),
  ('Sample Quest', BacklogStatus.inProgress, null, 5400),
  ('Harbor Nights', BacklogStatus.planned, null, 0),
  ('A Game With a Remarkably Long Name: Definitive Edition',
   BacklogStatus.notStarted, null, 0),
  ('Orbit Runner', BacklogStatus.completed, 8, 72000),
  ('Paper Kingdom', BacklogStatus.completed, 10, 36000),
  ('Dust', BacklogStatus.dropped, 4, 900),
  ('Tidal', BacklogStatus.planned, null, 0),
];

Future<void> _fonts() async {
  final cache = path.join(
    path.dirname(path.dirname(path.dirname(Platform.resolvedExecutable))),
    'material_fonts',
  );
  final folder = [
    cache,
    if (Platform.environment['FLUTTER_ROOT'] case final String root)
      path.join(root, 'bin', 'cache', 'artifacts', 'material_fonts'),
  ].map(Directory.new).where((folder) => folder.existsSync()).firstOrNull;
  if (folder == null) return;
  Future<void> load(String family, List<String> names) async {
    final loader = FontLoader(family);
    for (final name in names) {
      final bytes = File(path.join(folder.path, name)).readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Bold.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

Future<void> _picture(File file, int width, int height, int seed) async {
  final recorder = ui.PictureRecorder();
  final box = Offset.zero & Size(width.toDouble(), height.toDouble());
  final hue = (seed * 47) % 360;
  Color tone(double light, double turn) =>
      HSLColor.fromAHSL(1, (hue + turn) % 360, 0.6, light).toColor();
  Canvas(recorder)
    ..drawRect(
      box,
      Paint()
        ..shader = ui.Gradient.linear(box.topLeft, box.bottomRight, [
          tone(0.55, 0),
          tone(0.2, 60),
        ]),
    )
    ..drawCircle(
      box.center,
      box.shortestSide / 3,
      Paint()..color = tone(0.7, 180),
    );
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  file
    ..createSync(recursive: true)
    ..writeAsBytesSync(data!.buffer.asUint8List());
}

void main() {
  final helper = DatabaseTestHelper();
  late Directory root;
  late sqlite.Database own;
  late _Files files;

  setUp(() async {
    final library = await helper.setUp();
    root = await Directory.systemTemp.createTemp('ultimate_screens');
    files = _Files(root.path);
    own = sqlite.sqlite3.openInMemory();
    UltimateDatabase.useForTesting(own, root: root);
    await library.execute(
      "INSERT INTO app_systems (id, real_name, folder_name, short_name) "
      "VALUES ('ps2', 'PlayStation 2', 'ps2', 'PS2')",
    );
    final racing = await CollectionsRepository.create('Racing');
    await CollectionsRepository.create('Weekend');
    for (final (index, (title, status, rating, seconds)) in _games.indexed) {
      final ref = GameRef('ps2', '$title.iso');
      await library.execute(
        'INSERT INTO user_roms (app_system_id, filename, rom_path, '
        "title_name, play_time) VALUES ('ps2', ?, ?, ?, ?)",
        [ref.filename, '/roms/${ref.filename}', title, seconds],
      );
      await BacklogRepository.setStatus(ref, title, status);
      if (rating != null) {
        await BacklogRepository.setRating(
          (await BacklogRepository.find(ref))!,
          rating,
        );
      }
      if (index < 3) await CollectionsRepository.add(racing, ref, title);
    }
    await BacklogRepository.addWish('A future game');
  });

  tearDown(() async {
    UltimateDatabase.resetForTesting();
    own.close();
    await root.delete(recursive: true);
    await helper.tearDown();
  });

  Future<void> show(
    WidgetTester tester,
    String name,
    Widget page, {
    Future<void> Function()? then,
  }) async {
    tester.view
      ..physicalSize = const Size(1864, 860)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final boundary = GlobalKey();
    await tester.runAsync(() async {
      await _fonts();
      for (final (index, (title, _, _, _)) in _games.indexed) {
        // One game stays without artwork.
        if (index == 2) continue;
        for (final (type, width, height) in const [
          ('box2d', 300, 420),
          ('fanarts', 640, 360),
        ]) {
          await _picture(
            File(files.getMediaPath('ps2', type, '$title.iso', 'png')),
            width,
            height,
            index + 1,
          );
        }
      }
    });
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: ChangeNotifierProvider<FileProvider>.value(
          value: files,
          child: ScreenUtilInit(
            designSize: const Size(640, 480),
            minTextAdapt: true,
            splitScreenMode: true,
            builder: (_, _) => MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: glacierTheme.copyWith(
                textTheme: glacierTheme.textTheme.apply(fontFamily: 'Roboto'),
              ),
              home: Scaffold(body: page),
            ),
          ),
        ),
      ),
    );
    await settle();
    if (then != null) {
      await then();
      await settle();
    }
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final image =
          await (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/ultimate/screens/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data!.buffer.asUint8List());
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('backlog', (tester) async {
    await show(
      tester,
      'backlog',
      const BacklogScreen(),
      then: () async {
        expect(find.text('Keep playing'), findsOneWidget);
        expect(find.text('2 of 8 completed · 25%'), findsOneWidget);
      },
    );
  });

  testWidgets('backlog, further down', (tester) async {
    await show(
      tester,
      'backlog_grid',
      const BacklogScreen(),
      then: () => tester.drag(
        find.byType(CustomScrollView),
        const Offset(0, -420),
      ),
    );
  });

  testWidgets('the controller reaches the last game', (tester) async {
    await show(
      tester,
      'backlog_controller',
      const BacklogScreen(),
      then: () async {
        Future<void> press(TraversalDirection direction) async {
          UltimateTabHost.move(direction);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
        }

        bool onCard(String title) =>
            primaryFocus!.context!
                .findAncestorWidgetOfExactType<BacklogCard>()
                ?.title ==
            title;
        for (var i = 0; i < 8; i++) {
          await press(TraversalDirection.down);
        }
        for (var i = 0; i < 8 && !onCard('Dust'); i++) {
          await press(TraversalDirection.right);
        }
        expect(onCard('Dust'), isTrue);
        for (var i = 0; i < 10; i++) {
          await press(TraversalDirection.up);
        }
        expect(
          primaryFocus!.context!.findAncestorWidgetOfExactType<UltimateButton>(),
          isNotNull,
          reason: 'back to the buttons at the top',
        );
        for (var i = 0; i < 4; i++) {
          await press(TraversalDirection.down);
        }
      },
    );
  });

  testWidgets('backlog of one game', (tester) async {
    await show(
      tester,
      'backlog_game',
      BacklogEditor(
        gameRef: GameRef('ps2', '${_games.first.$1}.iso'),
        title: _games.first.$1,
        onPlay: () {},
      ),
    );
  });

  testWidgets('collections from the console menu', (tester) async {
    await show(tester, 'collections', const CollectionsScreen(asPage: true));
  });

  testWidgets('playtimes', (tester) async {
    await show(
      tester,
      'playtimes',
      const PlaytimesPage(),
      then: () => tester.tap(find.text(_games.first.$1)),
    );
  });
}
