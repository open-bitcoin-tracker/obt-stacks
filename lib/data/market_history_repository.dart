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
  final Map<BtcRange, int> _loading = {};
  Future<void>? _historyPending;
  Future<void>? _fxPending;
  DateTime? lastHistoryFetchedAt;
  DateTime? lastIntradayFetchedAt;
  int _generation = 0;
  int _requestId = 0;
  bool _disposed = false;

  List<HistoryPoint> get allHistory => _allHistory;
  FxHistory? get fxHistory => _fxHistory;

  /// The range's candles, preceded by a short lead-in where there is one; see
  /// [OhlcWindow.startIndex] for where the range itself starts.
  List<HistoryPoint>? intradayFor(BtcRange range) {
    final series = _intraday[range];
    if (range != BtcRange.m1 || series == null || series.isEmpty) return series;
    // A month takes every candle Kraken sends, so its lead-in comes from the
    // daily history. Memoized: the chart relies on the list's identity.
    if (!identical(_monthSource, series) ||
        !identical(_monthHistory, _allHistory)) {
      _monthSource = series;
      _monthHistory = _allHistory;
      final leadIn = _dailyLeadIn(series.first.timeMs);
      _month = leadIn.isEmpty
          ? series
          : List.unmodifiable([...leadIn, ...series]);
    }
    return _month;
  }

  List<HistoryPoint>? _monthSource, _monthHistory, _month;

  // The daily closes from the few days before [beforeMs]. Daily points are
  // stamped at the day's start, so each moves to its end, when it closed.
  List<HistoryPoint> _dailyLeadIn(int beforeMs) {
    const dayMs = 86400000;
    final leadIn = <HistoryPoint>[];
    for (final p in _allHistory.reversed) {
      final closedMs = p.timeMs + dayMs;
      if (closedMs >= beforeMs) continue;
      if (closedMs < beforeMs - 3 * dayMs) break;
      leadIn.add(HistoryPoint(closedMs, p.priceUsd));
    }
    return leadIn.reversed.toList();
  }

  bool isIntradayLoading(BtcRange range) => _loading.containsKey(range);
  bool didIntradayFail(BtcRange range) => _failed.contains(range);

  bool isIntradayStale(BtcRange range) {
    final window = OhlcWindow.forRange(range);
    if (window == null) return false;
    final series = _intraday[range];
    if (series == null || series.isEmpty) return true;
    final newest = DateTime.fromMillisecondsSinceEpoch(series.last.timeMs);
    return _now().difference(newest) > window.candleInterval * 1.5;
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

  Future<void> refreshHistory() {
    if (_disposed) return Future.value();
    return _historyPending ??= _fetchAllHistory().whenComplete(() {
      _historyPending = null;
    });
  }

  Future<void> _fetchAllHistory() async {
    var cached = const <HistoryPoint>[];
    try {
      cached = await _cache.load();
    } on Object catch (error) {
      if (kDebugMode) debugPrint('History cache unavailable: $error');
    }
    if (_disposed) return;
    var base = cached;
    // A new release can extend or correct the bundle even when an older
    // installation already has a cache. Bundled dates take precedence; retain
    // cached days beyond the bundle and inside any gaps. Fresh Kraken data
    // takes precedence over both below.
    try {
      base = _mergeByDay(base, await _loadBundled());
    } on Object catch (error) {
      if (kDebugMode) debugPrint('Bundled history unavailable: $error');
    }
    if (_disposed) return;
    if (base.isNotEmpty) {
      _allHistory = List.unmodifiable(base);
      notifyListeners();
    }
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
      _allHistory = List.unmodifiable(_mergeByDay(base, recent));
      lastHistoryFetchedAt = _now();
      notifyListeners();
    }
    // Persist bundle repairs and fresh points, skipping redundant writes with
    // flush: true when nothing changed since load.
    if (_allHistory.isNotEmpty && !_historyEquals(_allHistory, cached)) {
      try {
        await _cache.save(_allHistory);
      } on Object catch (error) {
        if (kDebugMode) debugPrint('History cache write failed: $error');
      }
    }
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

  Future<void> fetchIntraday(BtcRange range, {bool force = false}) {
    if (_disposed) return Future.value();
    final pending = _pending[range];
    if (pending != null) return pending;
    if (!force &&
        _intraday.containsKey(range) &&
        !_failed.contains(range) &&
        !isIntradayStale(range)) {
      return Future.value();
    }
    final weeks = range.weeks;
    if (!force && weeks != null) {
      final month = _intraday[BtcRange.m1];
      if (month != null &&
          !_failed.contains(BtcRange.m1) &&
          !isIntradayStale(BtcRange.m1)) {
        final window = OhlcWindow.forRange(range)!;
        final take = window.takeLast + window.leadIn;
        _intraday[range] = List.unmodifiable(
          month.skip(month.length > take ? month.length - take : 0),
        );
        _failed.remove(range);
        notifyListeners();
        return Future.value();
      }
    }
    final request = ++_requestId;
    _loading[range] = request;
    // Schedule after registering the future so re-entrant consumers see it.
    late final Future<void> task;
    task =
        Future<void>.microtask(
          () => _fetchIntraday(range, _generation, request),
        ).whenComplete(() {
          if (identical(_pending[range], task)) _pending.remove(range);
        });
    _pending[range] = task;
    notifyListeners();
    return task;
  }

  Future<void> _fetchIntraday(
    BtcRange range,
    int generation,
    int request,
  ) async {
    try {
      if (_disposed ||
          generation != _generation ||
          _loading[range] != request) {
        return;
      }
      final points = await _ohlc.intraday(range);
      if (_disposed || generation != _generation) return;
      if (points == null) {
        _failed.add(range);
      } else {
        _intraday[range] = List.unmodifiable(points);
        lastIntradayFetchedAt = _now();
        _failed.remove(range);
        if (range == BtcRange.m1) {
          for (final r in btcRangeWeeks) {
            _intraday.remove(r);
          }
        }
      }
    } finally {
      if (!_disposed && _loading[range] == request) {
        _loading.remove(range);
        notifyListeners();
      }
    }
  }

  void invalidateIntraday() {
    _generation++;
    _pending.clear();
    _loading.clear();
    _intraday.clear();
    _failed.clear();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ohlc.close();
    super.dispose();
  }
}
