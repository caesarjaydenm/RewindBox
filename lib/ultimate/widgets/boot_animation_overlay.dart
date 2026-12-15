import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:neostation/services/game_service.dart';
import 'package:neostation/services/logger_service.dart';
import 'package:video_player/video_player.dart';

import '../services/boot_animation_service.dart';
import 'ultimate_ui.dart';

/// Plays [animation] full screen and returns once its media is released.
/// Never throws: a launch does not depend on it.
Future<void> playBootAnimation(
  BuildContext context,
  BootAnimation animation, {
  bool beforeGame = true,
}) async {
  try {
    await Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 120),
        reverseTransitionDuration: const Duration(milliseconds: 120),
        pageBuilder: (_, _, _) => _BootAnimationView(animation),
      ),
    );
  } catch (error) {
    LoggerService.instance.w('Ultimate: boot animation skipped: $error');
  }
  // Closing the animation handed the controller back to the screen below,
  // which must stay quiet while the game starts.
  if (beforeGame) GamepadNavigationManager.deactivateAll();
}

class _BootAnimationView extends StatefulWidget {
  const _BootAnimationView(this.animation);
  final BootAnimation animation;

  @override
  State<_BootAnimationView> createState() => _BootAnimationViewState();
}

class _BootAnimationViewState extends State<_BootAnimationView>
    with SingleTickerProviderStateMixin {
  static const Duration _longest = Duration(seconds: 20);

  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  VideoPlayerController? _video;
  Timer? _limit;
  bool _builtIn = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _limit = Timer(_longest, _close);
    _motion.addStatusListener((status) {
      if (status == AnimationStatus.completed) _close();
    });
    final media = widget.animation.media;
    if (media == null) {
      _startBuiltIn();
    } else if (BootAnimation.isVideo(media.path)) {
      unawaited(_startVideo());
    } else {
      _limit?.cancel();
      _limit = Timer(const Duration(seconds: 4), _close);
    }
  }

  void _startBuiltIn() {
    _builtIn = true;
    _motion.forward();
  }

  Future<void> _startVideo() async {
    final controller = VideoPlayerController.file(
      widget.animation.media!,
    );
    _video = controller;
    try {
      await controller.initialize().timeout(const Duration(seconds: 4));
      if (!mounted || _closing) return;
      await controller.setVolume(widget.animation.volume);
      controller.addListener(_onVideo);
      await controller.play();
      if (mounted) setState(() {});
    } catch (error) {
      LoggerService.instance.w('Ultimate: boot video unusable: $error');
      if (!mounted || _closing) return;
      _video = null;
      unawaited(_release(controller));
      setState(_startBuiltIn);
    }
  }

  void _onVideo() {
    final value = _video?.value;
    if (value == null || !value.isInitialized) return;
    if (value.hasError ||
        (value.duration > Duration.zero && value.position >= value.duration)) {
      _close();
    }
  }

  static Future<void> _release(VideoPlayerController controller) async {
    try {
      await controller.dispose().timeout(const Duration(seconds: 2));
    } catch (error) {
      LoggerService.instance.w('Ultimate: boot video not released: $error');
    }
  }

  /// Audio and video are released before the route closes, so the engine that
  /// starts next finds them free.
  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _limit?.cancel();
    _motion.stop();
    final video = _video;
    _video = null;
    if (video != null) {
      video.removeListener(_onVideo);
      if (mounted) setState(() {});
      await WidgetsBinding.instance.endOfFrame;
      await _release(video);
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _limit?.cancel();
    _motion.dispose();
    final video = _video;
    _video = null;
    if (video != null) unawaited(_release(video));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => UltimateNavScope(
    onBack: _close,
    child: PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: InkWell(
          autofocus: true,
          focusColor: Colors.transparent,
          onTap: _close,
          child: SizedBox.expand(child: Center(child: _content())),
        ),
      ),
    ),
  );

  Widget _content() {
    if (_closing) return const SizedBox.shrink();
    if (_builtIn) return _builtInContent();
    final video = _video;
    if (video != null) {
      return video.value.isInitialized
          ? AspectRatio(
              aspectRatio: video.value.aspectRatio,
              child: VideoPlayer(video),
            )
          : const SizedBox.shrink();
    }
    final media = widget.animation.media;
    if (media == null) return _builtInContent();
    return Image.file(
      media,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stack) => _logo(),
    );
  }

  Widget _logo() => Image.asset(
    'assets/images/logos/${widget.animation.system}.webp',
    width: 260.r,
    fit: BoxFit.contain,
    errorBuilder: (context, error, stack) => Text(
      widget.animation.systemName,
      style: TextStyle(color: Colors.white, fontSize: 28.r),
    ),
  );

  /// Original animation: the platform logo rises out of a widening light.
  Widget _builtInContent() {
    final still = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _motion,
      child: _logo(),
      builder: (context, child) {
        final time = _motion.value;
        final enter = Curves.easeOutCubic.transform((time / 0.45).clamp(0.0, 1.0));
        final leave = ((time - 0.85) / 0.15).clamp(0.0, 1.0);
        return Opacity(
          opacity: enter * (1 - leave),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.scale(
                scale: still ? 1 : 0.86 + 0.14 * enter,
                child: child,
              ),
              SizedBox(height: 18.r),
              Container(
                width: (still ? 180 : 180 * enter).r,
                height: 1.5.r,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2.r),
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
