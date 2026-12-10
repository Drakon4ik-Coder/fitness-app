import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart' as url_launcher;

import 'app_log.dart';
import 'environment.dart';
import 'version_check_service.dart';

Future<String> _platformBuildNumber() async =>
    (await PackageInfo.fromPlatform()).buildNumber;

Uri? _configuredUpdateUrl() => EnvironmentConfig.updateUrl;

Future<bool> _openExternal(Uri url) => url_launcher.launchUrl(
  url,
  mode: url_launcher.LaunchMode.externalApplication,
);

/// Startup forced-update gate (KAN-100): renders [child] immediately and, if
/// the backend reports a `min_supported_build` above this install's
/// versionCode, overlays a blocking update dialog.
///
/// Fail-open by design — this is an offline-first app, so an unreachable
/// backend, a garbage payload or an unparsable build number must all start
/// the app normally. Only the definitive verdict "current build < minimum"
/// blocks; a user who is merely offline is never locked out.
class UpdateGate extends StatefulWidget {
  const UpdateGate({
    super.key,
    required this.child,
    this.versionService,
    Future<String> Function()? loadBuildNumber,
    Future<bool> Function(Uri url)? openUrl,
    Uri? Function()? resolveUpdateUrl,
  }) : loadBuildNumber = loadBuildNumber ?? _platformBuildNumber,
       openUrl = openUrl ?? _openExternal,
       resolveUpdateUrl = resolveUpdateUrl ?? _configuredUpdateUrl;

  final Widget child;

  /// Injected by tests; defaults to the real backend /health/ probe.
  final VersionCheckService? versionService;

  /// Resolves the installed versionCode (as reported by the platform); tests
  /// pass a fake to avoid the platform channel.
  final Future<String> Function() loadBuildNumber;

  /// Opens the update destination in the external browser/store; tests pass
  /// a fake to capture it.
  final Future<bool> Function(Uri url) openUrl;

  /// Where the Update button points (Play, or the staging Firebase invite);
  /// null means there is no safe destination, so the dialog shows install
  /// instructions instead of a button. Tests inject a fixed answer because
  /// the real one is baked in at compile time.
  final Uri? Function() resolveUpdateUrl;

  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> {
  late final VersionCheckService _versionService =
      widget.versionService ?? VersionCheckService();

  @override
  void initState() {
    super.initState();
    unawaited(_checkMinSupportedBuild());
  }

  Future<void> _checkMinSupportedBuild() async {
    int minBuild;
    try {
      minBuild = await _versionService.fetchMinSupportedBuild();
    } catch (error, stackTrace) {
      logError('Update gate: min build unavailable', error, stackTrace);
      return;
    }
    // 0 = gate disabled server-side; skip the platform-channel lookup too.
    if (minBuild <= 0) return;

    int? currentBuild;
    try {
      currentBuild = int.tryParse(await widget.loadBuildNumber());
    } catch (error, stackTrace) {
      logError('Update gate: build number unavailable', error, stackTrace);
      return;
    }
    if (currentBuild == null || currentBuild >= minBuild) return;
    if (!mounted) return;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _ForcedUpdateDialog(
          updateUrl: widget.resolveUpdateUrl(),
          openUrl: widget.openUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ForcedUpdateDialog extends StatelessWidget {
  const _ForcedUpdateDialog({required this.updateUrl, required this.openUrl});

  final Uri? updateUrl;
  final Future<bool> Function(Uri url) openUrl;

  @override
  Widget build(BuildContext context) {
    final updateUrl = this.updateUrl;
    // PopScope + the non-dismissible barrier make the dialog inescapable:
    // the gate only ever opens on a definitive too-old verdict, and the app
    // underneath may no longer speak the server's API.
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Update required'),
        // Without a URL there is nothing to tap, so the text has to carry the
        // instruction; the dialog stays blocking either way.
        content: Text(
          updateUrl != null
              ? 'This version of Symbio is no longer supported. Please update '
                    'to the latest version to continue.'
              : 'This version of Symbio is no longer supported. Open the '
                    'Firebase App Tester app or your latest invite email to '
                    'install the update.',
        ),
        // null rather than [] so AlertDialog drops the empty button bar.
        actions: updateUrl == null
            ? null
            : [
                FilledButton(
                  onPressed: () => openUrl(updateUrl),
                  child: const Text('Update'),
                ),
              ],
      ),
    );
  }
}
