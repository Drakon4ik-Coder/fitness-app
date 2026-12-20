import 'package:flutter/material.dart';
import '../../../ui_system/app_palette.dart';
import '../../../ui_system/tokens.dart';
import '../data/nutrient_catalog.dart';
import 'nutrient_breakdown_view.dart' show formatNutrientValue;

// Today page: focus-nutrient card, its tiles and day-state model (KAN-124:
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

/// The bordered focus-nutrients card: a single row of tiles for up to three,
/// a 2×2 grid for four (four labels + values in one row would be cramped).
/// Slot accents come from [AppPalette.focusAccents] so the card
/// matches the amount-sheet pills and add-meal summary.
class FocusNutrientsCard extends StatelessWidget {
  const FocusNutrientsCard({
    super.key,
    required this.summaries,
    required this.warnNutrients,
  });

  final List<FocusSummary> summaries;
  final Set<String> warnNutrients;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppPalette.of(context).hairline),
        // Part of the neon look; on a light theme it reads as a grey smudge.
        boxShadow: [
          if (AppPalette.of(context).glows)
            BoxShadow(
              color: AppPalette.of(context).hairline,
              offset: const Offset(0, 2),
              blurRadius: 4,
              spreadRadius: 0,
              blurStyle: BlurStyle.inner,
            ),
        ],
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // One layout decision for the whole card: if any tile's label and
          // value can't share a line, every tile stacks them. Deciding per
          // tile put one tile's bar a line lower than its neighbours' (a long
          // label like "SATURATED FAT" at 1.0x, or FAT vs PROTEIN at 2x).
          final perRow = summaries.length <= 3 ? summaries.length : 2;
          final tileWidth = perRow == 0
              ? constraints.maxWidth
              : (constraints.maxWidth - _tileGap * (perRow - 1)) / perRow;
          final stacked = summaries.any(
            (summary) => !_fitsOnOneLine(context, summary, tileWidth),
          );
          final lineHeight = _headlineLineHeight(context);
          final tiles = [
            for (var i = 0; i < summaries.length; i++)
              Expanded(
                child: _FocusTile(
                  summary: summaries[i],
                  accent:
                      AppPalette.of(context).focusAccents[i %
                          AppPalette.of(context).focusAccents.length],
                  warnNutrients: warnNutrients,
                  stacked: stacked,
                  lineHeight: lineHeight,
                ),
              ),
          ];
          const gap = SizedBox(width: _tileGap);
          // Top-aligned: a status line that wraps makes one tile taller, and
          // the default centering would then shift the shorter tiles' bars.
          Row row(List<Widget> children) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          );
          return tiles.length <= 3
              ? row([
                  for (var i = 0; i < tiles.length; i++) ...[
                    if (i > 0) gap,
                    tiles[i],
                  ],
                ])
              : Column(
                  children: [
                    row([tiles[0], gap, tiles[1]]),
                    const SizedBox(height: AppSpacing.md),
                    row([tiles[2], gap, tiles[3]]),
                  ],
                );
        },
      ),
    );
  }
}

const double _tileGap = AppSpacing.md;

/// Minimum space between a tile's label and value while they share a line.
const double _labelValueGap = AppSpacing.xs;

/// [text]'s size on one line with the styles and text scale the tile uses.
Size _measure(BuildContext context, String text, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final size = painter.size;
  painter.dispose();
  return size;
}

/// Whether [summary]'s label and value fit side by side in [width].
bool _fitsOnOneLine(BuildContext context, FocusSummary summary, double width) {
  final theme = Theme.of(context);
  final needed =
      _measure(
        context,
        summary.spec.label.toUpperCase(),
        _labelStyle(theme),
      ).width +
      _labelValueGap +
      _measure(context, _valueText(summary), _valueStyle(theme, null)).width;
  return needed <= width;
}

/// One headline line's full-size height. A label scaled down to fit its tile
/// keeps this height, so a long label never lifts its bar above the others.
double _headlineLineHeight(BuildContext context) {
  final theme = Theme.of(context);
  final label = _measure(context, 'Hg', _labelStyle(theme)).height;
  final value = _measure(context, 'Hg', _valueStyle(theme, null)).height;
  return label > value ? label : value;
}

TextStyle? _labelStyle(ThemeData theme) => theme.textTheme.labelSmall?.copyWith(
  fontWeight: FontWeight.bold,
  color: theme.colorScheme.onSurfaceVariant,
  letterSpacing: -0.5,
);

TextStyle? _valueStyle(ThemeData theme, Color? color) => theme
    .textTheme
    .labelSmall
    ?.copyWith(fontWeight: FontWeight.bold, color: color);

/// The tile's headline figure: "150g", "~320 mg" (a floor total), or "—".
String _valueText(FocusSummary summary) {
  final amount = summary.amount;
  if (amount == null) return '—';
  final unit = summary.spec.unit == 'g' ? 'g' : ' ${summary.spec.unit}';
  return '${summary.incomplete ? '~' : ''}${formatNutrientValue(amount)}$unit';
}

