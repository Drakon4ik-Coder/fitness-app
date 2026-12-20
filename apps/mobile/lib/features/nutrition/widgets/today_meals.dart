import 'package:flutter/material.dart';

import '../../../ui_components/ui_components.dart';
import '../../../ui_system/app_palette.dart';
import '../../../ui_system/tokens.dart';
import '../data/food_models.dart';
import '../data/nutrition_api_service.dart';
import 'amount_sheet.dart' show FoodImage, describeAmount;
import 'calorie_ring.dart';
import 'meal_badge.dart';

// Today page: the day's meals, each with its foods hanging off it (KAN-124:
// extracted from nutrition_today_page.dart).

class MealSummary {
  const MealSummary({
    required this.name,
    required this.mealType,
    required this.icon,
    required this.color,
    required this.entries,
  });

  final String name;
  final MealType mealType;
  final IconData icon;

  /// Per-meal accent (KAN-3): colours the meal's ring section and badge and
  /// carries into the detail sheet header, so the meal keeps its identity
  /// across surfaces.
  final Color color;
  final List<NutritionEntry> entries;

  int get totalKcal => displayKcalTotal(entries);

  /// When the meal started: its earliest food.
  DateTime? get startedAt => entries.isEmpty
      ? null
      : entries
            .map((entry) => entry.consumedAt)
            .reduce((a, b) => a.isBefore(b) ? a : b);
}

/// A meal's box reaches this far past its text, so a highlighted meal gets
/// breathing room while its text stays in line with the rest of the page.
const double _outdent = 10;

/// Where the tree's trunk runs: under the centre of the badge's small ring.
const double _trunkX = 21;
const double _treeIndent = 40;
const double _tileSize = 44;

/// One meal: a header with its badge and total, then its foods as branches.
/// An empty meal offers logging shortcuts in their place.
class TodayMealSection extends StatelessWidget {
  const TodayMealSection({
    super.key,
    required this.meal,
    required this.slice,
    required this.selected,
    required this.dimmed,
    required this.showDivider,
    required this.onSelect,
    required this.onEdit,
    required this.onAddFood,
    this.onCopyPreviousDay,
    this.copyPreviousDayLabel = 'Copy from yesterday',
  });

  final MealSummary meal;

  /// The meal's section of the calorie ring, repeated small in its badge.
  final RingSlice? slice;
  final bool selected;

  /// Another meal is selected, so this one steps back.
  final bool dimmed;
  final bool showDivider;
  final VoidCallback onSelect;

  /// Opens the meal's detail sheet.
  final VoidCallback onEdit;

  /// An empty meal has no detail sheet to open, so it offers a logging
  /// shortcut instead: straight to add-food with this meal preselected
  /// (KAN-36).
  final VoidCallback onAddFood;

