import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/services/apk_release.dart';

String _response(String version, {String? url, bool prerelease = false}) =>
    jsonEncode({
      'tag_name': 'v$version',
      'draft': false,
      'prerelease': prerelease,
      'assets': [
        {'browser_download_url': url ?? apkReleaseUrl(version)},
      ],
    });

void main() {
  test('versions compare by number, and only X.Y.Z counts', () {
    expect(apkVersionCode('1.10.0'), greaterThan(apkVersionCode('1.9.2')));
    expect(apkVersionCode('2.0.0'), greaterThan(apkVersionCode('1.999.999')));
    for (final odd in [
      '',
      '1.2',
      '1.2.3.4',
      '1.2.x',
      '1.2.3-rc1',
      '1.2.1000',
    ]) {
      expect(apkVersionCode(odd), -1, reason: odd);
    }
  });

  test('reads a release that has its own APK', () {
    expect(parseLatestRelease(_response('1.11.0'))?.version, '1.11.0');
  });

  test('rejects unusable answers', () {
    for (final body in [
      '',
      'null',
      '[]',
      '<html>Sign in to Wi-Fi</html>',
      '{"tag_name":"v1.11.0"}',
      _response('nightly'),
      _response('1.11.0', prerelease: true),
      _response('1.11.0', url: 'https://example.com/OBT-Stacks-v1.11.0.apk'),
    ]) {
      expect(parseLatestRelease(body), isNull, reason: body);
    }
  });
}
