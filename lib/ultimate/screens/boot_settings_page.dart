import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:neostation/models/system_model.dart';
import 'package:neostation/providers/sqlite_config_provider.dart';
import 'package:provider/provider.dart';

import '../services/artwork_picker.dart';
import '../services/boot_animation_service.dart';
import '../widgets/boot_animation_overlay.dart';
import '../widgets/ultimate_ui.dart';

/// Global switches and the list of platforms.
class BootSettingsPage extends StatefulWidget {
  const BootSettingsPage({super.key});

  @override
  State<BootSettingsPage> createState() => _BootSettingsPageState();
}

class _BootSettingsPageState extends State<BootSettingsPage> {
  BootSettings? _settings;

  static const Set<String> _notPlatforms = {
    'all', 'favorites', 'music', 'android', 'recent',
    'collections',
  };

  @override
  void initState() {
    super.initState();
    unawaited(
      BootAnimationService.settings().then((settings) {
        if (mounted) setState(() => _settings = settings);
      }),
    );
  }

  Future<void> _save(BootSettings settings) async {
    setState(() => _settings = settings);
    await BootAnimationService.saveSettings(settings);
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    final systems = [
      for (final system in context.watch<SqliteConfigProvider>().detectedSystems)
        if (!_notPlatforms.contains(system.folderName)) system,
    ];
    return UltimatePage(
      title: 'Boot animations',
      child: settings == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                UltimateSwitchTile(
                  icon: Icons.play_circle_rounded,
                  title: 'Play before launching a game',
                  subtitle: 'Skip one at any time with A, B or a tap.',
                  value: settings.enabled,
                  onChanged: (value) => _save(
                    BootSettings(
                      enabled: value,
                      audio: settings.audio,
                      volume: settings.volume,
                    ),
                  ),
                ),
                UltimateSwitchTile(
                  icon: Icons.volume_up_rounded,
                  title: 'Sound',
                  value: settings.audio,
                  onChanged: (value) => _save(
                    BootSettings(
                      enabled: settings.enabled,
                      audio: value,
                      volume: settings.volume,
                    ),
                  ),
                ),
                UltimateTile(
                  icon: Icons.tune_rounded,
                  title: 'Volume',
                  subtitle: '${settings.volume}%',
                  onTap: () async {
                    final volume = await pickUltimate<int>(
                      context,
                      title: 'Volume',
                      selected: settings.volume,
                      options: [
                        for (var value = 100; value >= 10; value -= 10)
                          (value: value, label: '$value%'),
                      ],
                    );
                    if (volume == null || !mounted) return;
                    await _save(
                      BootSettings(
                        enabled: settings.enabled,
                        audio: settings.audio,
                        volume: volume,
                      ),
                    );
                  },
                ),
                SizedBox(height: 8.r),
                for (final system in systems) _platform(system),
              ],
            ),
    );
  }

  Widget _platform(SystemModel system) => UltimateTile(
    title: system.realName,
    subtitle: BootAnimationService.platformDefault(system.folderName)
        ? ''
        : 'Off by default: the emulator normally shows its own start-up',
    onTap: () => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BootChoicePage(
          scope: BootAnimationService.platformScope,
          target: system.folderName,
          system: system.folderName,
          title: system.realName,
        ),
      ),
    ),
  );
}

/// On, off, default, custom media and preview for one platform or one game.
class BootChoicePage extends StatefulWidget {
  const BootChoicePage({
    super.key,
    required this.scope,
    required this.target,
    required this.system,
    required this.title,
  });

  final String scope;
  final String target;
  final String system;
  final String title;

  @override
  State<BootChoicePage> createState() => _BootChoicePageState();
}

class _BootChoicePageState extends State<BootChoicePage> {
  BootChoice _choice = const BootChoice();

  bool get _isGame => widget.scope == BootAnimationService.gameScope;

  @override
  void initState() {
    super.initState();
    unawaited(
      BootAnimationService.choice(widget.scope, widget.target).then((choice) {
        if (mounted) setState(() => _choice = choice);
      }),
    );
  }

  Future<void> _save(BootChoice choice) async {
    setState(() => _choice = choice);
    await BootAnimationService.saveChoice(widget.scope, widget.target, choice);
  }

  Future<void> _import() async {
    try {
      final picked = await ArtworkPicker.file('Choose a video or an image');
      if (picked == null) return;
      final name = await BootAnimationService.importMedia(picked.file, picked.name);
      if (mounted) {
        await _save(BootChoice(enabled: _choice.enabled, file: name));
      }
    } catch (error) {
      if (mounted) notify(context, describeError(error), error: true);
    }
  }

  Future<void> _preview() async {
    final settings = await BootAnimationService.settings();
    final files = [_choice.file];
    if (_isGame) {
      final platform = await BootAnimationService.choice(
        BootAnimationService.platformScope,
        widget.system,
      );
      files.add(platform.file);
    }
    final animation = await BootAnimationService.animation(
      system: widget.system,
      systemName: widget.title,
      files: files,
      settings: settings,
    );
    if (mounted) {
      await playBootAnimation(context, animation, beforeGame: false);
    }
  }

  @override
  Widget build(BuildContext context) => UltimatePage(
    title: 'Boot animation · ${widget.title}',
    child: ListView(
      children: [
        for (final (value, label) in [
          (null, _isGame ? 'Same as the platform' : 'Default'),
          (true, 'On'),
          (false, 'Off'),
        ])
          UltimateTile(
            icon: _choice.enabled == value
                ? Icons.radio_button_checked_rounded
                : Icons.radio_button_off_rounded,
            title: label,
            selected: _choice.enabled == value,
            onTap: () => _save(BootChoice(enabled: value, file: _choice.file)),
          ),
        UltimateTile(
          icon: Icons.video_file_rounded,
          title: 'Import an animation',
          subtitle: _choice.file.isEmpty
              ? 'MP4, MOV, GIF, WebP or an image. Use media you have the '
                    'right to use.'
              : 'A custom file is set',
          onTap: _import,
        ),
        if (_choice.file.isNotEmpty)
          UltimateTile(
            icon: Icons.restart_alt_rounded,
            title: 'Use the built-in animation',
            onTap: () => _save(BootChoice(enabled: _choice.enabled)),
          ),
        UltimateTile(
          icon: Icons.visibility_rounded,
          title: 'Preview',
          onTap: _preview,
        ),
      ],
    ),
  );
}
