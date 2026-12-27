import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/kraken_ohlc_client.dart';
import '../api/ohlc_window.dart';
import '../api/price_data.dart';
import 'app_enums.dart';
import 'btc_history.dart';
import 'btc_history_cache.dart';
import 'fx_history.dart';

/// Owns market history, offline fallback, and concurrent request lifetimes.
class MarketHistoryRepository extends ChangeNotifier {
  MarketHistoryRepository({
    required KrakenOhlcClient ohlc,
    required BtcHistoryCache cache,
    Future<List<HistoryPoint>> Function()? loadBundled,
    Future<FxHistory> Function()? loadFx,
    DateTime Function()? now,
  }) : _ohlc = ohlc,
       _cache = cache,
       _loadBundled = loadBundled ?? loadBundledHistory,
       _loadFx = loadFx ?? loadBundledFxHistory,
       _now = now ?? DateTime.now;

  final KrakenOhlcClient _ohlc;
  final BtcHistoryCache _cache;
  final Future<List<HistoryPoint>> Function() _loadBundled;
  final Future<FxHistory> Function() _loadFx;
  final DateTime Function() _now;
  List<HistoryPoint> _allHistory = const [];
  FxHistory? _fxHistory;
  final Map<BtcRange, List<HistoryPoint>> _intraday = {};
  final Set<BtcRange> _failed = {};
  final Map<BtcRange, Future<void>> _pending = {};
  Future<void>? _historyPending;
  Future<void>? _fxPending;
  // What the cache file holds, to skip writes that would change nothing.
  List<HistoryPoint> _persisted = const [];
  DateTime? lastHistoryFetchedAt;
  bool _disposed = false;

  List<HistoryPoint> get allHistory => _allHistory;
  FxHistory? get fxHistory => _fxHistory;
  List<HistoryPoint>? intradayFor(BtcRange range) => _intraday[range];
  bool isIntradayLoading(BtcRange range) => _pending.containsKey(range);
  bool didIntradayFail(BtcRange range) => _failed.contains(range);

  /// Whether the candles are too far behind to join to the live price. Allows
  /// half a candle beyond [_hasNewCandle] for the refetch to land.
  bool isIntradayStale(BtcRange range) => _isOlderThan(range, 1.5);

  /// Whether Kraken has started a candle since the newest one held.
  bool _hasNewCandle(BtcRange range) => _isOlderThan(range, 1);

  bool _isOlderThan(BtcRange range, double candles) {
    final window = OhlcWindow.forRange(range);
    if (window == null) return false;
    final series = _intraday[range];
    if (series == null || series.isEmpty) return true;
    final newest = DateTime.fromMillisecondsSinceEpoch(series.last.timeMs);
    return _now().difference(newest) > window.candleInterval * candles;
  }

  Future<void> loadFxHistory() => _fxPending ??= _loadFxHistory();

  Future<void> _loadFxHistory() async {
    try {
      final fx = await _loadFx();
      if (_disposed) return;
      _fxHistory = fx;
      notifyListeners();
    } on Object catch (error) {
      // FX is optional: consumers retain their live-scalar fallback.
      if (kDebugMode) debugPrint('FX history unavailable: $error');
    }
  }

  /// Refreshes daily history unless that succeeded within [_historyMaxAge].
  /// The live price covers today, so only finished days are ever missing.
  Future<void> refreshHistoryIfStale() {
    final last = lastHistoryFetchedAt;
    if (last != null && _now().difference(last).abs() < _historyMaxAge) {
      return Future.value();
    }
    return refreshHistory();
  }

  static const Duration _historyMaxAge = Duration(hours: 1);

  Future<void> refreshHistory() {
    if (_disposed) return Future.value();
    return _historyPending ??= _fetchAllHistory().whenComplete(() {
      _historyPending = null;
    });
  }

