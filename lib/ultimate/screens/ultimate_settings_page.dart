import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:neostation/providers/sqlite_config_provider.dart';
import 'package:neostation/providers/sqlite_database_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/ultimate_database.dart';
import '../services/artwork_picker.dart';
import '../services/backup_service.dart';
import '../services/external_launch.dart';
import '../services/steam_library_service.dart';
import '../widgets/ultimate_ui.dart';
import 'boot_settings_page.dart';
import 'playtime_editor.dart';

/// Opened from Settings › Tools.
class UltimateSettingsPage extends StatefulWidget {
  const UltimateSettingsPage({super.key});

  @override
  State<UltimateSettingsPage> createState() => _UltimateSettingsPageState();
}

class _UltimateSettingsPageState extends State<UltimateSettingsPage> {
  ExternalTimeMode _timeMode = ExternalTimeMode.estimate;
  String _steamShortcut = '';
  String _backupFolder = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final mode = await ExternalTimeMode.load();
    final shortcut =
        await UltimateDatabase.setting('steam_link_shortcut') ?? '';
    final folder = await BackupService.displayFolder();
    if (!mounted) return;
    setState(() {
      _timeMode = mode;
      _steamShortcut = shortcut;
      _backupFolder = folder;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) notify(context, describeError(error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseTime() async {
    final mode = await pickUltimate<ExternalTimeMode>(
      context,
      title: 'Playtime of native and streamed games',
      selected: _timeMode,
      options: [
        for (final mode in ExternalTimeMode.values)
          (value: mode, label: mode.label),
      ],
    );
    if (mode == null) return;
    await UltimateDatabase.saveSetting('external_time', mode.value);
    await _load();
  }

  Future<void> _editShortcut() async {
    final name = await promptUltimate(
      context,
      title: 'Shortcut that opens Steam Link',
      initial: _steamShortcut,
    );
    if (name == null) return;
    await UltimateDatabase.saveSetting('steam_link_shortcut', name.trim());
    await _load();
  }

  Future<void> _backup() => _run(() async {
    final box = context.findRenderObject();
    final origin = box is RenderBox
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    final file = await BackupService.create();
    if (!mounted) return;
    notify(context, 'Backup saved in $_backupFolder.');
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], sharePositionOrigin: origin),
    );
  });

  Future<void> _restore() async {
    final sure = await confirmUltimate(
      context,
      title: 'Restore a library backup?',
      message:
          'Missing entries are added and the higher playtime is kept. Nothing '
          'is deleted. The current state is backed up first.',
      action: 'Choose a backup',
    );
    if (!sure) return;
    await _run(() async {
      final picked = await ArtworkPicker.file('Choose a library backup');
      if (picked == null) return;
      final report = await BackupService.restore(File(picked.file.path));
      if (!mounted) return;
      await context.read<SqliteConfigProvider>().refreshDetectedSystems();
      if (!mounted) return;
      await context.read<SqliteDatabaseProvider>().loadDatabase();
      if (!mounted) return;
      notify(
        context,
        'Restored: ${report.libraryGames} library games, '
        '${report.externalGames} added games, ${report.sessions} sessions, '
        '${report.collections} collections. '
        '${report.unmatched} games of the backup are not installed here.',
      );
    });
  }

  @override
  Widget build(BuildContext context) => UltimatePage(
    title: 'RewindBox Ultimate',
    child: ListView(
      children: [
        UltimateTile(
          icon: Icons.movie_filter_rounded,
          title: 'Boot animations',
          subtitle: 'Global, per platform and per game',
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const BootSettingsPage()),
          ),
        ),
        UltimateTile(
          icon: Icons.timer_rounded,
          title: 'Playtime of native and streamed games',
          subtitle: _timeMode.label,
          onTap: _chooseTime,
        ),
        UltimateTile(
          icon: Icons.edit_calendar_rounded,
          title: 'Edit playtime',
          subtitle: 'Correct the total of any game',
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const PlaytimesPage()),
          ),
        ),
        UltimateTile(
          icon: Icons.bolt_rounded,
          title: 'Shortcut that opens Steam Link',
          subtitle: _steamShortcut.isEmpty
              ? 'Steam Link. Used when iOS does not let RewindBox open the app '
                    'itself. Create it in Shortcuts with the action "Open App".'
              : _steamShortcut,
          onTap: _editShortcut,
        ),
        UltimateTile(
          icon: Icons.library_add_rounded,
          title: 'Import Steam library',
          subtitle: 'With your Steam Web API key. Never asks for a password.',
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const SteamImportPage()),
          ),
        ),
        UltimateTile(
          icon: Icons.backup_rounded,
          title: _busy ? 'Working' : 'Back up library metadata',
          subtitle:
              'Favorites, playtime, collections, backlog, sessions and added '
              'games. ROMs, BIOS files and saves are not included.',
          onTap: _busy ? null : _backup,
        ),
        UltimateTile(
          icon: Icons.settings_backup_restore_rounded,
          title: 'Restore library metadata',
          subtitle: 'Merges a backup without deleting anything',
          onTap: _busy ? null : _restore,
        ),
      ],
    ),
  );
}

