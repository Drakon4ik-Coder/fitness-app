import 'package:flutter/material.dart';

import '../../../ui_system/app_palette.dart';
import '../../../ui_system/tokens.dart';
import '../data/food_models.dart';
import 'calorie_ring.dart';
import 'today_meals.dart' show MealSummary;

// Today page: calorie ring and the figures in its centre (KAN-124: extracted
// from nutrition_today_page.dart).

/// The calorie ring with the day's headline inside it: what is left (or over),
/// the goal, and the add-food button. Selecting a meal swaps the headline for
/// that meal's calories.
class TodayHeroSection extends StatelessWidget {
  const TodayHeroSection({
    super.key,
    required this.slices,
    required this.eatenKcal,
    required this.goalKcal,
    required this.selectedMeal,
    required this.onMealTap,
    required this.onAddFood,
  });

  final List<RingSlice> slices;
  final int eatenKcal;
  final int goalKcal;

  /// The highlighted meal, or null when none is.
  final MealSummary? selectedMeal;
  final ValueChanged<MealType> onMealTap;
  final VoidCallback onAddFood;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SizedBox.square(
        dimension: CalorieRing.size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CalorieRing(
              slices: slices,
              selectedMeal: selectedMeal?.mealType,
              onMealTap: onMealTap,
            ),
            // The ring can't grow with the text, so the text in it stops
            // growing where it would touch the ring (KAN-40).
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.2,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _CentreFigures(
                    eatenKcal: eatenKcal,
                    goalKcal: goalKcal,
                    selectedMeal: selectedMeal,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  _AddFoodButton(
                    mealName: selectedMeal?.name,
                    onPressed: onAddFood,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CentreFigures extends StatelessWidget {
  const _CentreFigures({
    required this.eatenKcal,
    required this.goalKcal,
    required this.selectedMeal,
  });

  final int eatenKcal;
  final int goalKcal;
  final MealSummary? selectedMeal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final meal = selectedMeal;
    final remaining = goalKcal - eatenKcal;
    final over = remaining < 0;
    final warning = meal == null && over
        ? AppPalette.of(context).warning
        : null;
    final percent = goalKcal > 0
        ? (eatenKcal / goalKcal * 100).round().clamp(0, 100)
        : 0;

    // One announcement ("1479 kilocalories left"), not the fragments the
    // visuals use (KAN-54).
    return Semantics(
      label: meal != null
          ? '${meal.name}, ${meal.totalKcal} kilocalories'
          : '${remaining.abs()} kilocalories ${over ? 'over goal' : 'left'}',
      // The day's share would be read as the selected meal's.
      value: meal == null
          ? '$percent percent of $goalKcal kilocalorie goal used'
          : null,
      liveRegion: meal != null,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CentreLine(
            height: 44,
            maxWidth: 150,
            child: Text(
              meal != null
                  ? '${meal.totalKcal}'
                  : '${over ? '+' : ''}${remaining.abs()}',
              style: theme.textTheme.displaySmall?.copyWith(
                fontSize: 44,
                height: 1,
                letterSpacing: -1.3,
                color: warning ?? scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 2),
          _CentreLine(
            height: 20,
            maxWidth: 170,
            child: Text(
              meal != null
                  ? 'kcal · ${meal.name}'
                  : over
                  ? 'kcal over goal'
                  : 'kcal left',
              style: theme.textTheme.labelLarge?.copyWith(
                fontSize: 13,
                height: 20 / 13,
                letterSpacing: 0,
                color:
                    warning ??
                    (meal == null
                        ? scheme.onSurfaceVariant
                        : AppPalette.of(context).accentText(meal.color)),
              ),
            ),
          ),
          const SizedBox(height: 2),
          _CentreLine(height: 18, maxWidth: 180, child: _GoalText(goalKcal)),
        ],
      ),
    );
  }
}

class _GoalText extends StatelessWidget {
  const _GoalText(this.goalKcal);

  final int goalKcal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Text.rich(
      TextSpan(
        text: 'Goal ',
        children: [
          TextSpan(
            text: '$goalKcal',
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: 12,
              letterSpacing: 0,
              color: scheme.onSurface,
            ),
          ),
          const TextSpan(text: ' kcal'),
        ],
      ),
      style: theme.textTheme.bodySmall?.copyWith(
        height: 1.5,
        letterSpacing: 0,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}

/// A single line [height] tall that shrinks to [maxWidth]. The fixed height is
/// what keeps the button underneath still when a meal is selected.
class _CentreLine extends StatelessWidget {
  const _CentreLine({
    required this.height,
    required this.maxWidth,
    required this.child,
  });

  final double height;
  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: maxWidth),
    child: SizedBox(
      height: MediaQuery.textScalerOf(context).scale(height),
      child: FittedBox(fit: BoxFit.scaleDown, child: child),
    ),
  );
}

/// The app's primary action.
class _AddFoodButton extends StatelessWidget {
  const _AddFoodButton({required this.mealName, required this.onPressed});

  /// Meal the food goes to, when one is selected. Only screen readers need it
  /// spelled out: the line above the button already shows the meal.
  final String? mealName;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 136),
      child: FilledButton.icon(
        key: const Key('addFood'),
        onPressed: onPressed,
        icon: const Icon(Icons.add, size: 18),
        label: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            'Add food',
            semanticsLabel: mealName == null ? null : 'Add food to $mealName',
          ),
        ),
        style: FilledButton.styleFrom(
          minimumSize: const Size(118, 48),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
        ),
      ),
    );
  }
}
