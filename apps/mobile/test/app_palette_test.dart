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
        expect(_contrast(s.onPrimary, s.primary), greaterThanOrEqualTo(4.5));
        expect(
          _contrast(s.onSecondaryContainer, s.secondaryContainer),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(s.onErrorContainer, s.errorContainer),
          greaterThanOrEqualTo(4.5),
        );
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
