import 'package:google_sign_in/google_sign_in.dart';

import 'app_log.dart';
import 'auth_service.dart';
import 'environment.dart';

class GoogleAuthService {
  /// [signIn] is injectable for tests; the plugin's singleton otherwise.
  GoogleAuthService({GoogleSignIn? signIn})
    : _signIn = signIn ?? GoogleSignIn.instance;

  final GoogleSignIn _signIn;

  /// One initialization per [GoogleSignIn] instance, shared by every
  /// service. The plugin documents a second `initialize` call on the same
  /// instance as undefined behavior, and each `LoginPage` (a new one after
  /// every logout) builds its own service around the one plugin singleton.
  static final Expando<Future<void>> _initializations = Expando();

  Future<void> _ensureInitialized() {
    final started = _initializations[_signIn];
    if (started != null) return started;
    final init = _signIn.initialize(
      serverClientId: EnvironmentConfig.googleServerClientId,
    );
    _initializations[_signIn] = init;
    // A failed initialization isn't cached: the next sign-in attempt retries.
    // (The error itself still reaches whoever awaits [init].)
    init.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_initializations[_signIn], init)) {
          _initializations[_signIn] = null;
        }
      },
    );
    return init;
  }

  /// Show the native account picker.
  /// Returns a google id token or null if user dismisses
  Future<String?> signInAndGetToken() async {
    await _ensureInitialized();
    try {
      final account = await _signIn.authenticate(
        scopeHint: const ['email', 'profile'],
      );
      final idToken = account.authentication.idToken;
      if (idToken == null) {
        // Sign-in succeeded but no ID token came back
        throw AuthException(
          'Google sign-in did not return a token. Please try again.',
        );
      }
      return idToken;
    } on GoogleSignInException catch (e) {
      // User exited - not an error
      if (e.code == GoogleSignInExceptionCode.canceled) {
        return null;
      }
      rethrow;
    } catch (error, stackTrace) {
      logError('googleSignIn', error, stackTrace);
      rethrow;
    }
  }
}
