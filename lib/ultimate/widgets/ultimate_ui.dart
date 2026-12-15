import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:neostation/services/game_service.dart';
import 'package:neostation/utils/gamepad_nav.dart' show GamepadNavigation;
import 'package:neostation/widgets/custom_notification.dart';
import 'package:neostation/widgets/glass/glass_surface.dart';

/// Directional focus for one page or dialog, shared by controller and tabs.
///
/// Returning from a game clears Flutter's focus, so a move without a focused
/// control first restores one instead of doing nothing.
bool moveFocus(FocusScopeNode scope, TraversalDirection direction) {
  final focused = scope.focusedChild;
  if (focused == null || focused.context == null || !scope.hasFocus) {
    scope.requestFocus();
    return focused != null || scope.nextFocus();
  }
  return focused.focusInDirection(direction);
}

void activateFocused() {
  final target = FocusManager.instance.primaryFocus?.context;
  if (target != null) Actions.maybeInvoke(target, const ActivateIntent());
}

void notify(BuildContext context, String message, {bool error = false}) =>
    AppNotification.showNotification(
      context,
      message,
      type: error ? NotificationType.error : NotificationType.success,
    );

/// Message of an error meant for the user.
String describeError(Object error) =>
    error is FormatException ? error.message : 'Something went wrong: $error';

/// Input owner of a pushed page or dialog: D-pad and left stick move the
/// focus, A selects, B goes back.
class UltimateNavScope extends StatefulWidget {
  const UltimateNavScope({
    super.key,
    required this.child,
    this.onBack,
    this.modal = true,
  });

  final Widget child;
  final VoidCallback? onBack;

  /// False for full pages: the game launch dialog must be able to take the
  /// input above them.
  final bool modal;

  @override
  State<UltimateNavScope> createState() => _UltimateNavScopeState();
}

class _UltimateNavScopeState extends State<UltimateNavScope> {
  static int _count = 0;
  final String _layer = 'ultimate_${_count++}';
  final FocusScopeNode _scope = FocusScopeNode(debugLabel: 'Ultimate');
  late final GamepadNavigation _nav;
  bool _registered = false;

  @override
  void initState() {
    super.initState();
    _nav = GamepadNavigation(
      onNavigateUp: () => moveFocus(_scope, TraversalDirection.up),
      onNavigateDown: () => moveFocus(_scope, TraversalDirection.down),
      onNavigateLeft: () => moveFocus(_scope, TraversalDirection.left),
      onNavigateRight: () => moveFocus(_scope, TraversalDirection.right),
      onSelectItem: activateFocused,
      onBack: _back,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _nav.initialize();
      GamepadNavigationManager.pushLayer(
        _layer,
        onActivate: _nav.activate,
        onDeactivate: _nav.deactivate,
        modal: widget.modal,
      );
      _registered = true;
      if (_scope.focusedChild == null) {
        _scope.requestFocus();
        _scope.nextFocus();
      }
    });
  }

  void _back() {
    final handler = widget.onBack;
    if (handler != null) {
      handler();
    } else if (mounted) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
    if (_registered) GamepadNavigationManager.popLayer(_layer);
    _nav.dispose();
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FocusScope(node: _scope, child: widget.child);
}

/// A top-level L1/R1 page. `AppScreen` keeps the input and delegates to the
/// page on screen through the static methods, like the AirPlay page.
class UltimateTabHost extends StatefulWidget {
  const UltimateTabHost({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
  });

  final String title;
  final List<Widget> actions;
  final Widget child;

  static _UltimateTabHostState? _current;

  static bool move(TraversalDirection direction) {
    final host = _current;
    return host != null && moveFocus(host._scope, direction);
  }

  static void select() {
    if (_current != null) activateFocused();
  }

  @override
  State<UltimateTabHost> createState() => _UltimateTabHostState();
}

class _UltimateTabHostState extends State<UltimateTabHost> {
  final FocusScopeNode _scope = FocusScopeNode(debugLabel: 'Ultimate tab');

