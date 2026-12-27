import 'dart:convert';
import 'dart:io';

/// Whether this build tells people about newer APKs. Store builds (Google Play,
/// F-Droid) must turn it off with `--dart-define=ALLOW_APK_UPDATES=false`:
/// their store delivers updates, and its APK may be signed with another key.
const bool kAllowApkUpdates = bool.fromEnvironment(
  'ALLOW_APK_UPDATES',
  defaultValue: true,
);

/// A published APK release.
class ApkRelease {
  const ApkRelease(this.version);

  final String version;

  int get code => apkVersionCode(version);
  String get url => apkReleaseUrl(version);
}

/// A comparable number for an `X.Y.Z` version, or -1 if it isn't one.
/// Independent of the Android versionCode, which GitHub releases don't state.
int apkVersionCode(String version) {
  final match = RegExp(
    r'^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$',
  ).firstMatch(version);
  if (match == null) return -1;
  return int.parse(match[1]!) * 1000000 +
      int.parse(match[2]!) * 1000 +
      int.parse(match[3]!);
}

String apkReleaseUrl(String version) =>
    'https://github.com/open-bitcoin-tracker/obt-stacks/releases/download/'
    'v$version/OBT-Stacks-v$version.apk';

/// Reads GitHub's "latest release" response. Returns null for anything that
/// isn't a published release with its APK attached, such as a captive portal's
/// page, so callers can keep what they already knew.
ApkRelease? parseLatestRelease(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map || json['draft'] == true || json['prerelease'] == true) {
      return null;
    }
    final tag = json['tag_name'];
    if (tag is! String || !tag.startsWith('v')) return null;
    final version = tag.substring(1);
    if (apkVersionCode(version) <= 0) return null;
    // Only the project's own APK is offered.
    final url = apkReleaseUrl(version);
    final assets = json['assets'];
    if (assets is! List ||
        !assets.any((a) => a is Map && a['browser_download_url'] == url)) {
      return null;
    }
    return ApkRelease(version);
  } on FormatException {
    return null;
  }
}

/// Fetches the latest release, or null when offline or the answer is unusable.
Future<ApkRelease?> fetchLatestApkRelease() async {
  const timeout = Duration(seconds: 10);
  const maxBytes = 256 * 1024;
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    return await () async {
      final request = await client.getUrl(
        Uri.https(
          'api.github.com',
          '/repos/open-bitcoin-tracker/obt-stacks/releases/latest',
        ),
      );
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) return null;
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > maxBytes) return null;
      }
      return parseLatestRelease(utf8.decode(bytes));
    }().timeout(timeout);
  } on Exception {
    return null;
  } finally {
    client.close(force: true);
  }
}