class SteamImportPage extends StatefulWidget {
  const SteamImportPage({super.key});

  @override
  State<SteamImportPage> createState() => _SteamImportPageState();
}

class _SteamImportPageState extends State<SteamImportPage> {
  List<SteamOwnedGame>? _games;
  final Set<String> _chosen = {};
  bool _hasKey = false;
  String _steamId = '';
  String _progress = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final saved = await SteamLibraryService.credentials();
    if (!mounted) return;
    setState(() {
      _hasKey = saved.key.isNotEmpty;
      _steamId = saved.steamId;
    });
  }

  Future<void> _edit({required bool key}) async {
    final text = await promptUltimate(
      context,
      title: key ? 'Steam Web API key' : 'SteamID64',
      initial: key ? '' : _steamId,
    );
    if (text == null || text.trim().isEmpty) return;
    final saved = await SteamLibraryService.credentials();
    await SteamLibraryService.saveCredentials(
      key ? text : saved.key,
      key ? saved.steamId : text,
    );
    await _load();
  }

  Future<void> _fetch() async {
    setState(() => _progress = 'Asking Steam');
    try {
      final games = await SteamLibraryService.ownedGames();
      if (mounted) setState(() => _games = games);
    } catch (error) {
      if (mounted) notify(context, describeError(error), error: true);
    } finally {
      if (mounted) setState(() => _progress = '');
    }
  }

  Future<void> _import() async {
    final games = [
      for (final game in _games!)
        if (_chosen.contains(game.appId)) game,
    ];
    var added = 0, failed = 0;
    for (final (index, game) in games.indexed) {
      if (!mounted) return;
      setState(() => _progress = '${index + 1} of ${games.length}');
      try {
        if (await SteamLibraryService.importGame(game)) added++;
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    await context.read<SqliteConfigProvider>().refreshDetectedSystems();
    if (!mounted) return;
    setState(() {
      _progress = '';
      _chosen.clear();
    });
    notify(
      context,
      failed == 0
          ? '$added games added, ${games.length - added} refreshed.'
          : '$added games added, $failed could not be added.',
      error: failed > 0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final games = _games;
    final busy = _progress.isNotEmpty;
    return UltimatePage(
      title: busy ? 'Import Steam library · $_progress' : 'Import Steam library',
      actions: [
        if (games != null)
          UltimateButton(
            icon: Icons.download_rounded,
            label: 'Import ${_chosen.length}',
            onTap: busy || _chosen.isEmpty ? null : _import,
          ),
      ],
      child: games == null
          ? ListView(
              children: [
                UltimateTile(
                  icon: Icons.key_rounded,
                  title: 'Steam Web API key',
                  subtitle: _hasKey
                      ? 'Saved in the Keychain'
                      : 'Get one at steamcommunity.com/dev/apikey',
                  onTap: () => _edit(key: true),
                ),
                UltimateTile(
                  icon: Icons.person_rounded,
                  title: 'SteamID64',
                  subtitle: _steamId.isEmpty ? '17 digits' : _steamId,
                  onTap: () => _edit(key: false),
                ),
                UltimateTile(
                  icon: Icons.sync_rounded,
                  title: 'Show my games',
                  subtitle:
                      'Your Steam "Game details" must be public, or the key '
                      'must belong to your account.',
                  onTap: busy ? null : _fetch,
                ),
                if (_hasKey)
                  UltimateTile(
                    icon: Icons.delete_outline_rounded,
                    title: 'Forget the key and the SteamID',
                    onTap: () async {
                      await SteamLibraryService.forgetCredentials();
                      await _load();
                    },
                  ),
              ],
            )
          : ListView.builder(
              itemCount: games.length,
              itemBuilder: (context, index) {
                final game = games[index];
                final chosen = _chosen.contains(game.appId);
                return UltimateTile(
                  icon: chosen
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  title: game.name,
                  subtitle: 'App ID ${game.appId}',
                  selected: chosen,
                  onTap: busy
                      ? null
                      : () => setState(
                          () => chosen
                              ? _chosen.remove(game.appId)
                              : _chosen.add(game.appId),
                        ),
                );
              },
            ),
    );
  }
}
