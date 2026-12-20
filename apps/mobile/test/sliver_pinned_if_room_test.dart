import 'package:fitness_app/ui_components/dashed_path.dart';
import 'package:fitness_app/ui_components/sliver_pinned_if_room.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A 400-high view and a header asking for 160 below it: 240 is the tallest
  // header that may stay.
  for (final (height, pinned) in [(240.0, true), (241.0, false)]) {
    testWidgets('a header of $height ${pinned ? 'stays' : 'scrolls away'}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(300, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const header = Key('header');
      await tester.pumpWidget(
        MaterialApp(
          home: CustomScrollView(
            slivers: [
              SliverPinnedIfRoom(
                minRoom: 160,
                child: SizedBox(key: header, height: height),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 1000)),
            ],
          ),
        ),
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
      await tester.pumpAndSettle();
      final top = tester.getTopLeft(find.byKey(header)).dy;
      expect(top, pinned ? 0 : lessThan(-50));
    });
  }

  // 100 long: 12.5 steps of 8, so a pattern that isn't fitted ends in a cut
  // dash.
  test('dashes on a closed outline are all the same length', () {
    final outline = Path()..addRect(const Rect.fromLTWH(0, 0, 25, 25));
    final dashes = dashPath(outline, dash: 4.5, gap: 3.5).computeMetrics();
    final lengths = [for (final dash in dashes) dash.length];
    expect(lengths, hasLength(13));
    for (final length in lengths) {
      expect(length, closeTo(100 / 13 * 4.5 / 8, 0.01));
    }
    expect(() => dashPath(outline, dash: 0, gap: 0), throwsAssertionError);
  });
}
