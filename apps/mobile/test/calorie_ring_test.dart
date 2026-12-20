import 'dart:math' as math;

import 'package:fitness_app/features/nutrition/data/food_models.dart';
import 'package:fitness_app/features/nutrition/widgets/calorie_ring.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const turn = 2 * math.pi;

  double total(List<RingSlice> slices) =>
      slices.fold(0, (sum, slice) => sum + slice.sweep);

  test('sections are as long as their share of the goal, in order', () {
    final slices = ringSlices({
      MealType.breakfast: 500,
      MealType.lunch: 1000,
      MealType.dinner: 0,
    }, 500);

    expect(slices.map((slice) => slice.meal), [
      MealType.breakfast,
      MealType.lunch,
      null,
    ]);
    expect(slices[0].sweep, closeTo(turn / 4, 1e-9));
    expect(slices[1].start, closeTo(turn / 4, 1e-9));
    expect(slices[1].sweep, closeTo(turn / 2, 1e-9));
    expect(total(slices), closeTo(turn, 1e-9));
  });

  test('over goal the meals share the whole ring', () {
    final slices = ringSlices({
      MealType.breakfast: 1000,
      MealType.lunch: 3000,
    }, -2000);
    expect(slices.map((slice) => slice.meal), [
      MealType.breakfast,
      MealType.lunch,
    ]);
    expect(total(slices), closeTo(turn, 1e-9));
  });

  test('tiny parts stay big enough to see and tap', () {
    final slices = ringSlices({
      MealType.breakfast: 1,
      MealType.lunch: 2100,
      MealType.snacks: 60,
    }, 39);
    expect(total(slices), closeTo(turn, 1e-9));
    for (final slice in slices) {
      expect(slice.sweep, greaterThanOrEqualTo(10 * math.pi / 180 - 1e-9));
    }
  });

  test('an empty day is one open section, with or without a goal', () {
    for (final remaining in [2200, 0]) {
      expect(ringSlices({MealType.lunch: 0}, remaining), [
        (meal: null, start: 0.0, sweep: turn),
      ]);
    }
  });
}