// How a nutrient reads once its goal is exceeded (KAN-38): amber only when the
// user opted the nutrient into warnings; restrict-type nutrients over are
// neutral information; target-type nutrients — protein, fiber, vitamins,
// minerals — hit their target, which is the goal, so they celebrate.
({Color textColor, Color barColor, String suffix}) _overTreatmentColors(
  NutrientSpec spec,
  Color accent,
  Set<String> warnNutrients,
  AppPalette palette,
) {
  switch (overGoalTreatment(spec, warnNutrients)) {
    case OverGoalTreatment.warn:
      return (
        textColor: palette.warning,
        barColor: palette.warning,
        suffix: 'over',
      );
    case OverGoalTreatment.neutral:
      return (
        textColor: palette.scheme.onSurfaceVariant,
        barColor: accent,
        suffix: 'over',
      );
    case OverGoalTreatment.celebrate:
      return (textColor: accent, barColor: accent, suffix: '✓');
  }
}

/// One focus nutrient's tile: label + amount, progress toward the goal, and
/// the left/over/incomplete/no-data status line.
class _FocusTile extends StatelessWidget {
  const _FocusTile({
    required this.summary,
    required this.accent,
    required this.warnNutrients,
    required this.stacked,
    required this.lineHeight,
  });

  final FocusSummary summary;
  final Color accent;
  final Set<String> warnNutrients;

  /// Label above value instead of beside it; decided by the card for every
  /// tile at once so the bars stay level.
  final bool stacked;

  /// Fixed height of each headline line (see [_headlineLineHeight]).
  final double lineHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final spec = summary.spec;
    // Grams read as "150g"; other units keep a thin space ("320 mg").
    final unit = spec.unit == 'g' ? 'g' : ' ${spec.unit}';

    final amount = summary.amount;
    final noData = amount == null;
    final goal = spec.dailyTarget;
    final over = noData ? 0.0 : amount - goal;
    // A floor total's over/left is unreliable, so the incomplete hint takes
    // precedence over over-limit.
    final incomplete = !noData && summary.incomplete;
    final isOver = !noData && !incomplete && over > 0;
    final progress = noData || goal <= 0
        ? 0.0
        : (amount / goal).clamp(0.0, 1.0).toDouble();
    final treatment = isOver
        ? _overTreatmentColors(
            spec,
            accent,
            warnNutrients,
            AppPalette.of(context),
          )
        : null;
    final barColor = incomplete
        ? accent.withValues(alpha: 0.35)
        : treatment?.barColor ?? accent;
    final valueColor = noData || incomplete
        ? scheme.onSurfaceVariant
        : treatment?.textColor ?? accent;
    final valueText = _valueText(summary);
    final statusText = noData
        ? 'no data'
        : incomplete
        ? 'incomplete'
        : isOver
        ? '+${formatNutrientValue(over)}$unit ${treatment!.suffix}'
        : '${formatNutrientValue(goal - amount)}$unit left';
    final statusColor = noData || incomplete
        ? scheme.onSurfaceVariant
        : treatment?.textColor ?? scheme.onSurface.withValues(alpha: 0.6);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _TileHeadline(
          label: Text(spec.label.toUpperCase(), style: _labelStyle(theme)),
          value: Text(valueText, style: _valueStyle(theme, valueColor)),
          stacked: stacked,
          lineHeight: lineHeight,
        ),
        const SizedBox(height: AppSpacing.xs),
        LinearProgressIndicator(
          value: progress,
          backgroundColor: scheme.surfaceContainerHighest,
          color: barColor,
          minHeight: 6,
          borderRadius: BorderRadius.circular(9999),
        ),
        const SizedBox(height: AppSpacing.xs),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            statusText,
            // Muted color + the value's "~" prefix already mark estimates;
            // italic at this size only hurt legibility (KAN-40).
            style: theme.textTheme.labelSmall?.copyWith(
              color: statusColor,
              fontWeight: isOver ? FontWeight.bold : null,
            ),
          ),
        ),
      ],
    );
  }
}

/// A tile's label and value: side by side at opposite edges, or stacked.
/// Either side scales down as a last resort, so a single word wider than the
/// tile shrinks intact rather than being cut ("PRO…") (KAN-40).
class _TileHeadline extends StatelessWidget {
  const _TileHeadline({
    required this.label,
    required this.value,
    required this.stacked,
    required this.lineHeight,
  });

  final Widget label;
  final Widget value;
  final bool stacked;
  final double lineHeight;

  @override
  Widget build(BuildContext context) {
    // Scaling shrinks height along with width; the fixed line height keeps
    // a shrunk label from making its tile shorter than its neighbours.
    Widget fit(Widget child) => SizedBox(
      height: lineHeight,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: child,
      ),
    );
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [fit(label), fit(value)],
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(child: fit(label)),
        const SizedBox(width: _labelValueGap),
        fit(value),
      ],
    );
  }
}

/// The tappable row leading to the full vitamins/minerals breakdown page.
class ViewFullNutrientsLink extends StatelessWidget {
  const ViewFullNutrientsLink({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.md,
            ),
            child: Row(
              children: [
                Icon(Icons.insights, size: 18, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'View full nutrients',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right, color: scheme.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
