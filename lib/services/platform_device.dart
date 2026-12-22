import 'package:flutter/services.dart';

/// Dart side of the lightweight device method channel implemented in
/// MainActivity, avoiding separate plugin packages for simple Android APIs.
abstract final class PlatformDevice {
  static const _channel = MethodChannel(
    'com.openbitcointracker.app/platform_device',
  );

  /// Toggle `FLAG_KEEP_SCREEN_ON` on the activity window.
  static Future<void> setKeepScreenOn(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', {
        'enabled': enabled,
      });
    } on MissingPluginException {
      // No-op in tests and non-Android hosts.
    } on PlatformException {
      // Best-effort UI hint.
    }
  }

  /// App `versionName` from PackageManager, or `''` where unavailable.
  static Future<String> getAppVersion() async {
    try {
      return await _channel.invokeMethod<String>('getAppVersion') ?? '';
    } on MissingPluginException {
      return '';
    } on PlatformException {
      return '';
    }
  }

  /// Launch [url] with an external `ACTION_VIEW` intent.
  static Future<bool> openExternalUrl(String url) async {
    try {
      return await _channel.invokeMethod<bool>('openExternalUrl', {
            'url': url,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Decode, orient, crop (normalized 0..1 coordinates), resize, and
  /// JPEG-encode [bytes] off the Android UI thread.
  static Future<Uint8List?> processStackImage({
    required Uint8List bytes,
    required double cropLeft,
    required double cropTop,
    required double cropWidth,
    required double cropHeight,
    int outputSize = 256,
    int quality = 85,
  }) async {
    try {
      return await _channel.invokeMethod<Uint8List>('processStackImage', {
        'bytes': bytes,
        'cropLeft': cropLeft,
        'cropTop': cropTop,
        'cropWidth': cropWidth,
        'cropHeight': cropHeight,
        'outputSize': outputSize,
        'quality': quality,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
