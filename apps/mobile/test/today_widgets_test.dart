import 'package:fitness_app/features/nutrition/data/nutrient_catalog.dart';
import 'package:fitness_app/features/nutrition/widgets/focus_nutrient_rows.dart';
import 'package:fitness_app/features/nutrition/widgets/nutrient_breakdown_view.dart';
import 'package:fitness_app/features/nutrition/widgets/today_date_bar.dart';
import 'package:fitness_app/ui_system/app_palette.dart';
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

/// Pumps [rows] on a 390x844 phone at [textScale].
Future<void> _pumpOnPhone(
  WidgetTester tester,
  Widget rows, {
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
      child: _host(Padding(padding: const EdgeInsets.all(16), child: rows)),
    ),
  );
}

void main() {
  testWidgets('PendingSyncChip pluralizes its count', (tester) async {
    await tester.pumpWidget(_host(const PendingSyncChip(count: 1)));
    expect(find.text('1 change waiting to sync'), findsOneWidget);

    await tester.pumpWidget(_host(const PendingSyncChip(count: 3)));
    expect(find.text('3 changes waiting to sync'), findsOneWidget);
  });

  group('FocusNutrientRows', () {
    const everyLength = [
      FocusSummary(spec: _protein, amount: 60),
      FocusSummary(spec: _saturatedFat, amount: 12),
      FocusSummary(spec: _fat, amount: 31),
    ];

    Future<void> pumpRow(
      WidgetTester tester,
      FocusSummary summary, {
      Set<String> warn = const {},
    }) => tester.pumpWidget(
      _host(FocusNutrientRows(summaries: [summary], warnNutrients: warn)),
    );

    List<Rect> bars(WidgetTester tester) => [
      for (final element in find.byKey(const Key('goalBar')).evaluate())
        tester.getRect(find.byWidget(element.widget)),
    ];

    testWidgets('each state is spelled out for screen readers', (tester) async {
      final handle = tester.ensureSemantics();
      for (final (summary, warn, label) in [
        (
          const FocusSummary(spec: _protein, amount: 60),
          <String>{},
          'Protein, 60 of 100 g, 40 g left',
        ),
        (
          const FocusSummary(spec: _protein, amount: 120),
          <String>{},
          'Protein, 120 of 100 g, goal reached',
        ),
        (
          const FocusSummary(spec: _fat, amount: 82),
          {'fat'},
          'Fat, 82 of 70 g, 12 g over goal',
        ),
        (
          const FocusSummary(spec: _protein, amount: null),
          <String>{},
          'Protein, no data',
        ),
        (
          const FocusSummary(spec: _protein, amount: 120, incomplete: true),
          <String>{},
          'Protein, 120 of 100 g, incomplete, some foods did not report it',
        ),
      ]) {
        await pumpRow(tester, summary, warn: warn);
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      }
      handle.dispose();
    });

    testWidgets('an incomplete total is marked as an estimate, never reached', (
      tester,
    ) async {
      await pumpRow(
        tester,
        const FocusSummary(spec: _protein, amount: 120, incomplete: true),
      );
      expect(find.text('~120 / 100 g'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsNothing);
    });

    testWidgets('going over recolours the bar; the rest is opt-in', (
      tester,
    ) async {
      Future<void> expectBar(
        FocusSummary summary,
        Color Function(AppPalette) color, {
        Set<String> warn = const {},
        required int warnings,
      }) async {
        await pumpRow(tester, summary, warn: warn);
        final bar = find.byKey(const Key('goalBar'));
        expect(
          bar,
          paints
            ..rect()
            ..rect(color: color(AppPalette.of(tester.element(bar)))),
        );
        expect(
          find.byIcon(Icons.warning_amber_rounded),
          findsNWidgets(warnings),
        );
      }

      const fatOver = FocusSummary(spec: _fat, amount: 82);
      await expectBar(fatOver, (p) => p.warning, warnings: 0);
      await expectBar(fatOver, (p) => p.warning, warn: {'fat'}, warnings: 1);
      await expectBar(
        const FocusSummary(spec: _fat, amount: 70),
        (p) => p.scheme.onSurfaceVariant,
        warnings: 0,
      );
      // 70.4 shows as "70 / 70 g", which must not look over goal.
      await expectBar(
        const FocusSummary(spec: _fat, amount: 70.4),
        (p) => p.scheme.onSurfaceVariant,
        warn: {'fat'},
        warnings: 0,
      );
      // The full nutrients page follows the same rule.
      expect(shownOverGoal(_fat, 70.4, {'fat'}), isNull);
      expect(shownOverGoal(_fat, 70.6, {'fat'}), OverGoalTreatment.warn);
      expect(shownOverGoal(_protein, 100.2, {}), OverGoalTreatment.celebrate);
      // Reaching a protein target is a win, not an overrun.
      await expectBar(
        const FocusSummary(spec: _protein, amount: 120),
        (p) => p.scheme.onSurfaceVariant,
        warnings: 0,
      );
    });

    testWidgets('all bars share one goal line, whatever the names', (
      tester,
    ) async {
      await _pumpOnPhone(
        tester,
        const FocusNutrientRows(summaries: everyLength, warnNutrients: {}),
      );
      expect(bars(tester), hasLength(3));
      expect(bars(tester).map((bar) => (bar.left, bar.right)).toSet(), [
        (bars(tester).first.left, bars(tester).first.right),
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('bars drop below the text when it is enlarged (KAN-40)', (
      tester,
    ) async {
      await _pumpOnPhone(
        tester,
        const FocusNutrientRows(summaries: everyLength, warnNutrients: {}),
        textScale: 2.0,
      );
      final all = bars(tester);
      expect(all.map((bar) => bar.width).toSet(), {358.0});
      expect(
        all.first.top,
        greaterThanOrEqualTo(tester.getRect(find.text('Protein')).bottom),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
