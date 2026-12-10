import 'package:fitness_app/core/environment.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const invite = 'https://appdistribution.firebase.dev/i/abc123';

  Uri? staging(String value) =>
      resolveUpdateUrl(env: 'staging', stagingUpdateUrl: value);

  test('prod uses the Play listing, ignoring the staging define', () {
    expect(
      resolveUpdateUrl(env: 'prod', stagingUpdateUrl: invite),
      Uri.parse(kPlayStoreUrl),
    );
  });

  test('local uses the Play listing', () {
    expect(
      resolveUpdateUrl(env: 'local', stagingUpdateUrl: ''),
      Uri.parse(kPlayStoreUrl),
    );
  });

  test('staging with a valid https URL uses it', () {
    expect(staging(invite), Uri.parse(invite));
  });

  test('staging with an empty define has no destination', () {
    expect(staging(''), isNull);
  });

  test('staging rejects plain http', () {
    expect(staging('http://appdistribution.firebase.dev/i/abc123'), isNull);
  });

  test('staging rejects launchable non-web schemes', () {
    expect(staging('intent://scan/#Intent;scheme=zxing;package=x;end'), isNull);
    expect(staging('javascript:alert(1)'), isNull);
    expect(staging('file:///data/local/tmp/evil.apk'), isNull);
  });

  test('staging rejects https without a host', () {
    expect(staging('https:///path'), isNull);
    expect(staging('https:'), isNull);
  });

  test('staging garbage returns null instead of throwing', () {
    expect(staging('not a url'), isNull);
    expect(staging('::::'), isNull);
    expect(staging('https://[::1'), isNull);
  });
}
