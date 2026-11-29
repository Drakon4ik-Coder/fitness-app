import 'dart:async';

import 'package:google_fonts/google_fonts.dart';

/// Runs around every test file under test/ (Flutter uses the nearest
/// flutter_test_config.dart above each test; test/goldens/ has its own,
/// which must repeat this).
///
/// Release builds turn google_fonts' runtime download off in main()
/// (KAN-123), but tests never run main(). Tests mirror the release setting,
/// so no test can ever reach fonts.gstatic.com (tests make no network calls)
/// and fonts behave exactly as on devices: bundled or fallback.
///
/// A missing variant only gets printed here ("allowRuntimeFetching is
/// false…"): google_fonts reports it from a load future that no test awaits,
/// and awaiting it after a widget test hangs (the load runs on the test's
/// fake clock). theme_fonts_test.dart is what fails when the theme asks for a
/// variant that isn't bundled.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  await testMain();
}
