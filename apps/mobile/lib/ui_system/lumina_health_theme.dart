import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_palette.dart';
import 'tokens.dart';

/// Raw values of the neon theme only. Feature code must not read these, since
/// they don't follow the selected theme: use the ColorScheme or AppPalette.of.
class LuminaHealthColors {
  static const Color background = Color(0xFF0E0E0E);
  static const Color error = Color(0xFFFF7351);
  // Amber warning, used for "over goal" states that are cautionary but not
  // errors (e.g. calories or fat past the daily target).
  static const Color warning = Color(0xFFFFB020);
  static const Color errorContainer = Color(0xFFB92902);
  static const Color onError = Color(0xFF450900);
  static const Color onErrorContainer = Color(0xFFFFD2C8);
  static const Color primary = Color(0xFF6BFF8F);
  static const Color primaryContainer = Color(0xFF0ABC56);
  static const Color onPrimary = Color(0xFF005F28);
  static const Color onPrimaryContainer = Color(0xFF002C0F);
  static const Color secondary = Color(0xFFC180FF);
  static const Color secondaryContainer = Color(0xFF6F00BE);
  static const Color onSecondary = Color(0xFF33005B);
  static const Color onSecondaryContainer = Color(0xFFE9CDFF);
  static const Color tertiary = Color(0xFFFF8439);
  static const Color tertiaryContainer = Color(0xFFF77113);
  // Fourth accent, completing the green/purple/orange set for surfaces that
  // color up to four data series (e.g. the today page's focus nutrients).
  static const Color quaternary = Color(0xFF4DD9E8);

  /// Accent per focus-nutrient slot, shared by every surface that renders the
  /// user's focus picks (today card, amount-sheet pills, add-meal summary) so
  /// slot N is always the same color everywhere.
  static const List<Color> focusAccents = [
    primary,
    secondary,
    tertiary,
    quaternary,
  ];

  /// Hairline border/divider on dark surfaces — the faint edge on cards,
  /// sheets, and the nav bar. One token so every hairline reads the same.
  static final Color hairline = Colors.white.withValues(alpha: 0.05);

  /// Stronger sibling of [hairline]: the edge that lifts an inset element
  /// (image thumbnails, wells) off its parent card (KAN-41).
  static final Color innerHighlight = Colors.white.withValues(alpha: 0.1);

  static const Color surface = Color(0xFF0E0E0E);
  static const Color surfaceBright = Color(0xFF2C2C2C);
  static const Color surfaceContainer = Color(0xFF1A1A1A);
  static const Color surfaceContainerHigh = Color(0xFF20201F);
  static const Color surfaceContainerHighest = Color(0xFF262626);
  static const Color surfaceContainerLow = Color(0xFF131313);
  static const Color surfaceContainerLowest = Color(0xFF000000);
  static const Color surfaceVariant = Color(0xFF262626);
  static const Color onSurface = Color(0xFFFFFFFF);
  static const Color onSurfaceVariant = Color(0xFFADAAAA);
  static const Color outline = Color(0xFF767575);
  static const Color outlineVariant = Color(0xFF484847);

  static final ColorScheme scheme =
      ColorScheme.fromSeed(
        seedColor: primary,
        brightness: Brightness.dark,
      ).copyWith(
        primary: primary,
        onPrimary: onPrimary,
        primaryContainer: primaryContainer,
        onPrimaryContainer: onPrimaryContainer,
        secondary: secondary,
        onSecondary: onSecondary,
        secondaryContainer: secondaryContainer,
        onSecondaryContainer: onSecondaryContainer,
        tertiary: tertiary,
        onTertiary: Color(0xFF471A00),
        tertiaryContainer: tertiaryContainer,
        onTertiaryContainer: Color(0xFF321000),
        error: error,
        onError: onError,
        errorContainer: errorContainer,
        onErrorContainer: onErrorContainer,
        surface: surface,
        onSurface: onSurface,
        onSurfaceVariant: onSurfaceVariant,
        outline: outline,
        outlineVariant: outlineVariant,
        surfaceTint: primary,
        surfaceContainerLowest: surfaceContainerLowest,
        surfaceContainerLow: surfaceContainerLow,
        surfaceContainer: surfaceContainer,
        surfaceContainerHigh: surfaceContainerHigh,
        surfaceContainerHighest: surfaceContainerHighest,
      );
}

@immutable
class LuminaHealthEffects extends ThemeExtension<LuminaHealthEffects> {
  const LuminaHealthEffects({
    required this.glowLow,
    required this.glowMedium,
    required this.glowHigh,
    required this.glassOverlayOpacity,
    required this.blurRadius,
    required this.ringTrackColor,
  });

  final double glowLow;
  final double glowMedium;
  final double glowHigh;
  final double glassOverlayOpacity;
  final double blurRadius;
  final Color ringTrackColor;

  static const LuminaHealthEffects fallback = LuminaHealthEffects(
    glowLow: 6,
    glowMedium: 12,
    glowHigh: 20,
    glassOverlayOpacity: 0.12,
    blurRadius: 16,
    ringTrackColor: LuminaHealthColors.surfaceContainerHigh,
  );

  @override
  LuminaHealthEffects copyWith({
    double? glowLow,
    double? glowMedium,
    double? glowHigh,
    double? glassOverlayOpacity,
    double? blurRadius,
    Color? ringTrackColor,
  }) {
    return LuminaHealthEffects(
      glowLow: glowLow ?? this.glowLow,
      glowMedium: glowMedium ?? this.glowMedium,
      glowHigh: glowHigh ?? this.glowHigh,
      glassOverlayOpacity: glassOverlayOpacity ?? this.glassOverlayOpacity,
      blurRadius: blurRadius ?? this.blurRadius,
      ringTrackColor: ringTrackColor ?? this.ringTrackColor,
    );
  }

