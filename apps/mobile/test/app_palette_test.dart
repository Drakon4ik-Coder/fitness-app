import 'dart:math' as math;

import 'package:fitness_app/ui_system/app_palette.dart';
import 'package:fitness_app/ui_system/lumina_health_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG 2 contrast ratio, 1 (identical) to 21 (black on white).
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Distance between two colours as people see them (CIE76). Contrast only
/// compares brightness, which says nothing about orange against green.
double _difference(Color a, Color b) {
  List<double> lab(Color color) {
    double linear(double v) => v <= 0.04045
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    double curve(double t) =>
        t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
    final (r, g, b) = (linear(color.r), linear(color.g), linear(color.b));
    final x = curve((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.9505);
    final y = curve(0.2126 * r + 0.7152 * g + 0.0722 * b);
    final z = curve((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.089);
    return [116 * y - 16, 500 * (x - y), 200 * (y - z)];
  }

  final (p, q) = (lab(a), lab(b));
  return math.sqrt(
    [
      for (var i = 0; i < 3; i++) math.pow(p[i] - q[i], 2),
    ].fold(0, (s, d) => s + d),
  );
}

void main() {
  test('Sardine Tin is the default; unknown ids fall back to it', () {
    expect(AppPalettes.defaultPalette.name, 'Sardine Tin');
    expect(AppPalettes.byId(null), AppPalettes.sardineTin);
    expect(AppPalettes.byId('removed_theme'), AppPalettes.sardineTin);
    expect(AppPalettes.byId('neon'), AppPalettes.neon);
  });

  test('ids and names are unique', () {
    final all = AppPalettes.all;
    expect(all.map((p) => p.id).toSet(), hasLength(all.length));
    expect(all.map((p) => p.name).toSet(), hasLength(all.length));
  });

  for (final palette in AppPalettes.all) {
    group(palette.name, () {
      final s = palette.scheme;
      final surfaces = {
        'surface': s.surface,
        'containerLowest': s.surfaceContainerLowest,
        'containerLow': s.surfaceContainerLow,
        'container': s.surfaceContainer,
        'containerHigh': s.surfaceContainerHigh,
      };

      // WCAG AA: 4.5:1 for text.
      test('text is readable on every surface', () {
        final texts = {
          'onSurface': s.onSurface,
          'onSurfaceVariant': s.onSurfaceVariant,
          'primary': s.primary,
          'error': s.error,
          'warning': palette.warning,
        };
        for (final MapEntry(key: t, value: text) in texts.entries) {
          for (final MapEntry(key: b, value: bg) in surfaces.entries) {
            expect(
              _contrast(text, bg),
              greaterThanOrEqualTo(4.5),
              reason: '$t on $b',
            );
          }
        }
        // Input fields are filled with containerHighest.
        for (final text in [s.onSurface, s.onSurfaceVariant]) {
          expect(
            _contrast(text, s.surfaceContainerHighest),
            greaterThanOrEqualTo(4.5),
          );
        }
      });

      test('text is readable on filled elements', () {
        for (final (text, fill) in [
          (s.onPrimary, s.primary),
          (s.onSecondary, s.secondary),
          (s.onTertiary, s.tertiary),
          (s.onError, s.error),
        ]) {
          expect(_contrast(text, fill), greaterThanOrEqualTo(4.5));
        }
        expect(
          _contrast(s.onSecondaryContainer, s.secondaryContainer),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(s.onErrorContainer, s.errorContainer),
          greaterThanOrEqualTo(4.5),
        );
      });

      test('accent text and the search hint are readable', () {
        for (final accent in palette.focusAccents) {
          for (final bg in [s.surfaceContainerLow, s.surfaceContainerHigh]) {
            expect(
              _contrast(palette.accentText(accent), bg),
              greaterThanOrEqualTo(4.5),
              reason: '$accent on $bg',
            );
          }
        }
        final effects = LuminaHealthTheme.fromPalette(
          palette,
        ).extension<LuminaHealthEffects>()!;
        final field = Color.alphaBlend(
          s.onSurface.withValues(alpha: effects.glassOverlayOpacity),
          s.surface,
        );
        expect(_contrast(s.onSurfaceVariant, field), greaterThanOrEqualTo(4.5));
      });

      test('over goal looks different from the primary colour', () {
        expect(_difference(s.primary, palette.warning), greaterThan(25));
      });

      // WCAG AA: 3:1 for icons and graphics (bars, meal icons).
      test('accents stand out from the cards they sit on', () {
        final m = palette.meals;
        for (final accent in [
          ...palette.focusAccents,
          m.breakfast,
          m.lunch,
          m.dinner,
          m.snacks,
        ]) {
          for (final bg in [s.surfaceContainerLow, s.surfaceContainerHigh]) {
            expect(
              _contrast(accent, bg),
              greaterThanOrEqualTo(3),
              reason: '$accent',
            );
          }
        }
      });

      test('guide lines and dashes are visible', () {
        for (final line in [palette.guide, palette.guideStrong]) {
          for (final bg in [s.surface, s.surfaceContainerLow]) {
            expect(_contrast(line, bg), greaterThanOrEqualTo(3));
          }
        }
      });

      test('a selected meal is readable', () {
        final m = palette.meals;
        for (final (name, meal) in [
          ('breakfast', m.breakfast),
          ('lunch', m.lunch),
          ('dinner', m.dinner),
          ('snacks', m.snacks),
        ]) {
          // The badge is filled with the meal colour; the ring's centre label
          // is written in it.
          expect(
            _contrast(palette.onFill(meal), meal),
            greaterThanOrEqualTo(4.5),
            reason: 'text on the $name badge',
          );
          expect(
            _contrast(palette.accentText(meal), s.surfaceContainerLow),
            greaterThanOrEqualTo(4.5),
            reason: '$name label',
          );
        }
      });

      test('each meal and each focus slot has its own color', () {
        final m = palette.meals;
        expect({m.breakfast, m.lunch, m.dinner, m.snacks}, hasLength(4));
        expect(palette.focusAccents.toSet(), hasLength(4));
        expect({s.primary, s.error, palette.warning}, hasLength(3));
      });

      test('builds a theme of the matching brightness', () {
        final theme = LuminaHealthTheme.fromPalette(palette);
        expect(theme.brightness, s.brightness);
        expect(theme.extension<AppPalette>(), palette);
        // Dark icons on light themes and the other way round.
        expect(
          theme.appBarTheme.systemOverlayStyle!.statusBarIconBrightness,
          palette.isLight ? Brightness.dark : Brightness.light,
        );
      });
    });
  }

  test('only neon glows', () {
    for (final palette in AppPalettes.all) {
      final isNeon = palette == AppPalettes.neon;
      final effects = LuminaHealthTheme.fromPalette(
        palette,
      ).extension<LuminaHealthEffects>()!;
      expect(effects.glowHigh > 0, isNeon, reason: palette.name);
      expect(palette.ambientGlow(0.5).a > 0, isNeon, reason: palette.name);
    }
  });

  test('switching snaps to the new palette instead of blending', () {
    final from = AppPalettes.neon;
    final to = AppPalettes.bouchonMenu;
    expect(from.lerp(to, 0.4), from);
    expect(from.lerp(to, 0.6), to);
    expect(from.lerp(null, 1), from);
    expect(from.copyWith(), from);
  });
}