  Future<void> _fetchAllHistory() async {
    // The cache and bundle can't change while the app runs, so read them once.
    if (_allHistory.isEmpty) await _loadStoredHistory();
    if (_disposed) return;
    final base = _allHistory;
    final lastTs = base.isNotEmpty ? base.last.timeMs : 0;
    final daysGap = ((_now().millisecondsSinceEpoch - lastTs) / 86400000)
        .ceil()
        .clamp(0, 2000);
    final fetchDays = base.isEmpty ? 720 : (daysGap + 3).clamp(1, 720);
    final sinceTs = fetchDays >= 720
        ? null
        : (_now().millisecondsSinceEpoch ~/ 1000) - (fetchDays + 1) * 86400;
    final recent = await _ohlc.daily(sinceTs: sinceTs);
    if (_disposed) return;
    if (recent != null && recent.isNotEmpty) {
      final merged = _mergeByDay(base, recent);
      lastHistoryFetchedAt = _now();
      // Keeping the same list when nothing changed spares a chart rebuild.
      if (!_historyEquals(merged, base)) {
        _allHistory = List.unmodifiable(merged);
        notifyListeners();
      }
    }
    // Persist bundle repairs and fresh points, skipping redundant writes with
    // flush: true when nothing changed since load.
    if (_allHistory.isNotEmpty && !_historyEquals(_allHistory, _persisted)) {
      try {
        final history = _allHistory;
        await _cache.save(history);
        _persisted = history;
      } on Object catch (error) {
        if (kDebugMode) debugPrint('History cache write failed: $error');
      }
    }
  }

  Future<void> _loadStoredHistory() async {
    try {
      _persisted = await _cache.load();
    } on Object catch (error) {
      if (kDebugMode) debugPrint('History cache unavailable: $error');
    }
    if (_disposed) return;
    var base = _persisted;
    // A new release can extend or correct the bundle even when an older
    // installation already has a cache. Bundled dates take precedence; retain
    // cached days beyond the bundle and inside any gaps. Fresh Kraken data
    // takes precedence over both.
    try {
      base = _mergeByDay(base, await _loadBundled());
    } on Object catch (error) {
      if (kDebugMode) debugPrint('Bundled history unavailable: $error');
    }
    if (_disposed || base.isEmpty) return;
    _allHistory = List.unmodifiable(base);
    notifyListeners();
  }

  static bool _historyEquals(List<HistoryPoint> a, List<HistoryPoint> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].timeMs != b[i].timeMs || a[i].priceUsd != b[i].priceUsd) {
        return false;
      }
    }
    return true;
  }

  static List<HistoryPoint> _mergeByDay(
    List<HistoryPoint> base,
    List<HistoryPoint> incoming,
  ) {
    const dayMs = 86400000;
    final byDay = <int, double>{};
    for (final p in base) {
      if (!p.priceUsd.isFinite || p.priceUsd <= 0) continue;
      byDay[(p.timeMs ~/ dayMs) * dayMs] = p.priceUsd;
    }
    for (final p in incoming) {
      if (!p.priceUsd.isFinite || p.priceUsd <= 0) continue;
      byDay[(p.timeMs ~/ dayMs) * dayMs] = p.priceUsd;
    }
    final keys = byDay.keys.toList();
    var sorted = true;
    for (var i = 1; i < keys.length; i++) {
      if (keys[i] < keys[i - 1]) {
        sorted = false;
        break;
      }
    }
    if (!sorted) keys.sort();
    return [for (final k in keys) HistoryPoint(k, byDay[k]!)];
  }

  /// Fetches [range]'s candles if there are newer ones than those held.
  Future<void> fetchIntraday(BtcRange range) {
    if (_disposed) return Future.value();
    final pending = _pending[range];
    if (pending != null) return pending;
    if (!_failed.contains(range) && !_hasNewCandle(range)) {
      return Future.value();
    }
    if (range.isWeeks &&
        !_failed.contains(BtcRange.m1) &&
        !_hasNewCandle(BtcRange.m1)) {
      final month = _intraday[BtcRange.m1]!;
      final take = OhlcWindow.forRange(range)!.takeLast!;
      _intraday[range] = List.unmodifiable(
        month.skip(month.length > take ? month.length - take : 0),
      );
      _failed.remove(range);
      notifyListeners();
      return Future.value();
    }
    // Schedule after registering the future so re-entrant consumers see it.
    final task = Future<void>.microtask(() => _fetchIntraday(range));
    _pending[range] = task;
    notifyListeners();
    return task;
  }

  Future<void> _fetchIntraday(BtcRange range) async {
    final List<HistoryPoint>? points;
    try {
      points = _disposed ? null : await _ohlc.intraday(range);
    } finally {
      _pending.remove(range); // or the range could never be fetched again
    }
    if (_disposed) return;
    if (points == null) {
      _failed.add(range);
    } else {
      _intraday[range] = List.unmodifiable(points);
      _failed.remove(range);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ohlc.close();
    super.dispose();
  }
}
