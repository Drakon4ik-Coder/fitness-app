import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../ui_components/ui_components.dart';
import '../../../ui_system/app_palette.dart';
import '../../../ui_system/tokens.dart';
import 'calorie_ring.dart';

const double _radius = 6;
const double _minHeight = 44;

/// A logged meal's name as a button that highlights the meal. The small ring
/// shows where the meal sits on the big one, so the two are linked by position
/// as well as by colour.
class MealBadge extends StatelessWidget {
  const MealBadge({
    super.key,
    required this.name,
    required this.totalKcal,
    required this.color,
    required this.slice,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });

  final String name;
  final int totalKcal;
  final Color color;

  /// Null for a meal without calories, which has no section on the ring.
  final RingSlice? slice;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final scheme = palette.scheme;
    final ink = palette.onFill(color);
    return Semantics(
      button: true,
      selected: selected,
      label: '$name, $totalKcal kilocalories',
      excludeSemantics: true,
      onTap: onTap,
      child: CustomPaint(
        foregroundPainter: _SpinePainter(color),
        child: Material(
          color: selected ? color : scheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_radius),
            side: BorderSide(color: selected ? color : palette.guide),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: _BadgeContent(
              name: name,
              textColor: selected
                  ? ink
                  : dimmed
                  ? scheme.onSurfaceVariant
                  : scheme.onSurface,
              ring: _MiniRingPainter(
                slice: slice,
                arcColor: selected ? ink : color,
                trackColor: selected
                    ? ink.withValues(alpha: 0.25)
                    : palette.guide,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An unlogged meal's name: the same shape in dashes, and not a button, since
/// there is nothing to highlight.
class EmptyMealBadge extends StatelessWidget {
  const EmptyMealBadge({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return DashedOutline(
      color: palette.guideStrong,
      radius: _radius,
      child: _BadgeContent(
        name: name,
        textColor: palette.scheme.onSurface,
        ring: _MiniRingPainter(
          slice: null,
          arcColor: palette.guideStrong,
          trackColor: palette.guideStrong,
          dashed: true,
        ),
      ),
    );
  }
}

class _BadgeContent extends StatelessWidget {
  const _BadgeContent({
    required this.name,
    required this.textColor,
    required this.ring,
  });

  final String name;
  final Color textColor;
  final _MiniRingPainter ring;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: _minHeight),
    child: Padding(
      padding: const EdgeInsets.only(left: 11, right: AppSpacing.md),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(size: const Size.square(20), painter: ring),
          const SizedBox(width: AppSpacing.sm),
          Flexible(
            child: Text(
              name,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontSize: 15,
                letterSpacing: 0,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The coloured left edge. Painted, because Flutter can't round the corners of
/// a border whose sides differ.
class _SpinePainter extends CustomPainter {
  const _SpinePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Rect.fromLTWH(0, 0, 3, size.height))
      ..drawRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          const Radius.circular(_radius),
        ),
        Paint()..color = color,
      );
  }

  @override
  bool shouldRepaint(covariant _SpinePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _MiniRingPainter extends CustomPainter {
  const _MiniRingPainter({
    required this.slice,
    required this.arcColor,
    required this.trackColor,
    this.dashed = false,
  });

  final RingSlice? slice;
  final Color arcColor;
  final Color trackColor;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final circle = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: 7.4,
    );
    final track = Path()..addOval(circle);
    canvas.drawPath(
      dashed ? dashPath(track, dash: 2.8, gap: 2.4) : track,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = dashed ? 2 : 2.6
        ..color = trackColor,
    );
    final arc = slice;
    if (arc == null) return;
    canvas.drawArc(
      circle,
      arc.start - math.pi / 2,
      arc.sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..color = arcColor,
    );
  }

  @override
  bool shouldRepaint(covariant _MiniRingPainter oldDelegate) =>
      oldDelegate.slice != slice ||
      oldDelegate.arcColor != arcColor ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.dashed != dashed;
}
