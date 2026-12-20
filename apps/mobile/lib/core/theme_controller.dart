import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../ui_system/app_palette.dart';
import 'app_log.dart';

/// Persists the chosen theme's id on this device.
///
/// A theme isn't a secret: secure storage is used because the app already
/// ships it, and one string doesn't justify another dependency. The key is
/// separate from the auth tokens, so logout (AuthStorage.clear) keeps it and
/// the login screen stays in the user's theme.
class ThemeStore {
  ThemeStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(encryptedSharedPreferences: true),
          );

  static const _key = 'app_theme';

  final FlutterSecureStorage _storage;

  Future<String?> read() => _storage.read(key: _key);
  Future<void> write(String id) => _storage.write(key: _key, value: id);
}

/// The app's current theme. FitnessApp listens to it and rebuilds its
/// MaterialApp; the theme settings page writes to it.
class ThemeController extends ValueNotifier<AppPalette> {
  ThemeController({ThemeStore? store})
    : _store = store ?? ThemeStore(),
      super(AppPalettes.defaultPalette);

  final ThemeStore _store;
  bool _picked = false;
  Future<void> _saves = Future.value();

  /// Applies the stored choice. Never throws or hangs: main() waits for it
  /// before the first frame, and an unreadable value must not keep the app
  /// from starting, it just means the default theme.
  Future<void> load() async {
    try {
      final id = await _store.read().timeout(const Duration(seconds: 2));
      // A pick made while the read was in flight is newer than the stored id.
      if (!_picked) value = AppPalettes.byId(id);
    } catch (error, stackTrace) {
      logError('theme_load', error, stackTrace);
    }
  }

  /// Switches the app at once, then saves in the background: a failed save
  /// costs the choice on the next launch, not the switch itself.
  void select(AppPalette palette) {
    _picked = true;
    value = palette;
    // One save at a time, so that the last pick is also the last one written.
    _saves = _saves.then((_) => _save(palette.id));
  }

  Future<void> _save(String id) async {
    try {
      await _store.write(id);
    } catch (error, stackTrace) {
      logError('theme_save', error, stackTrace);
    }
  }
}
