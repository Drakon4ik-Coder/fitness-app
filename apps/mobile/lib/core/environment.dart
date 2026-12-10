/// Play listing for the Update button. The app is not on Play yet — finalize
/// this URL (applicationId `uk.drakon4ik.symbio`) at Play launch.
const kPlayStoreUrl =
    'https://play.google.com/store/apps/details?id=uk.drakon4ik.symbio';

/// Where the forced-update dialog (KAN-100) sends this build, or null when a
/// staging build has no usable destination and must show instructions
/// instead.
///
/// Staging installs come from Firebase App Distribution, not Play, so they
/// use the baked-in invite link. That define comes from a repo variable and
/// ends up in `launchUrl`, so only an `https` URL with a host is accepted:
/// an `intent:`, `file:` or `javascript:` value must never be launchable.
Uri? resolveUpdateUrl({required String env, required String stagingUpdateUrl}) {
  if (env != 'staging') return Uri.parse(kPlayStoreUrl);
  final uri = Uri.tryParse(stagingUpdateUrl.trim());
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  return uri;
}

class EnvironmentConfig {
  static const String _env = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'local',
  );
  static const String _overrideBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: '',
  );
  static const String _offUserAgent = String.fromEnvironment(
    'OFF_USER_AGENT',
    defaultValue: 'FitnessApp/1.0',
  );
  static const String _offCountry = String.fromEnvironment(
    'OFF_COUNTRY',
    defaultValue: 'en:united-kingdom',
  );
  static const String _googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '',
  );
  static const String _sentryDsn = String.fromEnvironment(
    'SENTRY_DSN',
    defaultValue: '',
  );
  static const String _stagingUpdateUrl = String.fromEnvironment(
    'STAGING_UPDATE_URL',
    defaultValue: '',
  );

  static const Map<String, String> _baseUrls = {
    'local': 'http://localhost:8000',
    'staging': 'https://fitness-backend-2ux8.onrender.com',
    'prod': 'https://symbio.drakon4ik.uk',
  };

  static String get apiBaseUrl {
    if (_overrideBaseUrl.isNotEmpty) {
      return _overrideBaseUrl;
    }
    return _baseUrls[_env] ?? _baseUrls['local']!;
  }

  static String get environmentName => _env;

  static String get offUserAgent => _offUserAgent;

  static String get offCountry => _offCountry;

  static String get googleServerClientId => _googleServerClientId;

  static String get sentryDsn => _sentryDsn;

  static Uri? get updateUrl =>
      resolveUpdateUrl(env: _env, stagingUpdateUrl: _stagingUpdateUrl);
}