  @override
  void initState() {
    super.initState();
    UltimateTabHost._current = this;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scope.requestFocus();
      _scope.nextFocus();
    });
  }

  @override
  void dispose() {
    if (identical(UltimateTabHost._current, this)) {
      UltimateTabHost._current = null;
    }
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.fromLTRB(20.r, 50.r, 20.r, 8.r),
      child: FocusScope(
        node: _scope,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            UltimateHeading(widget.title, actions: widget.actions),
            SizedBox(height: 8.r),
            Expanded(child: widget.child),
          ],
        ),
      ),
    ),
  );
}

class UltimateHeading extends StatelessWidget {
  const UltimateHeading(this.title, {super.key, this.actions = const []});
  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 16.r,
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
      for (final action in actions) ...[SizedBox(width: 6.r), action],
    ],
  );
}

/// Full page pushed above a tab or a games list.
class UltimatePage extends StatelessWidget {
  const UltimatePage({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
  });

  final String title;
  final List<Widget> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    body: UltimateNavScope(
      modal: false,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20.r, 10.r, 20.r, 8.r),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              UltimateHeading(
                title,
                actions: [
                  ...actions,
                  UltimateButton(
                    icon: Icons.arrow_back_rounded,
                    label: 'Back',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
              SizedBox(height: 8.r),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Focusable surface used by every control of the Ultimate pages.
class UltimateTap extends StatefulWidget {
  const UltimateTap({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.role = GlassRole.bubble,
    this.selected = false,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GlassRole role;
  final bool selected;
  final String? semanticLabel;

  @override
  State<UltimateTap> createState() => _UltimateTapState();
}

class _UltimateTapState extends State<UltimateTap> {
  bool _focused = false;

  void _onFocus(bool focused) {
    if (!mounted) return;
    setState(() => _focused = focused);
    if (focused) {
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 150),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: widget.onTap != null,
    label: widget.semanticLabel,
    child: GlassSurface(
      role: widget.role,
      focused: _focused,
      selected: widget.selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onFocusChange: _onFocus,
          borderRadius: BorderRadius.circular(10.r),
          focusColor: Colors.transparent,
          child: widget.child,
        ),
      ),
    ),
  );
}

class UltimateButton extends StatelessWidget {
  const UltimateButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface.withValues(
      alpha: onTap == null ? 0.4 : 1,
    );
    return UltimateTap(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 10.r, vertical: 7.r),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14.r, color: color),
            SizedBox(width: 5.r),
            Text(label, style: TextStyle(fontSize: 11.r, color: color)),
          ],
        ),
      ),
    );
  }
}

class UltimateTile extends StatelessWidget {
  const UltimateTile({
    super.key,
    required this.title,
    required this.onTap,
    this.subtitle = '',
    this.leading,
    this.icon,
    this.trailing,
    this.onLongPress,
    this.selected = false,
  });

  final String title;
  final String subtitle;
  final Widget? leading;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final lead = leading;
    final glyph = icon;
    final trail = trailing;
    return Padding(
      padding: EdgeInsets.only(bottom: 6.r),
      child: UltimateTap(
        onTap: onTap,
        onLongPress: onLongPress,
        selected: selected,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 12.r, vertical: 9.r),
          child: Row(
            children: [
              if (lead != null) ...[lead, SizedBox(width: 10.r)],
              if (lead == null && glyph != null) ...[
                Icon(glyph, size: 18.r, color: colors.primary),
                SizedBox(width: 10.r),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.r,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.r,
                          color: colors.onSurface.withValues(alpha: 0.7),
                        ),
                      ),
                  ],
                ),
              ),
              if (trail != null) ...[SizedBox(width: 8.r), trail],
            ],
          ),
        ),
      ),
    );
  }
}

