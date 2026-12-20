import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../ui_components/ui_components.dart';
import '../../../ui_system/app_palette.dart';
import '../../../ui_system/lumina_health_theme.dart';
import '../data/food_models.dart';
import 'amount_sheet.dart' show mealTypeAccent;

/// One section of the calorie ring. Angles are radians clockwise from the top.
/// A null [meal] is the part of the goal not eaten yet.
typedef RingSlice = ({MealType? meal, double start, double sweep});

/// Smallest section drawn. Below this the rounded corners would overlap, and
/// a 10 kcal coffee would be too thin to see or tap.
const double _minSweep = 10 * math.pi / 180;

/// Splits the ring between the meals in [kcalByMeal] (in that order) and the
/// [remaining] kcal. Over goal there is nothing remaining, so the meals share
/// the whole ring. Meals without calories get no section.
List<RingSlice> ringSlices(Map<MealType, int> kcalByMeal, int remaining) {
  final parts = <(MealType?, int)>[
    for (final MapEntry(key: meal, value: kcal) in kcalByMeal.entries)
      if (kcal > 0) (meal, kcal),
    if (remaining > 0) (null, remaining),
  ];
  // Nothing to divide: no goal and nothing eaten.
  if (parts.isEmpty) return [(meal: null, start: 0, sweep: 2 * math.pi)];

  // Parts under the minimum are raised to it and the rest share what is left.
  // Shrinking the rest can push another one under, hence the loop.
  final raised = <int>{};
  double sweepPerKcal() {
    var kcal = 0;
    for (var i = 0; i < parts.length; i++) {
      if (!raised.contains(i)) kcal += parts[i].$2;
    }
    return kcal == 0 ? 0 : (2 * math.pi - raised.length * _minSweep) / kcal;
  }

  var scale = sweepPerKcal();
  for (var i = 0; i < parts.length; i++) {
    if (!raised.contains(i) && parts[i].$2 * scale < _minSweep) {
      raised.add(i);
      scale = sweepPerKcal();
      i = -1;
    }
  }

  var start = 0.0;
  return [
    for (var i = 0; i < parts.length; i++)
      () {
        final sweep = raised.contains(i) ? _minSweep : parts[i].$2 * scale;
        final slice = (meal: parts[i].$1, start: start, sweep: sweep);
        start += sweep;
        return slice;
      }(),
  ];
}

/// The day's calories as a ring: one tappable section per meal, and a dashed
/// section for what is left of the goal.
class CalorieRing extends StatefulWidget {
  const CalorieRing({
    super.key,
    required this.slices,
    required this.selectedMeal,
    required this.onMealTap,
  });

  static const double size = 276;

  /// How long a selection takes to settle, here and in the meal list.
  static const Duration transition = Duration(milliseconds: 180);

  /// Edge of the circle the centre content has to stay inside.
  static const double innerRadius = _bandRadius - _bandWidth / 2 - 2;

  static const double _bandRadius = 115;
  static const double _bandWidth = 18;

  /// The band is 18px wide; taps count in a 44px one around it.
  static const double _tapReach = 22;

  final List<RingSlice> slices;
  final MealType? selectedMeal;
  final ValueChanged<MealType> onMealTap;

  @override
  State<CalorieRing> createState() => _CalorieRingState();
}

