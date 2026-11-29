import 'dart:async';

import 'package:fitness_app/ui_system/lumina_health_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

/// Runs around every test file under test/ (Flutter uses the nearest
/// flutter_test_config.dart above each test; test/goldens/ has its own,
/// which must repeat this).
///
/// Release builds turn google_fonts' runtime download off in main()
/// (KAN-123), but tests never run main(). Tests mirror the release setting,
/// so no test can ever reach fonts.gstatic.com (tests make no network calls)
/// and fonts behave exactly as on devices.
///
/// The theme's fonts are then loaded once, up front, outside any test.
/// Loaded lazily instead, a font finishes loading in the background after
/// the test that first used it has ended, and the relayout Flutter schedules
/// for the new font lands on a disposed widget tree, which newer Flutter
/// reports as a failure ("An animation is still running even after the
/// widget tree was disposed"). Loading up front also turns a variant missing
/// from assets/google_fonts/ into a failure here instead of a silent fallback.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  LuminaHealthTheme.dark();
  await GoogleFonts.pendingFonts().timeout(const Duration(seconds: 30));
  await testMain();
}