  @override
  LuminaHealthEffects lerp(
    ThemeExtension<LuminaHealthEffects>? other,
    double t,
  ) {
    if (other is! LuminaHealthEffects) {
      return this;
    }
    return LuminaHealthEffects(
      glowLow: lerpDouble(glowLow, other.glowLow, t),
      glowMedium: lerpDouble(glowMedium, other.glowMedium, t),
      glowHigh: lerpDouble(glowHigh, other.glowHigh, t),
      glassOverlayOpacity: lerpDouble(
        glassOverlayOpacity,
        other.glassOverlayOpacity,
        t,
      ),
      blurRadius: lerpDouble(blurRadius, other.blurRadius, t),
      ringTrackColor:
          Color.lerp(ringTrackColor, other.ringTrackColor, t) ?? ringTrackColor,
    );
  }

  double lerpDouble(double a, double b, double t) {
    return a + (b - a) * t;
  }
}

class LuminaHealthTheme {
  /// The neon theme. Tests and the reference screenshots render in it; the
  /// app itself builds whichever palette ThemeController holds.
  static ThemeData dark() => fromPalette(AppPalettes.neon);

  static ThemeData fromPalette(AppPalette palette) {
    final scheme = palette.scheme;
    final effects = palette.glows
        ? LuminaHealthEffects.fallback
        : LuminaHealthEffects.fallback.copyWith(
            glowLow: 0,
            glowMedium: 0,
            glowHigh: 0,
            // Nothing to blur without glow, and a lighter fill keeps the
            // search hint readable on the light themes.
            blurRadius: 0,
            glassOverlayOpacity: 0.08,
            ringTrackColor: scheme.surfaceContainerHighest,
          );
    final double buttonElevation = palette.glows ? 8 : 0;

    final textTheme = _buildTextTheme(scheme);

    // The Design.md specifically requests: Input style with surface-container-highest and rounded-md corner
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      borderSide: const BorderSide(color: Colors.transparent),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: scheme.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: textTheme.titleLarge,
        systemOverlayStyle: systemOverlayFor(scheme),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: inputBorder.copyWith(
          borderSide: const BorderSide(color: Colors.transparent),
        ),
        errorBorder: inputBorder.copyWith(
          borderSide: BorderSide(color: scheme.error),
        ),
        focusedErrorBorder: inputBorder.copyWith(
          borderSide: BorderSide(color: scheme.error, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          elevation: buttonElevation,
          shadowColor: scheme.primary.withValues(alpha: 0.5),
          textStyle: textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          elevation: buttonElevation,
          shadowColor: scheme.primary.withValues(alpha: 0.5),
          textStyle: textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size.fromHeight(44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.4),
        thickness: 1,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerHigh,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card.topLeft.x),
          side: BorderSide.none, // "Lines are a failure of hierarchy"
        ),
      ),
      extensions: [effects, palette],
    );
  }

  /// System bar icons that stay readable on [scheme]. Set explicitly because
  /// AppBar guesses from its own background, and ours is transparent, which it
  /// reads as black: white icons on a light theme.
  static SystemUiOverlayStyle systemOverlayFor(ColorScheme scheme) {
    final icons = scheme.brightness == Brightness.light
        ? Brightness.dark
        : Brightness.light;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: icons,
      statusBarBrightness: scheme.brightness,
      systemNavigationBarColor: scheme.surfaceContainer,
      systemNavigationBarIconBrightness: icons,
    );
  }

  static LuminaHealthEffects effectsOf(BuildContext context) {
    return Theme.of(context).extension<LuminaHealthEffects>() ??
        LuminaHealthEffects.fallback;
  }

  /// Typography: Space Grotesk for display/headline/title (geometric, athletic,
  /// reads well at HUD numeric sizes) paired with Inter for body and the
  /// letter-spaced labels. Display and headline roles use tabular figures so
  /// live-updating numbers (kcal, macros) don't shift horizontally.
  static TextTheme _buildTextTheme(ColorScheme scheme) {
    final base = ThemeData(brightness: scheme.brightness).textTheme.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );
    final body = GoogleFonts.interTextTheme(base);
    const tabular = <FontFeature>[FontFeature.tabularFigures()];

    TextStyle numeric(TextStyle? style, FontWeight weight) {
      return GoogleFonts.spaceGrotesk(
        textStyle: style,
        fontWeight: weight,
        fontFeatures: tabular,
      );
    }

    TextStyle title(TextStyle? style, FontWeight weight) {
      return GoogleFonts.spaceGrotesk(textStyle: style, fontWeight: weight);
    }

    return body.copyWith(
      displayLarge: numeric(body.displayLarge, FontWeight.w800),
      displayMedium: numeric(body.displayMedium, FontWeight.w800),
      displaySmall: numeric(body.displaySmall, FontWeight.w700),
      headlineLarge: numeric(body.headlineLarge, FontWeight.w700),
      headlineMedium: numeric(body.headlineMedium, FontWeight.w700),
      headlineSmall: numeric(body.headlineSmall, FontWeight.w700),
      titleLarge: title(body.titleLarge, FontWeight.w700),
      titleMedium: title(body.titleMedium, FontWeight.w600),
      titleSmall: title(body.titleSmall, FontWeight.w600),
    );
  }
}