  /// One-tap repeat of the previous day's version of this meal (KAN-51).
  /// Non-null only while the meal is empty and the previous day is known
  /// locally to have entries for it.
  final VoidCallback? onCopyPreviousDay;
  final String copyPreviousDayLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final empty = meal.entries.isEmpty;
    final rows = empty ? _shortcuts(context) : _foods();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg - _outdent),
      child: Column(
        children: [
          Container(
            height: 1,
            margin: const EdgeInsets.symmetric(horizontal: _outdent),
            color: showDivider ? scheme.outline : null,
          ),
          AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : CalorieRing.transition,
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow.withValues(
                alpha: selected ? 1 : 0,
              ),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(
                color: meal.color.withValues(alpha: selected ? 1 : 0),
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _MealHeader(
                    meal: meal,
                    slice: slice,
                    selected: selected,
                    dimmed: dimmed,
                    onSelect: onSelect,
                    onAddFood: onAddFood,
                  ),
                  const SizedBox(height: 6),
                  for (var i = 0; i < rows.length; i++)
                    _Branch(
                      isFirst: i == 0,
                      isLast: i == rows.length - 1,
                      dashed: empty,
                      child: rows[i],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _foods() => [
    for (final entry in meal.entries)
      _FoodRow(
        entry: entry,
        highlighted: selected,
        dimmed: dimmed,
        onTap: onEdit,
      ),
  ];

  List<Widget> _shortcuts(BuildContext context) => [
    _ShortcutRow(
      key: Key('addFood-${meal.mealType.wireName}'),
      icon: Icons.add,
      label: 'Add food',
      semanticLabel: 'Add food to ${meal.name}',
      accent: Theme.of(context).colorScheme.primary,
      onTap: onAddFood,
    ),
    if (onCopyPreviousDay != null)
      _ShortcutRow(
        key: Key('copyPrevious-${meal.mealType.wireName}'),
        icon: Icons.copy_outlined,
        label: copyPreviousDayLabel,
        semanticLabel: '$copyPreviousDayLabel to ${meal.name}',
        onTap: onCopyPreviousDay!,
      ),
  ];
}

class _MealHeader extends StatelessWidget {
  const _MealHeader({
    required this.meal,
    required this.slice,
    required this.selected,
    required this.dimmed,
    required this.onSelect,
    required this.onAddFood,
  });

  final MealSummary meal;
  final RingSlice? slice;
  final bool selected;
  final bool dimmed;
  final VoidCallback onSelect;
  final VoidCallback onAddFood;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
    );
    final startedAt = meal.startedAt;
    // Wraps onto a second line at large text sizes instead of cutting the
    // meal's name or calories short (KAN-40).
    return Padding(
      padding: EdgeInsets.only(
        left: _outdent,
        // The pencil's own padding makes up the rest.
        right: startedAt == null ? _outdent : 0,
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.sm,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: _outdent,
            children: startedAt == null
                ? [EmptyMealBadge(name: meal.name)]
                : [
                    MealBadge(
                      name: meal.name,
                      totalKcal: meal.totalKcal,
                      color: meal.color,
                      slice: slice,
                      selected: selected,
                      dimmed: dimmed,
                      onTap: onSelect,
                    ),
                    Text(
                      TimeOfDay.fromDateTime(
                        startedAt.toLocal(),
                      ).format(context),
                      style: muted,
                    ),
                  ],
          ),
          if (startedAt == null)
            Text('No food logged', style: muted?.copyWith(fontSize: 13))
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Kcal(meal.totalKcal, size: 16, dimmed: dimmed),
                IconButton(
                  tooltip: 'Add food to ${meal.name}',
                  onPressed: onAddFood,
                  icon: const Icon(Icons.add, size: 22),
                  color: theme.colorScheme.primary,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// "288 kcal" with the figure emphasised.
class _Kcal extends StatelessWidget {
  const _Kcal(this.kcal, {required this.size, required this.dimmed});

  final int kcal;
  final double size;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Text.rich(
      TextSpan(
        text: '$kcal',
        // titleLarge is the theme's real bold; other roles would fake it.
        style: theme.textTheme.titleLarge?.copyWith(
          fontSize: size,
          letterSpacing: 0,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: dimmed ? scheme.onSurfaceVariant : scheme.onSurface,
        ),
        children: [
          TextSpan(
            text: ' kcal',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }
}

/// A logged food. Tapping it opens the meal, where it can be changed.
class _FoodRow extends StatelessWidget {
  const _FoodRow({
    required this.entry,
    required this.highlighted,
    required this.dimmed,
    required this.onTap,
  });

  final NutritionEntry entry;
  final bool highlighted;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final kcal = _Kcal(entry.kcal.round(), size: 15, dimmed: dimmed);
    // Enlarged text needs the whole row for the food's name, so the calories
    // move below it (KAN-40).
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Row(
        children: [
          _FoodTile(
            imageUrl: entry.foodItem.imageUrl?.trim(),
            highlighted: highlighted,
            dimmed: dimmed,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.foodItem.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                    letterSpacing: 0,
                    color: dimmed ? scheme.onSurfaceVariant : scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  describeAmount(entry.quantityG, entry.foodItem),
                  style: theme.textTheme.bodySmall?.copyWith(
                    height: 1.3,
                    letterSpacing: 0,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (stacked) kcal,
              ],
            ),
          ),
          if (!stacked) ...[const SizedBox(width: AppSpacing.md), kcal],
        ],
      ),
    );
  }
}

class _FoodTile extends StatelessWidget {
  const _FoodTile({
    required this.imageUrl,
    required this.highlighted,
    required this.dimmed,
  });

  final String? imageUrl;
  final bool highlighted;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final url = imageUrl;
    if (url != null && url.isNotEmpty) {
      return Opacity(
        opacity: dimmed ? 0.6 : 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: SizedBox.square(
            dimension: _tileSize,
            // FoodImage has the loading placeholder and retry, and decodes at
            // the tile's size, not the photo's (KAN-60).
            child: FoodImage(url: url, cacheWidth: _tileSize.toInt()),
          ),
        ),
      );
    }
    return Container(
      width: _tileSize,
      height: _tileSize,
      decoration: BoxDecoration(
        color: highlighted
            ? scheme.surfaceContainerHigh
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppPalette.of(context).guide),
      ),
      child: Icon(
        Icons.restaurant_menu,
        size: 18,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}

/// A way to fill an empty meal. Only its icon is outlined: a box around the
/// whole row would read as one more card.
class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    super.key,
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.accent,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  /// Set on the main action; the other shortcuts stay neutral.
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Row(
          children: [
            DashedOutline(
              color: accent ?? AppPalette.of(context).guideStrong,
              fill:
                  accent?.withValues(alpha: 0.12) ?? scheme.surfaceContainerLow,
              radius: AppRadius.sm,
              child: SizedBox.square(
                dimension: _tileSize,
                child: Icon(icon, size: 18, color: accent ?? scheme.onSurface),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: accent == null
                      ? FontWeight.w500
                      : FontWeight.w600,
                  letterSpacing: 0,
                  color: accent ?? scheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A row joined to the meal's trunk line.
class _Branch extends StatelessWidget {
  const _Branch({
    required this.isFirst,
    required this.isLast,
    required this.dashed,
    required this.child,
  });

  final bool isFirst;
  final bool isLast;
  final bool dashed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return CustomPaint(
      painter: _BranchPainter(
        isFirst: isFirst,
        isLast: isLast,
        dashed: dashed,
        color: dashed ? palette.guideStrong : palette.guide,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          _outdent + _treeIndent,
          6,
          _outdent,
          6,
        ),
        child: child,
      ),
    );
  }
}

class _BranchPainter extends CustomPainter {
  const _BranchPainter({
    required this.isFirst,
    required this.isLast,
    required this.dashed,
    required this.color,
  });

  final bool isFirst;
  final bool isLast;
  final bool dashed;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const x = _outdent + _trunkX;
    const reach = 12.0;
    const bend = Radius.circular(5);
    // The first row's trunk also covers the gap up to the badge.
    final top = isFirst ? -6.0 : 0.0;
    final middle = size.height / 2;
    final path = Path()..moveTo(x, top);
    if (isLast) {
      path
        ..lineTo(x, middle - bend.y)
        ..arcToPoint(Offset(x + bend.x, middle), radius: bend, clockwise: false)
        ..lineTo(x + reach, middle);
    } else {
      path
        ..lineTo(x, size.height)
        ..moveTo(x, middle)
        ..lineTo(x + reach, middle);
    }
    canvas.drawPath(
      dashed ? dashPath(path, dash: 4.5, gap: 3.5) : path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _BranchPainter oldDelegate) =>
      oldDelegate.isFirst != isFirst ||
      oldDelegate.isLast != isLast ||
      oldDelegate.dashed != dashed ||
      oldDelegate.color != color;
}