class _CalorieRingState extends State<CalorieRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _selection = AnimationController(
    vsync: this,
    duration: CalorieRing.transition,
    value: 1,
  );
  late final Animation<double> _easedSelection = _selection.drive(
    CurveTween(curve: Curves.easeOutCubic),
  );

  /// Emphasis of each meal when the running transition started. Not the old
  /// target: a tap during a transition has to carry on from what is on screen.
  Map<MealType, double> _from = const {};

  @override
  void didUpdateWidget(covariant CalorieRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedMeal == widget.selectedMeal) return;
    _from = {
      for (final meal in MealType.values)
        meal: _emphasis(
          meal,
          _from,
          oldWidget.selectedMeal,
          _easedSelection.value,
        ),
    };
    if (MediaQuery.disableAnimationsOf(context)) {
      _selection.value = 1;
    } else {
      _selection.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  MealType? _mealAt(Offset position) {
    final fromCentre =
        position - const Offset(CalorieRing.size / 2, CalorieRing.size / 2);
    if ((fromCentre.distance - CalorieRing._bandRadius).abs() >
        CalorieRing._tapReach) {
      return null;
    }
    final angle = math.atan2(fromCentre.dx, -fromCentre.dy) % (2 * math.pi);
    for (final slice in widget.slices) {
      if (angle >= slice.start && angle < slice.start + slice.sweep) {
        return slice.meal;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // The meal badges below do the same and are what screen readers get.
      excludeFromSemantics: true,
      onTapUp: (details) {
        final meal = _mealAt(details.localPosition);
        if (meal != null) widget.onMealTap(meal);
      },
      child: CustomPaint(
        size: const Size.square(CalorieRing.size),
        painter: _CalorieRingPainter(
          slices: widget.slices,
          selectedMeal: widget.selectedMeal,
          from: _from,
          selection: _easedSelection,
          mealColors: [
            for (final slice in widget.slices)
              slice.meal == null
                  ? palette.guideStrong
                  : mealTypeAccent(context, slice.meal!),
          ],
          letterColor: palette.onFill,
          letterStyle: Theme.of(context).textTheme.titleLarge!.copyWith(
            fontSize: 11,
            height: 1,
            letterSpacing: 0,
          ),
          chamberColor: palette.scheme.surface,
          panelColor: palette.scheme.surfaceContainerLow,
          glowSigma: LuminaHealthTheme.effectsOf(context).glowHigh,
        ),
      ),
    );
  }
}

/// How much [meal] stands out, [progress] of the way to [selected]: 1 for the
/// selected meal, -1 for the ones stepping back, 0 when none is selected.
double _emphasis(
  MealType meal,
  Map<MealType, double> from,
  MealType? selected,
  double progress,
) {
  final target = selected == null ? 0.0 : (meal == selected ? 1.0 : -1.0);
  return lerpDouble(from[meal] ?? 0, target, progress)!;
}

class _CalorieRingPainter extends CustomPainter {
  const _CalorieRingPainter({
    required this.slices,
    required this.selectedMeal,
    required this.mealColors,
    required this.letterColor,
    required this.letterStyle,
    required this.chamberColor,
    required this.panelColor,
    required this.glowSigma,
    required this.from,
    required this.selection,
  }) : super(repaint: selection);

  final List<RingSlice> slices;
  final MealType? selectedMeal;

  /// Where each meal's emphasis started, and how far the change to
  /// [selectedMeal] is.
  final Map<MealType, double> from;
  final Animation<double> selection;

  /// Colour of each slice, by index.
  final List<Color> mealColors;

  /// Text colour that is readable on a section's colour.
  final Color Function(Color fill) letterColor;
  final TextStyle letterStyle;
  final Color chamberColor;
  final Color panelColor;
  final double glowSigma;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    for (var i = 0; i < slices.length; i++) {
      final slice = slices[i];
      if (slice.meal == null) {
        _paintRemaining(canvas, slice, mealColors[i]);
      } else {
        _paintMeal(canvas, slice, mealColors[i]);
      }
    }
  }

  void _paintRemaining(Canvas canvas, RingSlice slice, Color color) {
    final path = _section(slice, width: 16.5, gap: 3.1, corner: 4.5);
    canvas
      ..drawPath(path, Paint()..color = chamberColor)
      ..drawPath(
        dashPath(path, dash: 4.5, gap: 3.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = color,
      );
  }

  void _paintMeal(Canvas canvas, RingSlice slice, Color color) {
    final emphasis = _emphasis(
      slice.meal!,
      from,
      selectedMeal,
      selection.value,
    );
    final raised = math.max(0.0, emphasis);
    final faded = math.max(0.0, -emphasis);
    final path = _section(
      slice,
      width: CalorieRing._bandWidth + 4 * raised,
      gap: 2.4 - 2 * raised,
      corner: 4.5 + 2 * raised,
    );
    // Flat themes set the glow to 0, which a blur filter doesn't accept.
    if (glowSigma > 0) {
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.35 * (1 - faded))
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, glowSigma / 2),
      );
    }
    final fill = Color.alphaBlend(
      color.withValues(alpha: 1 - 0.35 * faded),
      panelColor,
    );
    canvas.drawPath(path, Paint()..color = fill);
    _paintLetter(canvas, slice, fill);
  }

  /// The meal's initial, so that a section can be told from its neighbours
  /// without knowing the colours.
  void _paintLetter(Canvas canvas, RingSlice slice, Color fill) {
    final letter = TextPainter(
      text: TextSpan(
        text: slice.meal!.label[0],
        style: letterStyle.copyWith(color: letterColor(fill)),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final angle = slice.start + slice.sweep / 2;
    letter.paint(
      canvas,
      Offset(math.sin(angle), -math.cos(angle)) * CalorieRing._bandRadius -
          letter.size.center(Offset.zero),
    );
    letter.dispose();
  }

  /// A ring section with rounded corners. [gap] is the distance kept from the
  /// cut on each side, so two neighbours sit two gaps apart at any radius.
  Path _section(
    RingSlice slice, {
    required double width,
    required double gap,
    required double corner,
  }) {
    final outer = CalorieRing._bandRadius + width / 2;
    final inner = CalorieRing._bandRadius - width / 2;
    if (slice.sweep > 2 * math.pi - 0.001) {
      return Path()
        ..fillType = PathFillType.evenOdd
        ..addOval(Rect.fromCircle(center: Offset.zero, radius: outer))
        ..addOval(Rect.fromCircle(center: Offset.zero, radius: inner));
    }
    final inset = gap + corner;
    final outerInset = math.asin(inset / (outer - corner));
    final innerInset = math.asin(inset / (inner + corner));
    final from = slice.start;
    final to = slice.start + slice.sweep;

    Offset onCircle(double angle, double radius) =>
        Offset(math.sin(angle), -math.cos(angle)) * radius;
    // A point on the straight cut: [gap] away from the line through the
    // centre, where a corner circle whose centre is [radius] out touches it.
    Offset onCut(double angle, double radius, double side) =>
        onCircle(angle, math.sqrt(radius * radius - inset * inset)) +
        Offset(math.cos(angle), math.sin(angle)) * gap * side;

    final round = Radius.circular(corner);
    return Path()
      ..moveTo(
        onCircle(from + outerInset, outer).dx,
        onCircle(from + outerInset, outer).dy,
      )
      ..arcTo(
        Rect.fromCircle(center: Offset.zero, radius: outer),
        from + outerInset - math.pi / 2,
        slice.sweep - 2 * outerInset,
        false,
      )
      ..arcToPoint(onCut(to, outer - corner, -1), radius: round)
      ..lineTo(
        onCut(to, inner + corner, -1).dx,
        onCut(to, inner + corner, -1).dy,
      )
      ..arcToPoint(onCircle(to - innerInset, inner), radius: round)
      ..arcTo(
        Rect.fromCircle(center: Offset.zero, radius: inner),
        to - innerInset - math.pi / 2,
        -(slice.sweep - 2 * innerInset),
        false,
      )
      ..arcToPoint(onCut(from, inner + corner, 1), radius: round)
      ..lineTo(
        onCut(from, outer - corner, 1).dx,
        onCut(from, outer - corner, 1).dy,
      )
      ..arcToPoint(onCircle(from + outerInset, outer), radius: round)
      ..close();
  }

  @override
  bool shouldRepaint(covariant _CalorieRingPainter oldDelegate) =>
      !listEquals(oldDelegate.slices, slices) ||
      !listEquals(oldDelegate.mealColors, mealColors) ||
      oldDelegate.selectedMeal != selectedMeal ||
      oldDelegate.from != from ||
      oldDelegate.chamberColor != chamberColor ||
      oldDelegate.panelColor != panelColor ||
      oldDelegate.glowSigma != glowSigma;
}
