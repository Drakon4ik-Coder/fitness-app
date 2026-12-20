import 'dart:ui' as ui;

import 'package:fitness_app/ui_components/pulse/brand_mark.dart';
import 'package:fitness_app/ui_system/app_palette.dart';
import 'package:fitness_app/ui_system/lumina_health_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Renders the mark at 64px, so pixels line up with mark.svg's viewBox, and
/// returns a reader for single pixels.
Future<Color Function(int x, int y)> _render(
  WidgetTester tester,
  AppPalette palette,
) async {
  final key = GlobalKey();
  await tester.pumpWidget(
    MaterialApp(
      // A fresh key per palette skips MaterialApp's animated theme change.
      key: ValueKey(palette.id),
      theme: LuminaHealthTheme.fromPalette(palette),
      home: Center(
        child: RepaintBoundary(key: key, child: const BrandMark(size: 64)),
      ),
    ),
  );
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final bytes = (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    image.dispose();
    return data!;
  }))!;
  return (int x, int y) {
    final i = (y * 64 + x) * 4;
    return Color.fromARGB(
      bytes.getUint8(i + 3),
      bytes.getUint8(i),
      bytes.getUint8(i + 1),
      bytes.getUint8(i + 2),
    );
  };
}

void main() {
  testWidgets('draws two beans that form an S, not a Z', (tester) async {
    final pixel = await _render(tester, AppPalettes.sardineTin);
    final primary = AppPalettes.sardineTin.scheme.primary;

    for (final (x, y) in [(32, 10), (21, 21), (43, 43), (32, 53)]) {
      expect(pixel(x, y), primary, reason: 'bean at $x,$y');
    }
    // Open on the right of the upper bean and the left of the lower one, with
    // a gap between the two in the middle.
    for (final (x, y) in [(43, 27), (20, 36), (32, 32), (2, 2)]) {
      expect(pixel(x, y).a, 0, reason: 'gap at $x,$y');
    }
  });

  testWidgets('follows the theme colour and glows only in neon', (
    tester,
  ) async {
    for (final palette in AppPalettes.all) {
      final pixel = await _render(tester, palette);
      expect(pixel(32, 10), palette.scheme.primary, reason: palette.name);
      expect(
        pixel(32, 32).a > 0,
        palette.glows,
        reason: '${palette.name}: glow in the gap between the beans',
      );
    }
  });
}
