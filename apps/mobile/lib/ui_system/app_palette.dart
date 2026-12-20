import 'package:flutter/material.dart';

import 'lumina_health_theme.dart';

/// Accent per meal slot. Named fields, not a list, so a palette can't assign
/// them in the wrong order.
typedef MealAccents = ({
  Color breakfast,
  Color lunch,
  Color dinner,
  Color snacks,
});

/// One selectable colour theme: the Material [scheme] plus the Symbio roles
/// Material has no slot for (warning, hairlines, meal and focus accents).
///
/// It travels inside [ThemeData] as an extension, so a widget that reads
/// `AppPalette.of(context)` recolours the moment the user switches theme.
/// Feature code must not name a palette or a raw colour: ask for the role.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.id,
    required this.name,
    required this.scheme,
    required this.warning,
    required this.hairline,
    required this.innerHighlight,
    required this.focusAccents,
    required this.meals,
    this.glows = false,
  });

  /// Stored on the device as the user's choice. Never rename one that shipped:
  /// an unknown id falls back to the default theme.
  final String id;
  final String name;
  final ColorScheme scheme;

  /// "Over goal" states: cautionary, not errors. Must stay distinguishable
  /// from the scheme's primary, which is used next to it on the same page.
  final Color warning;

  /// The faint edge on cards, sheets and the nav bar.
  final Color hairline;

  /// Stronger sibling of [hairline]: lifts an inset element (image
  /// thumbnails, wells) off its parent card.
  final Color innerHighlight;

  /// Accent per focus-nutrient slot, shared by every surface that renders the
  /// user's focus picks so slot N is always the same colour everywhere.
  final List<Color> focusAccents;
  final MealAccents meals;

  /// Whether the theme uses neon glow (ring bloom, coloured shadows, tinted
  /// backdrops). Only [AppPalettes.neon] does; the others are flat.
  final bool glows;

  bool get isLight => scheme.brightness == Brightness.light;

  /// Lines that carry information, such as the connectors in the meal list.
  /// Unlike [hairline] these must be seen, so they keep 3:1 on the page and on
  /// panels.
  Color get guide => _guide(0.31);

  /// Stronger [guide] for dashed outlines, which lose weight to their gaps.
  Color get guideStrong => _guide(0.52);

  // The light themes' outlines are fainter, so the mix starts at the design's
  // value and only goes as far towards the text colour as it has to.
  Color _guide(double mix) => _mixUntil(
    scheme.outline,
    scheme.onSurfaceVariant,
    from: mix,
    ratio: 3,
    on: [scheme.surface, scheme.surfaceContainerLow],
  );

  /// [accent] made readable as text on panels and cards, changed no more than
  /// needed.
  Color accentText(Color accent) => _mixUntil(
    accent,
    scheme.onSurface,
    from: 0,
    ratio: 4.5,
    on: [scheme.surfaceContainerLow, scheme.surfaceContainerHigh],
  );

  /// Text colour for something filled with [fill]. The theme's own colours
  /// come first; mid-tone fills need black or white, one of which always
  /// clears 4.5:1.
  Color onFill(Color fill) => [
    scheme.surface,
    scheme.onSurface,
    Colors.black,
    Colors.white,
  ].firstWhere((color) => _contrast(color, fill) >= 4.5);

  static Color _mixUntil(
    Color a,
    Color b, {
    required double from,
    required double ratio,
    required List<Color> on,
  }) {
    for (var t = from; t < 1; t += 0.04) {
      final color = Color.lerp(a, b, t)!;
      if (on.every((bg) => _contrast(color, bg) >= ratio)) return color;
    }
    return b;
  }

  /// WCAG contrast ratio.
  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance() + 0.05;
    final lb = b.computeLuminance() + 0.05;
    return la > lb ? la / lb : lb / la;
  }

  /// Backdrop tint of the primary colour, invisible in flat themes.
  Color ambientGlow(double opacity) =>
      scheme.primary.withValues(alpha: glows ? opacity : 0);

  /// Falls back to neon, like [LuminaHealthTheme.effectsOf], so a widget
  /// pumped without the app theme still renders.
  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ?? AppPalettes.neon;

  @override
  AppPalette copyWith() => this;

  // A palette is picked whole, so it snaps halfway instead of blending into
  // in-between colours whose contrast nobody checked.
  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) =>
      other is AppPalette && t >= 0.5 ? other : this;
}

