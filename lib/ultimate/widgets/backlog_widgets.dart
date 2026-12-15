import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../data/backlog_status.dart';

/// Colour and icon of a status, the same everywhere in the backlog.
extension BacklogStatusStyle on BacklogStatus {
  Color get color => switch (this) {
    BacklogStatus.inProgress => const Color(0xFF3D9BFF),
    BacklogStatus.replaying => const Color(0xFF29C4D6),
    BacklogStatus.planned => const Color(0xFFFFB020),
    BacklogStatus.notStarted => const Color(0xFF9AA7B8),
    BacklogStatus.completed => const Color(0xFF35C77B),
    BacklogStatus.dropped => const Color(0xFFF0616D),
    BacklogStatus.ignored => const Color(0xFF6D7480),
  };

  IconData get icon => switch (this) {
    BacklogStatus.inProgress => Icons.play_arrow_rounded,
    BacklogStatus.replaying => Icons.replay_rounded,
    BacklogStatus.planned => Icons.bookmark_rounded,
    BacklogStatus.notStarted => Icons.inventory_2_rounded,
    BacklogStatus.completed => Icons.check_rounded,
    BacklogStatus.dropped => Icons.close_rounded,
    BacklogStatus.ignored => Icons.visibility_off_rounded,
  };
}

/// Rounded filter with an icon and a count.
class StatusChip extends StatelessWidget {
  const StatusChip({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool selected;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.onSurface;
    final number = count;
    return FocusFrame(
      onTap: onTap,
      radius: 18.r,
      label: number == null ? label : '$label, $number',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: EdgeInsets.symmetric(horizontal: 11.r, vertical: 7.r),
        color: selected ? color : color.withValues(alpha: 0.16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.r, color: selected ? Colors.black87 : color),
            SizedBox(width: 5.r),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.r,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.black87 : surface,
              ),
            ),
            if (number != null) ...[
              SizedBox(width: 6.r),
              Text(
                '$number',
                style: TextStyle(
                  fontSize: 11.r,
                  color: selected
                      ? Colors.black54
                      : surface.withValues(alpha: 0.6),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Clipped, focusable surface: an accent ring and a slight lift when the
/// controller is on it.
class FocusFrame extends StatefulWidget {
  const FocusFrame({
    super.key,
    required this.child,
    required this.onTap,
    required this.label,
    this.onLongPress,
    this.radius,
    this.lift = 1,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String label;
  final double? radius;

  /// Scale while focused.
  final double lift;

  @override
  State<FocusFrame> createState() => _FocusFrameState();
}

class _FocusFrameState extends State<FocusFrame> {
  bool _focused = false;

  void _onFocus(bool focused) {
    if (!mounted) return;
    setState(() => _focused = focused);
    if (focused) {
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(widget.radius ?? 12.r);
    final still = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: widget.onTap != null,
      label: widget.label,
      excludeSemantics: true,
      child: AnimatedScale(
        scale: _focused && !still ? widget.lift : 1,
        duration: const Duration(milliseconds: 160),
        child: Container(
          foregroundDecoration: BoxDecoration(
            borderRadius: shape,
            border: Border.all(
              width: 2.r,
              color: _focused
                  ? Theme.of(context).colorScheme.primary
                  : Colors.transparent,
            ),
          ),
          child: ClipRRect(
            borderRadius: shape,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                onFocusChange: _onFocus,
                focusColor: Colors.transparent,
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Image that fills its box, or the initials of the title on a colour drawn
/// from it: a game without artwork still looks finished.
class Poster extends StatelessWidget {
  const Poster({
    super.key,
    required this.file,
    required this.title,
    this.cacheWidth = 360,
    this.showTitle = true,
  });

  final File? file;
  final String title;
  final int cacheWidth;
  final bool showTitle;

  static Color tintOf(String title) {
    final sum = title.codeUnits.fold(0, (sum, unit) => (sum * 31 + unit) % 360);
    return HSLColor.fromAHSL(1, sum.toDouble(), 0.42, 0.34).toColor();
  }

  @override
  Widget build(BuildContext context) {
    final tint = tintOf(title);
    final blank = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tint, Color.lerp(tint, Colors.black, 0.55)!],
        ),
      ),
      child: showTitle
          ? Center(
              child: Padding(
                padding: EdgeInsets.all(8.r),
                child: Text(
                  title,
                  maxLines: 4,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.r,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            )
          : const SizedBox.expand(),
    );
    final image = file;
    return SizedBox.expand(
      child: image == null
          ? blank
          : Image.file(
              image,
              fit: BoxFit.cover,
              cacheWidth: cacheWidth,
              gaplessPlayback: true,
              errorBuilder: (context, error, stack) => blank,
            ),
    );
  }
}

/// Cover in the backlog grid: status badge, rating and playtime on it.
class BacklogCard extends StatelessWidget {
  const BacklogCard({
    super.key,
    required this.cover,
    required this.title,
    required this.status,
    required this.onTap,
    this.rating,
    this.footnote = '',
  });

  final File? cover;
  final String title;
  final BacklogStatus status;
  final int? rating;
  final String footnote;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.onSurface;
    final stars = rating;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: FocusFrame(
            onTap: onTap,
            lift: 1.05,
            label: '$title, ${status.label}',
            child: Stack(
              fit: StackFit.expand,
              children: [
                Poster(file: cover, title: title),
                Positioned(
                  left: 5.r,
                  top: 5.r,
                  child: CircleAvatar(
                    radius: 9.r,
                    backgroundColor: status.color,
                    child: Icon(status.icon, size: 12.r, color: Colors.black87),
                  ),
                ),
                if (stars != null)
                  Positioned(
                    right: 5.r,
                    top: 5.r,
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 5.r,
                        vertical: 2.r,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(8.r),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.star_rounded,
                            size: 10.r,
                            color: const Color(0xFFFFC83D),
                          ),
                          SizedBox(width: 2.r),
                          Text(
                            '$stars',
                            style: TextStyle(
                              fontSize: 10.r,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SizedBox(height: 4.r),
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10.r, fontWeight: FontWeight.w600),
        ),
        Text(
          footnote,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 9.r,
            color: surface.withValues(alpha: 0.6),
          ),
        ),
      ],
    );
  }
}

/// Wide card of a game being played, over its own artwork.
class NowPlayingCard extends StatelessWidget {
  const NowPlayingCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.status,
    required this.cover,
    required this.background,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final BacklogStatus status;
  final File? cover;
  final File? background;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 270.r,
    child: FocusFrame(
      onTap: onTap,
      radius: 16.r,
      label: '$title, ${status.label}, $subtitle',
      child: Stack(
        fit: StackFit.expand,
        children: [
          Poster(
            file: background ?? cover,
            title: title,
            cacheWidth: 900,
            showTitle: false,
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xE6000000), Color(0x59000000)],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(10.r),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8.r),
                  child: AspectRatio(
                    aspectRatio: 0.72,
                    child: Poster(file: cover, title: title, showTitle: false),
                  ),
                ),
                SizedBox(width: 12.r),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        status.label.toUpperCase(),
                        style: TextStyle(
                          fontSize: 9.r,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                          color: status.color,
                        ),
                      ),
                      SizedBox(height: 3.r),
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.r,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(height: 3.r),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.r, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Share of each status, in the colours of the filters.
class StatusBar extends StatelessWidget {
  const StatusBar(this.counts, {super.key});
  final Map<BacklogStatus, int> counts;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(4.r),
    child: SizedBox(
      height: 6.r,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final status in const [
            BacklogStatus.completed,
            BacklogStatus.inProgress,
            BacklogStatus.replaying,
            BacklogStatus.planned,
            BacklogStatus.notStarted,
            BacklogStatus.dropped,
          ])
            if ((counts[status] ?? 0) > 0)
              Expanded(
                flex: counts[status]!,
                child: ColoredBox(color: status.color),
              ),
        ],
      ),
    ),
  );
}

/// Ten stars, one button each.
class RatingRow extends StatelessWidget {
  const RatingRow({super.key, required this.rating, required this.onChanged});

  final int? rating;

  /// Null removes the rating: press the current one again.
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    children: [
      for (var value = 1; value <= 10; value++)
        FocusFrame(
          radius: 16.r,
          label: '$value out of 10',
          onTap: () => onChanged(value == rating ? null : value),
          child: Padding(
            padding: EdgeInsets.all(4.r),
            child: Icon(
              value <= (rating ?? 0)
                  ? Icons.star_rounded
                  : Icons.star_border_rounded,
              size: 20.r,
              color: value <= (rating ?? 0)
                  ? const Color(0xFFFFC83D)
                  : Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ),
    ],
  );
}

/// Title row of a part of a page.
class PartTitle extends StatelessWidget {
  const PartTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: 12.r, bottom: 8.r),
    child: Text(
      text,
      style: TextStyle(fontSize: 13.r, fontWeight: FontWeight.w700),
    ),
  );
}

/// Grid measures shared by the backlog and the collections.
SliverGridDelegate coverGrid({double width = 96, double ratio = 0.58}) =>
    SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: width.r,
      mainAxisSpacing: 12.r,
      crossAxisSpacing: 10.r,
      childAspectRatio: ratio,
    );
