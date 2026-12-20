import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../ui_system/app_palette.dart';
import '../../../ui_system/tokens.dart';
import '../data/nutrient_catalog.dart';
import 'nutrient_breakdown_view.dart' show formatNutrientValue;

// Today page: focus-nutrient rows and their day-state model (KAN-124:
// extracted from nutrition_today_page.dart).

/// One focus nutrient's day state. [amount] is in the spec's canonical unit;
/// null means foods were logged but none reported this nutrient.
class FocusSummary {
  const FocusSummary({
    required this.spec,
    required this.amount,
    this.incomplete = false,
  });

  final NutrientSpec spec;
  final double? amount;

  /// The total is a floor — some of the day's foods didn't report it.
  final bool incomplete;
}

const double _columnGap = AppSpacing.md;
const double _goalLineWidth = 2;
const double _statusIconSize = 14;

/// The narrowest bar still worth comparing.
const double _minBarWidth = 72;

/// The user's focus nutrients, one row each: name, bar, "215 / 260 g". Every
/// bar is drawn against the same vertical goal line, so how full the day is
/// can be compared across nutrients at a glance.
class FocusNutrientRows extends StatelessWidget {
  const FocusNutrientRows({
    super.key,
    required this.summaries,
    required this.warnNutrients,
  });

  final List<FocusSummary> summaries;
  final Set<String> warnNutrients;

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final summary in summaries)
        _RowContent.of(context, summary, warnNutrients),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        // The columns are as wide as their widest text, so the goal line is
        // one straight line. When that leaves no room for a useful bar (large
        // text, long names) every row puts its bar underneath instead.
        var labelWidth = 106.0;
        var amountWidth = 84.0;
        for (final row in rows) {
          labelWidth = math.max(labelWidth, row.labelWidth);
          amountWidth = math.max(amountWidth, row.amountWidth);
        }
        final stacked =
            constraints.maxWidth - labelWidth - amountWidth - 2 * _columnGap <
            _minBarWidth;
        return Column(
          children: [
            for (final row in rows)
              Semantics(
                label: row.semanticLabel,
                excludeSemantics: true,
                child: stacked
                    ? _StackedRow(row: row)
                    : _InlineRow(
                        row: row,
                        labelWidth: labelWidth,
                        amountWidth: amountWidth,
                      ),
              ),
          ],
        );
      },
    );
  }
}

/// A row's texts, measured, and its bar.
class _RowContent {
  const _RowContent({
    required this.label,
    required this.labelWidth,
    required this.amount,
    required this.amountWidth,
    required this.icon,
    required this.progress,
    required this.barColor,
    required this.semanticLabel,
  });