class UltimateSwitchTile extends StatelessWidget {
  const UltimateSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle = '',
    this.icon,
  });

  final String title;
  final String subtitle;
  final IconData? icon;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => UltimateTile(
    title: title,
    subtitle: subtitle,
    icon: icon,
    onTap: () => onChanged(!value),
    trailing: ExcludeFocus(
      child: Switch.adaptive(value: value, onChanged: onChanged),
    ),
  );
}

class UltimateEmpty extends StatelessWidget {
  const UltimateEmpty(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.all(20.r),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 12.r,
          color: Theme.of(
            context,
          ).colorScheme.onSurface.withValues(alpha: 0.7),
        ),
      ),
    ),
  );
}

/// Cover or icon with a fallback that never fails to draw.
class UltimateArt extends StatelessWidget {
  const UltimateArt({
    super.key,
    required this.file,
    required this.width,
    required this.height,
    this.fallback = Icons.sports_esports_rounded,
  });

  final File? file;
  final double width;
  final double height;
  final IconData fallback;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final blank = ColoredBox(
      color: colors.onSurface.withValues(alpha: 0.08),
      child: Center(
        child: Icon(
          fallback,
          size: width * 0.5,
          color: colors.onSurface.withValues(alpha: 0.5),
        ),
      ),
    );
    final image = file;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6.r),
      child: SizedBox(
        width: width,
        height: height,
        child: image == null
            ? blank
            : Image.file(
                image,
                fit: BoxFit.cover,
                cacheWidth: (width * 3).round(),
                errorBuilder: (context, error, stack) => blank,
              ),
      ),
    );
  }
}

Future<T?> showUltimateDialog<T>(
  BuildContext context, {
  required String title,
  required List<Widget> Function(BuildContext dialog) children,
}) => showDialog<T>(
  context: context,
  builder: (dialog) => UltimateNavScope(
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
                title,
                style: TextStyle(fontSize: 14.r, fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 10.r),
              ...children(dialog),
            ],
          ),
        ),
      ),
    ),
  ),
);

Future<bool> confirmUltimate(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showUltimateDialog<bool>(
      context,
      title: title,
      children: (dialog) => [
        Text(message, style: TextStyle(fontSize: 11.r)),
        SizedBox(height: 12.r),
        UltimateTile(
          icon: Icons.close_rounded,
          title: 'Cancel',
          onTap: () => Navigator.of(dialog).pop(false),
        ),
        UltimateTile(
          icon: Icons.check_rounded,
          title: action,
          onTap: () => Navigator.of(dialog).pop(true),
        ),
      ],
    ) ??
    false;

Future<T?> pickUltimate<T>(
  BuildContext context, {
  required String title,
  required List<({T value, String label})> options,
  T? selected,
}) => showUltimateDialog<T>(
  context,
  title: title,
  children: (dialog) => [
    for (final option in options)
      UltimateTile(
        title: option.label,
        selected: option.value == selected,
        icon: option.value == selected
            ? Icons.radio_button_checked_rounded
            : Icons.radio_button_off_rounded,
        onTap: () => Navigator.of(dialog).pop(option.value),
      ),
  ],
);

Future<String?> promptUltimate(
  BuildContext context, {
  required String title,
  String initial = '',
  int maxLines = 1,
}) async {
  var text = initial;
  return showUltimateDialog<String>(
    context,
    title: title,
    children: (dialog) => [
      TextFormField(
        initialValue: initial,
        autofocus: true,
        maxLines: maxLines,
        onChanged: (value) => text = value,
        onFieldSubmitted: maxLines > 1
            ? null
            : (value) => Navigator.of(dialog).pop(value),
      ),
      SizedBox(height: 10.r),
      UltimateTile(
        icon: Icons.check_rounded,
        title: 'Save',
        onTap: () => Navigator.of(dialog).pop(text),
      ),
      UltimateTile(
        icon: Icons.close_rounded,
        title: 'Cancel',
        onTap: () => Navigator.of(dialog).pop(),
      ),
    ],
  );
}