/// Every theme the user can pick. test/app_palette_test.dart checks the
/// contrast of each one, so a new entry in [all] is covered automatically.
abstract final class AppPalettes {
  static final AppPalette sardineTin = _flat(
    id: 'sardine_tin',
    name: 'Sardine Tin',
    brightness: Brightness.dark,
    background: const Color(0xFF0D1613),
    surface: const Color(0xFF14211C),
    surfaceHigh: const Color(0xFF1D2F28),
    track: const Color(0xFF263B33),
    line: const Color(0xFF23372F),
    lineStrong: const Color(0xFF3E594F),
    text: const Color(0xFFECEFE8),
    textMuted: const Color(0xFF98ACA3),
    primary: const Color(0xFFF07548),
    onPrimary: const Color(0xFF16100D),
    warning: const Color(0xFFF5C542),
    // Pinker than the other themes' error: the usual coral is this primary.
    error: const Color(0xFFFF7A8A),
    meals: (
      breakfast: const Color(0xFFDDD8C4),
      lunch: const Color(0xFFA6AD54),
      dinner: const Color(0xFFF07548),
      snacks: const Color(0xFF7FA9B5),
    ),
    focusAccents: const [
      Color(0xFFF07548),
      Color(0xFFDDD8C4),
      Color(0xFFA6AD54),
      Color(0xFF7FA9B5),
    ],
  );

  static final AppPalette amaroLabel = _flat(
    id: 'amaro_label',
    name: 'Amaro Label',
    brightness: Brightness.dark,
    background: const Color(0xFF23110F),
    surface: const Color(0xFF301916),
    surfaceHigh: const Color(0xFF3F2420),
    track: const Color(0xFF4A2C27),
    line: const Color(0xFF452823),
    lineStrong: const Color(0xFF7A5148),
    text: const Color(0xFFF3E6DC),
    textMuted: const Color(0xFFC4A599),
    primary: const Color(0xFFA9CBD6),
    onPrimary: const Color(0xFF1B2A30),
    warning: const Color(0xFFF59A45),
    error: const Color(0xFFFF8F80),
    meals: (
      breakfast: const Color(0xFFD9A441),
      lunch: const Color(0xFFA9CBD6),
      dinner: const Color(0xFFE3C9B4),
      snacks: const Color(0xFFD2654A),
    ),
    focusAccents: const [
      Color(0xFF7FA3B5),
      Color(0xFFD9A441),
      Color(0xFFE3C9B4),
      Color(0xFFD2654A),
    ],
  );

  static final AppPalette seedDrawer = _flat(
    id: 'seed_drawer',
    name: 'Seed Drawer',
    brightness: Brightness.dark,
    background: const Color(0xFF14231B),
    surface: const Color(0xFF1C2F24),
    surfaceHigh: const Color(0xFF273D30),
    track: const Color(0xFF30483A),
    line: const Color(0xFF2B4335),
    lineStrong: const Color(0xFF557561),
    text: const Color(0xFFF1EFD9),
    textMuted: const Color(0xFFA9B99F),
    primary: const Color(0xFFE8C65A),
    onPrimary: const Color(0xFF26210A),
    warning: const Color(0xFFF5944D),
    error: const Color(0xFFFF8A7A),
    meals: (
      breakfast: const Color(0xFFE58E9B),
      lunch: const Color(0xFFE8C65A),
      dinner: const Color(0xFFB9C7B0),
      snacks: const Color(0xFF8FB573),
    ),
    focusAccents: const [
      Color(0xFFB9C7B0),
      Color(0xFFE8C65A),
      Color(0xFFE58E9B),
      Color(0xFF8FB573),
    ],
  );

  static final AppPalette ribbonBox = _flat(
    id: 'ribbon_box',
    name: 'Ribbon Box',
    brightness: Brightness.dark,
    background: const Color(0xFF16110F),
    surface: const Color(0xFF211A17),
    surfaceHigh: const Color(0xFF2E2420),
    track: const Color(0xFF382C27),
    line: const Color(0xFF362A25),
    lineStrong: const Color(0xFF5E4C45),
    text: const Color(0xFFF4ECE6),
    textMuted: const Color(0xFFB5A39A),
    primary: const Color(0xFF7EC0E6),
    onPrimary: const Color(0xFF15100E),
    warning: const Color(0xFFF2914A),
    error: const Color(0xFFFF8070),
    meals: (
      breakfast: const Color(0xFFE6B84A),
      lunch: const Color(0xFF538DB3),
      dinner: const Color(0xFFCE8376),
      snacks: const Color(0xFFDBC6B4),
    ),
    focusAccents: const [
      Color(0xFF7EC0E6),
      Color(0xFFE6B84A),
      Color(0xFFCE8376),
      Color(0xFFDBC6B4),
    ],
  );

  static final AppPalette figsOnTile = _flat(
    id: 'figs_on_tile',
    name: 'Figs on Tile',
    brightness: Brightness.light,
    background: const Color(0xFFD3DFD8),
    surface: const Color(0xFFE6EEE8),
    surfaceHigh: const Color(0xFFD8E3DB),
    track: const Color(0xFFC3D1C8),
    line: const Color(0xFFC2D0C7),
    lineStrong: const Color(0xFF93A99C),
    text: const Color(0xFF23161F),
    textMuted: const Color(0xFF55484F),
    primary: const Color(0xFF5E2346),
    onPrimary: const Color(0xFFF6E9EE),
    warning: const Color(0xFF8F4300),
    error: const Color(0xFFA81E1E),
    meals: (
      breakfast: const Color(0xFFB8482A),
      lunch: const Color(0xFF5E2346),
      dinner: const Color(0xFF8A6414),
      snacks: const Color(0xFF4F7168),
    ),
    focusAccents: const [
      Color(0xFF5E2346),
      Color(0xFF8A6414),
      Color(0xFFB8482A),
      Color(0xFF4F7168),
    ],
  );