  factory _RowContent.of(
    BuildContext context,
    FocusSummary summary,
    Set<String> warnNutrients,
  ) {
    final palette = AppPalette.of(context);
    final scheme = palette.scheme;
    final spec = summary.spec;
    final amount = summary.amount;
    final goal = spec.dailyTarget;
    final incomplete = amount != null && summary.incomplete;
    // A floor total's overshoot is unreliable, so incomplete takes precedence.
    final reached = amount != null && !incomplete && amount > goal
        ? overGoalTreatment(spec, warnNutrients)
        : null;
    // The row shows rounded figures, so 70.4 of 70 reads "70 / 70 g". Flagging
    // that as over goal would contradict the numbers next to it; a reached
    // target still gets its check.
    final looksOver =
        amount != null &&
        formatNutrientValue(amount) != formatNutrientValue(goal);
    final treatment = looksOver || reached == OverGoalTreatment.celebrate
        ? reached
        : null;
    final warn = treatment == OverGoalTreatment.warn;

    final base = Theme.of(context).textTheme.bodyMedium?.copyWith(
      fontSize: 15,
      height: 20 / 15,
      letterSpacing: 0,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: scheme.onSurface,
    );
    final label = TextSpan(text: spec.label, style: base);
    final figures = TextSpan(
      text: amount == null
          ? '—'
          : '${incomplete ? '~' : ''}${formatNutrientValue(amount)}',
      style: base?.copyWith(
        fontWeight: FontWeight.w600,
        color: warn
            ? palette.warning
            : amount == null || incomplete
            ? scheme.onSurfaceVariant
            : null,
      ),
      children: [
        TextSpan(
          text: ' / ${formatNutrientValue(goal)} ${spec.unit}',
          style: base?.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w400,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    final icon = _statusIcon(treatment, palette);
    return _RowContent(
      label: label,
      labelWidth: _widthOf(context, label),
      amount: figures,
      amountWidth:
          _widthOf(context, figures) +
          (icon == null ? 0 : _statusIconSize + AppSpacing.xs),
      icon: icon,
      progress: amount == null || goal <= 0
          ? 0
          : (amount / goal).clamp(0.0, 1.0).toDouble(),
      // Past the goal the bar can't grow, so it changes colour. Reaching a
      // target-type goal is good news and gets a check instead. Amber on the
      // figure, with an icon, stays reserved for opted-in warnings (KAN-38).
      barColor: warn || treatment == OverGoalTreatment.neutral
          ? palette.warning
          : scheme.onSurfaceVariant.withValues(alpha: incomplete ? 0.45 : 1),
      semanticLabel: _describe(summary, treatment),
    );
  }

  final TextSpan label;
  final double labelWidth;
  final TextSpan amount;
  final double amountWidth;
  final Widget? icon;
  final double progress;
  final Color barColor;
  final String semanticLabel;

  /// How a nutrient reads once its goal is exceeded (KAN-38): a warning only
  /// when the user opted the nutrient into warnings; a check for target-type
  /// nutrients, where reaching the goal is the point; nothing for the rest,
  /// whose bar and figures already say it. An icon, because colour alone would hide
  /// the state from colour-blind users.
  static Widget? _statusIcon(
    OverGoalTreatment? treatment,
    AppPalette palette,
  ) => switch (treatment) {
    OverGoalTreatment.warn => Icon(
      Icons.warning_amber_rounded,
      size: _statusIconSize,
      color: palette.warning,
    ),
    OverGoalTreatment.celebrate => Icon(
      Icons.check,
      size: _statusIconSize,
      color: palette.scheme.onSurface,
    ),
    OverGoalTreatment.neutral || null => null,
  };

  static String _describe(FocusSummary summary, OverGoalTreatment? treatment) {
    final spec = summary.spec;
    final amount = summary.amount;
    if (amount == null) return '${spec.label}, no data';
    final goal = spec.dailyTarget;
    final unit = spec.unit;
    final state = summary.incomplete
        ? 'incomplete, some foods did not report it'
        : switch (treatment) {
            null =>
              '${formatNutrientValue(math.max(0, goal - amount))} $unit left',
            OverGoalTreatment.celebrate => 'goal reached',
            OverGoalTreatment.warn || OverGoalTreatment.neutral =>
              '${formatNutrientValue(amount - goal)} $unit over goal',
          };
    return '${spec.label}, ${formatNutrientValue(amount)} of '
        '${formatNutrientValue(goal)} $unit, $state';
  }

  static double _widthOf(BuildContext context, TextSpan text) {
    final painter = TextPainter(
      text: TextSpan(
        style: DefaultTextStyle.of(context).style,
        children: [text],
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble();
    painter.dispose();
    return width;
  }
}

class _InlineRow extends StatelessWidget {
  const _InlineRow({
    required this.row,
    required this.labelWidth,
    required this.amountWidth,
  });

  final _RowContent row;
  final double labelWidth;
  final double amountWidth;

  @override
  Widget build(BuildContext context) {
    // Rows touch each other, which is what joins the goal line up.
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(20) + AppSpacing.sm,
      child: Row(
        children: [
          SizedBox(width: labelWidth, child: Text.rich(row.label, maxLines: 1)),
          const SizedBox(width: _columnGap),
          Expanded(child: _GoalBar(row: row)),
          const SizedBox(width: _columnGap),
          SizedBox(
            width: amountWidth,
            child: _Amount(row: row),
          ),
        ],
      ),
    );
  }
}

/// Large text: name and amount on their own lines if needed, then the bar.
class _StackedRow extends StatelessWidget {
  const _StackedRow({required this.row});

  final _RowContent row;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: _columnGap,
          children: [
            Text.rich(row.label),
            _Amount(row: row),
          ],
        ),
        SizedBox(height: 20, child: _GoalBar(row: row)),
      ],
    ),
  );
}

class _Amount extends StatelessWidget {
  const _Amount({required this.row});

  final _RowContent row;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (row.icon != null) ...[
        row.icon!,
        const SizedBox(width: AppSpacing.xs),
      ],
      Flexible(child: Text.rich(row.amount, textAlign: TextAlign.end)),
    ],
  );
}

class _GoalBar extends StatelessWidget {
  const _GoalBar({required this.row});

  final _RowContent row;

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: const Key('goalBar'),
    size: Size.infinite,
    painter: _GoalBarPainter(
      progress: row.progress,
      barColor: row.barColor,
      trackColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      goalColor: AppPalette.of(context).guideStrong,
    ),
  );
}

class _GoalBarPainter extends CustomPainter {
  const _GoalBarPainter({
    required this.progress,
    required this.barColor,
    required this.trackColor,
    required this.goalColor,
  });

  final double progress;
  final Color barColor;
  final Color trackColor;
  final Color goalColor;

  @override
  void paint(Canvas canvas, Size size) {
    final length = size.width - _goalLineWidth;
    final middle = size.height / 2;
    void bar(double width, double height, Color color) => canvas.drawRect(
      Rect.fromLTWH(0, middle - height / 2, width, height),
      Paint()..color = color,
    );
    bar(length, 2, trackColor);
    bar(length * progress, 6, barColor);
    canvas.drawRect(
      Rect.fromLTWH(length, 0, _goalLineWidth, size.height),
      Paint()..color = goalColor,
    );
  }

  @override
  bool shouldRepaint(covariant _GoalBarPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.barColor != barColor ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.goalColor != goalColor;
}

/// The day's focus nutrients and the way into the full breakdown. The whole
/// block is tappable; the arrow shows that, and is the button screen readers
/// get, so the rows can keep announcing their own figures.
class FocusNutrientsPanel extends StatelessWidget {
  const FocusNutrientsPanel({
    super.key,
    required this.summaries,
    required this.warnNutrients,
    required this.onViewAll,
  });

  final List<FocusSummary> summaries;
  final Set<String> warnNutrients;
  final VoidCallback onViewAll;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onViewAll,
      excludeFromSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(
          left: AppSpacing.lg,
          right: AppSpacing.xs,
          top: AppSpacing.xs,
          bottom: AppSpacing.md,
        ),
        child: Row(
          children: [
            Expanded(
              child: FocusNutrientRows(
                summaries: summaries,
                warnNutrients: warnNutrients,
              ),
            ),
            IconButton(
              tooltip: 'View full nutrients',
              onPressed: onViewAll,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.chevron_right, size: 20),
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
