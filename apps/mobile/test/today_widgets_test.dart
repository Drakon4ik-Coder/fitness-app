import 'package:fitness_app/features/nutrition/data/nutrient_catalog.dart';
import 'package:fitness_app/features/nutrition/widgets/focus_nutrients_card.dart';
import 'package:fitness_app/features/nutrition/widgets/today_date_bar.dart';
import 'package:fitness_app/features/nutrition/widgets/today_meal_cards.dart';
import 'package:fitness_app/ui_system/lumina_health_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Direct tests for the widgets extracted from the today page (KAN-124). The
/// page-level flows stay covered by nutrition_today_test.dart; these pin each
/// widget's own contract.
Widget _host(Widget child) => MaterialApp(
  theme: LuminaHealthTheme.dark(),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

const _protein = NutrientSpec(
  key: 'protein',
  offKey: 'proteins',
  label: 'Protein',
  unit: 'g',
  group: NutrientGroup.macros,
  dailyTarget: 100,
);

const _fat = NutrientSpec(
  key: 'fat',
  offKey: 'fat',
  label: 'Fat',
  unit: 'g',
  group: NutrientGroup.macros,
  dailyTarget: 70,
);

const _saturatedFat = NutrientSpec(
  key: 'saturated-fat',
  offKey: 'saturated-fat',
  label: 'Saturated fat',
  unit: 'g',
  group: NutrientGroup.macros,
  dailyTarget: 20,
);

/// Pumps [card] on a 390x844 phone at [textScale].
Future<void> _pumpCardOnPhone(
  WidgetTester tester,
  Widget card, {
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 844),
        textScaler: TextScaler.linear(textScale),
      ),
      child: _host(Padding(padding: const EdgeInsets.all(16), child: card)),
    ),
  );
}

/// Top edge of every focus tile's progress bar, left to right.
List<double> _barTops(WidgetTester tester) => [
  for (final element in find.byType(LinearProgressIndicator).evaluate())
    tester.getRect(find.byWidget(element.widget)).top,
];

void main() {
  testWidgets('PendingSyncChip pluralizes its count', (tester) async {
    await tester.pumpWidget(_host(const PendingSyncChip(count: 1)));
    expect(find.text('1 change waiting to sync'), findsOneWidget);

    await tester.pumpWidget(_host(const PendingSyncChip(count: 3)));
    expect(find.text('3 changes waiting to sync'), findsOneWidget);
  });

  testWidgets('DailyLogsHeader shows the day entry count', (tester) async {
    await tester.pumpWidget(_host(const DailyLogsHeader(totalEntries: 4)));
    expect(find.text('4 entries'), findsOneWidget);
  });

  testWidgets('DailyLogsHeader pluralizes its count', (tester) async {
    await tester.pumpWidget(_host(const DailyLogsHeader(totalEntries: 1)));
    expect(find.text('1 entry'), findsOneWidget);

    await tester.pumpWidget(_host(const DailyLogsHeader(totalEntries: 2)));
    expect(find.text('2 entries'), findsOneWidget);

    await tester.pumpWidget(_host(const DailyLogsHeader(totalEntries: 0)));
    expect(find.text('0 entries'), findsOneWidget);
  });

  group('FocusNutrientsCard status line', () {
    Future<void> pumpTile(WidgetTester tester, FocusSummary summary) {
      return tester.pumpWidget(
        _host(FocusNutrientsCard(summaries: [summary], warnNutrients: {})),
      );
    }

    testWidgets('under goal reads as amount left', (tester) async {
      await pumpTile(tester, const FocusSummary(spec: _protein, amount: 60));
      expect(find.text('40g left'), findsOneWidget);
    });

    testWidgets('over goal shows the overshoot', (tester) async {
      await pumpTile(tester, const FocusSummary(spec: _protein, amount: 120));
      expect(find.textContaining('+20g'), findsOneWidget);
      expect(find.textContaining('left'), findsNothing);
    });

    testWidgets('an incomplete total is marked as an estimate, never over', (
      tester,
    ) async {
      await pumpTile(
        tester,
        const FocusSummary(spec: _protein, amount: 120, incomplete: true),
      );
      expect(find.text('incomplete'), findsOneWidget);
      expect(find.text('~120g'), findsOneWidget);
      expect(find.textContaining('+20g'), findsNothing);
    });

    testWidgets('no reported amount reads as no data', (tester) async {
      await pumpTile(tester, const FocusSummary(spec: _protein, amount: null));
      expect(find.text('no data'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
    });
  });

  group('FocusNutrientsCard layout', () {
    testWidgets('a long label stacks every tile so the bars stay level', (
      tester,
    ) async {
      // "SATURATED FAT" plus its value can't share a third of a phone's
      // width, while "FAT 31g" can. Deciding per tile left the saturated-fat
      // bar a line lower than its neighbours'.
      await _pumpCardOnPhone(
        tester,
        const FocusNutrientsCard(
          summaries: [
            FocusSummary(spec: _protein, amount: 60),
            FocusSummary(spec: _saturatedFat, amount: 12),
            FocusSummary(spec: _fat, amount: 31),
          ],
          warnNutrients: {},
        ),
      );

      final tops = _barTops(tester);
      expect(tops, hasLength(3));
      expect(tops.toSet(), hasLength(1));
      // Level bars alone would also pass if every tile stayed on one line and
      // shrank; check that each tile really stacked its value under its label.
      for (final (label, value) in [
        ('PROTEIN', '60g'),
        ('SATURATED FAT', '12g'),
        ('FAT', '31g'),
      ]) {
        final labelRect = tester.getRect(find.text(label));
        final valueRect = tester.getRect(find.text(value));
        expect(
          valueRect.top,
          greaterThanOrEqualTo(labelRect.bottom),
          reason: label,
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('label and value share a line when every tile fits', (
      tester,
    ) async {
      await _pumpCardOnPhone(
        tester,
        const FocusNutrientsCard(
          summaries: [FocusSummary(spec: _fat, amount: 31)],
          warnNutrients: {},
        ),
      );

      final label = tester.getRect(find.text('FAT'));
      final value = tester.getRect(find.text('31g'));
      expect(value.top, label.top);
      expect(value.left, greaterThan(label.right));
    });

    testWidgets('at 2x text every bar stays level too (KAN-40)', (
      tester,
    ) async {
      await _pumpCardOnPhone(
        tester,
        const FocusNutrientsCard(
          summaries: [
            FocusSummary(spec: _protein, amount: 60),
            FocusSummary(spec: _fat, amount: 31),
            FocusSummary(spec: _saturatedFat, amount: 12),
          ],
          warnNutrients: {},
        ),
        textScale: 2.0,
      );

      expect(_barTops(tester).toSet(), hasLength(1));
      expect(tester.takeException(), isNull);
    });
  });
}