  static final AppPalette bouchonMenu = _flat(
    id: 'bouchon_menu',
    name: 'Bouchon Menu',
    brightness: Brightness.light,
    background: const Color(0xFFE0E0E5),
    surface: const Color(0xFFEFEFF2),
    surfaceHigh: const Color(0xFFE4E4E9),
    track: const Color(0xFFD4D3DA),
    line: const Color(0xFFCECDD5),
    lineStrong: const Color(0xFFABA8B3),
    text: const Color(0xFF1F181D),
    textMuted: const Color(0xFF5E545C),
    primary: const Color(0xFF82183A),
    onPrimary: const Color(0xFFFAF9FC),
    warning: const Color(0xFF964000),
    error: const Color(0xFFB3201A),
    meals: (
      breakfast: const Color(0xFF9C5A12),
      lunch: const Color(0xFFA63356),
      dinner: const Color(0xFF4C6E28),
      snacks: const Color(0xFF4A6278),
    ),
    focusAccents: const [
      Color(0xFF82183A),
      Color(0xFF9C5A12),
      Color(0xFF4C6E28),
      Color(0xFF4A6278),
    ],
  );

  /// The original black-and-neon look, unchanged.
  static final AppPalette neon = AppPalette(
    id: 'neon',
    name: 'Neon',
    scheme: LuminaHealthColors.scheme,
    warning: LuminaHealthColors.warning,
    hairline: LuminaHealthColors.hairline,
    innerHighlight: LuminaHealthColors.innerHighlight,
    focusAccents: LuminaHealthColors.focusAccents,
    meals: (
      breakfast: LuminaHealthColors.tertiary,
      lunch: LuminaHealthColors.primary,
      dinner: LuminaHealthColors.secondary,
      snacks: LuminaHealthColors.quaternary,
    ),
    glows: true,
  );

  static final AppPalette defaultPalette = sardineTin;

  /// In picker order: the default first, then dark, light, and the original.
  static final List<AppPalette> all = List.unmodifiable([
    sardineTin,
    amaroLabel,
    seedDrawer,
    ribbonBox,
    figsOnTile,
    bouchonMenu,
    neon,
  ]);

  /// The palette stored as [id], or the default for null and unknown ids (a
  /// theme removed in a later version, or a corrupted value).
  static AppPalette byId(String? id) =>
      all.firstWhere((p) => p.id == id, orElse: () => defaultPalette);

  /// Builds a flat palette from its design tokens. Material roles the design
  /// doesn't name (containers, inverse) are mixed from those tokens, so every
  /// stock widget stays on-palette instead of showing seed-generated colours.
  static AppPalette _flat({
    required String id,
    required String name,
    required Brightness brightness,
    required Color background,
    required Color surface,
    required Color surfaceHigh,
    required Color track,
    required Color line,
    required Color lineStrong,
    required Color text,
    required Color textMuted,
    required Color primary,
    required Color onPrimary,
    required Color warning,
    required Color error,
    required MealAccents meals,
    required List<Color> focusAccents,
  }) {
    Color tint(Color color) =>
        Color.alphaBlend(color.withValues(alpha: 0.22), surfaceHigh);
    final light = brightness == Brightness.light;
    final onAccent = light ? onPrimary : background;
    return AppPalette(
      id: id,
      name: name,
      warning: warning,
      hairline: text.withValues(alpha: light ? 0.12 : 0.08),
      innerHighlight: text.withValues(alpha: light ? 0.18 : 0.14),
      focusAccents: focusAccents,
      meals: meals,
      scheme: ColorScheme.fromSeed(seedColor: primary, brightness: brightness)
          .copyWith(
            primary: primary,
            onPrimary: onPrimary,
            primaryContainer: tint(primary),
            onPrimaryContainer: text,
            secondary: focusAccents[1],
            onSecondary: onAccent,
            secondaryContainer: tint(primary),
            onSecondaryContainer: text,
            tertiary: focusAccents[2],
            onTertiary: light ? Colors.white : background,
            tertiaryContainer: tint(focusAccents[2]),
            onTertiaryContainer: text,
            error: error,
            onError: onAccent,
            errorContainer: tint(error),
            onErrorContainer: text,
            surface: background,
            onSurface: text,
            onSurfaceVariant: textMuted,
            outline: lineStrong,
            outlineVariant: line,
            surfaceTint: primary,
            surfaceBright: track,
            surfaceDim: background,
            surfaceContainerLowest: background,
            surfaceContainerLow: surface,
            surfaceContainer: surface,
            surfaceContainerHigh: surfaceHigh,
            surfaceContainerHighest: track,
            inverseSurface: text,
            onInverseSurface: background,
          ),
    );
  }
}
