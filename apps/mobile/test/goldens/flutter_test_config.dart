import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fitness_app/ui_system/lumina_health_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

/// Share of pixels allowed to differ before a golden fails (KAN-129).
///
/// The reference images are rendered on Linux, CI's platform, where 0.5%
/// absorbs anti-aliasing noise. That is ~6,600 of a 780x1688 render's pixels,
/// so it reliably catches layout breaks (overflow, clipped or moved sections,
/// a changed card) but not every small change: a recolored or nudged icon or
/// chip can fit under it. Other platforms rasterize text differently (Windows
/// measured ~1.3% off on the same screens), so local runs there allow 5%,
/// which only catches large breaks (a missing button can pass); CI stays
/// authoritative.
final double kGoldenTolerance = Platform.isLinux ? 0.005 : 0.05;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  // This config replaces test/flutter_test_config.dart for goldens, so it
  // repeats the release setting: bundled fonts only, never a download.
  GoogleFonts.config.allowRuntimeFetching = false;
  await _loadManifestFonts();
  await _loadThemeFonts();
  final current = goldenFileComparator;
  if (current is LocalFileComparator) {
    goldenFileComparator = TolerantGoldenFileComparator(
      current.basedir.resolve('golden_test.dart'),
      tolerance: kGoldenTolerance,
    );
  }
  await testMain();
}

/// Tests render every unloaded font family as placeholder boxes. Loading the
/// fonts the app bundles (Material icons via `uses-material-design`) makes
/// icons in the screenshots real glyphs. The theme's text fonts come from the
/// bundled google_fonts assets (KAN-123) and load on their own.
Future<void> _loadManifestFonts() async {
  final manifest =
      json.decode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final family in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(family['family'] as String);
    for (final font in (family['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

/// Registers every font the theme uses before the first test renders.
///
/// google_fonts loads a variant the first time a style asks for it, in the
/// background, and `pumpAndSettle` doesn't wait for asset I/O. On a slow
/// runner the first screenshot could then capture the fallback font and fail
/// at far more than the tolerance. Building the theme here starts every load,
/// and awaiting them outside any test's fake clock lets them finish. The
/// timeout turns a load that never finishes into a clear failure, not a hang.
Future<void> _loadThemeFonts() async {
  LuminaHealthTheme.dark();
  await GoogleFonts.pendingFonts().timeout(const Duration(seconds: 30));
}

/// [LocalFileComparator] that accepts up to [tolerance] differing pixels.
/// Failures still write the diff images under `failures/` next to the test,
/// which CI uploads as an artifact.
class TolerantGoldenFileComparator extends LocalFileComparator {
  TolerantGoldenFileComparator(super.testFile, {required this.tolerance});

  final double tolerance;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    try {
      if (result.passed || result.diffPercent <= tolerance) {
        if (!result.passed) {
          debugPrint(
            'Golden $golden within tolerance: '
            '${(result.diffPercent * 100).toStringAsFixed(3)}% differs.',
          );
        }
        return true;
      }
      throw FlutterError(await generateFailureOutput(result, golden, basedir));
    } finally {
      result.dispose();
    }
  }
}
