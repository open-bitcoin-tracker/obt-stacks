import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/apk_release.dart';
import '../services/platform_device.dart';

/// Tells people who installed the APK themselves when a newer one is out.
///
/// Every release counts, however small. The home banner shows until that release
/// is dismissed or downloaded; the overflow menu and About screen keep
/// mentioning it until it is installed.
class ApkUpdateController extends ChangeNotifier with WidgetsBindingObserver {
  ApkUpdateController(
    this._prefs, {
    Future<ApkRelease?> Function() fetch = fetchLatestApkRelease,
    Future<String> Function() installedVersion = PlatformDevice.getAppVersion,
    DateTime Function() now = DateTime.now,
  }) : _fetch = fetch,
       _installedVersion = installedVersion,
       _now = now;

  static const checkInterval = Duration(hours: 12);
  static const retryGap = Duration(minutes: 15);

  static const _keyDismissedCode = 'apk_update_dismissed_code';
  static const _keyLastCheckMs = 'apk_update_last_check_ms';
  static const _keyVersion = 'apk_update_version';

  final SharedPreferences _prefs;
  final Future<ApkRelease?> Function() _fetch;
  final Future<String> Function() _installedVersion;
  final DateTime Function() _now;

  int _installedCode = -1;
  ApkRelease? _available;
  int? _lastAttemptMs;
  bool _checking = false;
  bool _started = false;
  bool _disposed = false;

  /// The latest known release newer than this app, or null.
  ApkRelease? get available => _available;

  /// Whether the home banner should be shown.
  bool get shouldShowBanner {
    final release = _available;
    return release != null &&
        release.code > (_prefs.getInt(_keyDismissedCode) ?? 0);
  }

  int get _nowMs => _now().millisecondsSinceEpoch;

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    final code = apkVersionCode(await _installedVersion());
    // A build whose own version can't be read has nothing to compare with.
    if (_disposed || code <= 0) return;
    _installedCode = code;
    WidgetsBinding.instance.addObserver(this);
    final cached = ApkRelease(_prefs.getString(_keyVersion) ?? '');
    if (cached.code > code) {
      _available = cached;
      notifyListeners();
    }
    await checkIfDue();
  }

  /// Looks for a newer release unless it did so recently. Offline, or when the
  /// answer can't be used, what was known stays.
  Future<void> checkIfDue() async {
    final nowMs = _nowMs;
    if (_checking ||
        _isWithin(_prefs.getInt(_keyLastCheckMs), checkInterval, nowMs) ||
        _isWithin(_lastAttemptMs, retryGap, nowMs)) {
      return;
    }
    _checking = true;
    _lastAttemptMs = nowMs;
    try {
      final latest = await _fetch();
      if (_disposed || latest == null) return;
      _prefs.setInt(_keyLastCheckMs, _nowMs);
      _prefs.setString(_keyVersion, latest.version);
      final next = latest.code > _installedCode ? latest : null;
      if (next?.version == _available?.version) return;
      _available = next;
      notifyListeners();
    } finally {
      _checking = false;
    }
  }

  static bool _isWithin(int? sinceMs, Duration span, int nowMs) =>
      sinceMs != null &&
      nowMs >= sinceMs &&
      nowMs - sinceMs < span.inMilliseconds;

  /// The banner was dismissed or acted on: hides it until a newer release.
  void dismissBanner() {
    final release = _available;
    if (release == null) return;
    _prefs.setInt(_keyDismissedCode, release.code);
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(checkIfDue());
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
