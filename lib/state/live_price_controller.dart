import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../api/tick_throttler.dart';
import '../api/kraken_ohlc_client.dart';
import '../api/kraken_stream_service.dart';
import '../api/price_data.dart';
import '../data/app_enums.dart';
import '../data/market_history_repository.dart';
import 'chart_series_projector.dart';
import '../data/btc_history_cache.dart';
import '../data/btc_rates_cache.dart';
import '../data/fx_history.dart';
import 'app_state_notifier.dart';

class LivePriceController extends ChangeNotifier with WidgetsBindingObserver {
  LivePriceController({
    required KrakenStreamService stream,
    required KrakenOhlcClient ohlc,
    required BtcRatesCache cache,
    required BtcHistoryCache historyCache,
    LivePriceCadence cadence = LivePriceCadence.s5,
    AppStateNotifier? app,
  }) : _stream = stream,
       _history = MarketHistoryRepository(ohlc: ohlc, cache: historyCache),
       _cache = cache,
       _app = app,
       _cadence = cadence,
       _rates = cache.load() {
    _history.addListener(notifyListeners);
    _throttler = TickThrottler(onFire: notifyListeners)
      ..interval = cadence.minInterval;
    // Mirror the cadence setting into the throttle policy without recreating
    // the controller: it outlives any individual settings change. Subscribed
    // here and released in dispose() so the listener never outlives us.
    _app?.addListener(_syncFromApp);
  }

  final KrakenStreamService _stream;
  final MarketHistoryRepository _history;
  final BtcRatesCache _cache;
  final AppStateNotifier? _app;

  void _syncFromApp() {
    cadence = _app!.livePriceCadence;
    if (_app.currency != Currency.usd && _history.fxHistory == null) {
      unawaited(_history.loadFxHistory());
    }
  }

  BtcRates _rates;
  // The range on the home chart, or null until a chart has been shown.
  BtcRange? _visibleRange;
  StreamSubscription<KrakenTick>? _streamSub;
  // Keeps the visible range current while the app is open, and retries it after
  // a failure. Each check only downloads when there is something new.
  Timer? _refreshTimer;
  static const Duration _refreshCheckInterval = Duration(minutes: 1);
  bool _appBackgrounded = false;
  bool _disposed = false;
  // Debug-only screenshot mode: [rates] returns a fixed price, so the price
  // card holds still and its delta badge never fires. Live ticks keep updating
  // `_rates` underneath, so leaving the mode shows the current price.
  bool _screenshotMode = false;
  LivePriceCadence _cadence;
  // Gates price-card repaints to at most one per `_cadence.minInterval`,
  // queueing one deferred fire so a tick suppressed by the gate isn't dropped.
  late final TickThrottler _throttler;
  // The cached rates only matter for the first frame of the next launch, and
  // saving them rewrites the whole prefs file, so they are saved once, when the
  // app leaves the foreground.
  bool _ratesCacheDirty = false;
  // Relative tolerance below which a tick is treated as a no-op (no repaint).
  // Tightened from 1bp to ~zero so the WS path passes through real ticks —
  // at ~1 tick/sec a 1bp gate would suppress most updates.
  static const double _noOpRelTolerance = 1e-6;

  // The fixed, clean price shown in screenshot mode. A round number in every
  // currency (so "$58,000", "€58,000", etc. — no FX conversion), chosen so
  // marketing screenshots always show the same figure regardless of when or
  // where they're taken.
  static const double _screenshotPrice = 58000;
  static const BtcRates _screenshotRates = BtcRates(
    usd: _screenshotPrice,
    gbp: _screenshotPrice,
    eur: _screenshotPrice,
    jpy: _screenshotPrice,
    cad: _screenshotPrice,
    aud: _screenshotPrice,
    chf: _screenshotPrice,
  );

  BtcRates get rates => _screenshotMode ? _screenshotRates : _rates;
  bool get screenshotMode => _screenshotMode;
  List<HistoryPoint> get allHistory => _history.allHistory;
  FxHistory? get fxHistory => _history.fxHistory;
  LivePriceCadence get cadence => _cadence;

  /// Update the throttle policy. Switching from a slower cadence to a faster
  /// one fires one repaint immediately so the UI catches up rather than
  /// waiting for the next tick.
  set cadence(LivePriceCadence value) {
    if (_cadence == value) return;
    _cadence = value;
    _throttler.interval = value.minInterval;
    _throttler.cancelPending();
  }

  /// Debug-only: show a fixed price. Gated to debug builds at the call site, so
  /// release builds can never enable it.
  set screenshotMode(bool value) {
    if (_screenshotMode == value) return;
    _screenshotMode = value;
    notifyListeners();
  }

  List<HistoryPoint>? intradayFor(BtcRange range) =>
      _history.intradayFor(range);
  bool isIntradayLoading(BtcRange range) => _history.isIntradayLoading(range);
  bool didIntradayFail(BtcRange range) => _history.didIntradayFail(range);
  bool isIntradayStale(BtcRange range) => _history.isIntradayStale(range);

  final ChartSeriesProjector _projector = ChartSeriesProjector();

  ChartSeriesProjector get _chartProjector => _projector
    ..fxHistory = _history.fxHistory
    ..allHistory = _history.allHistory;

  List<PricePoint> convertedAllHistory({
    required Currency currency,
    required double usdToCurrencyFallback,
    double? liveUsdToCurrency,
  }) {
    if (currency != Currency.usd && _history.fxHistory == null) {
      unawaited(_history.loadFxHistory());
    }
    return _chartProjector.convertedAllHistory(
      currency: currency,
      usdToCurrencyFallback: usdToCurrencyFallback,
      liveUsdToCurrency: liveUsdToCurrency,
    );
  }

  List<PricePoint> convertedSeriesWithLive({
    required List<HistoryPoint> series,
    required Currency currency,
    required double usdToCurrencyFallback,
    required double livePrice,
    double? liveUsdToCurrency,
  }) => _chartProjector.convertedSeriesWithLive(
    series: series,
    currency: currency,
    usdToCurrencyFallback: usdToCurrencyFallback,
    livePrice: livePrice,
    liveUsdToCurrency: liveUsdToCurrency,
  );
  List<PricePoint> convertedAllHistoryWithLive({
    required Currency currency,
    required double usdToCurrencyFallback,
    required double livePrice,
    double? liveUsdToCurrency,
  }) => _chartProjector.convertedAllHistoryWithLive(
    currency: currency,
    usdToCurrencyFallback: usdToCurrencyFallback,
    livePrice: livePrice,
    liveUsdToCurrency: liveUsdToCurrency,
  );

  void start() {
    WidgetsBinding.instance.addObserver(this);
    _streamSub ??= _stream.ticks.listen(_applyTick);
    _stream.start();
    unawaited(_history.refreshHistory());
    if (_app == null || _app.currency != Currency.usd) {
      unawaited(_history.loadFxHistory());
    }
  }

  /// Debug-only: synthesize a price tick by nudging every rate by a small
  /// signed percentage. Lets us exercise the rolling-number + delta-badge
  /// animations without waiting on the network.
  void debugSimulateTick({double maxPctDrift = 0.0015}) {
    if (!kDebugMode) return;
    final rng = Random();
    double? jitter(double? v) {
      if (v == null) return null;
      final pct = (rng.nextDouble() * 2 - 1) * maxPctDrift;
      return v * (1 + pct);
    }

    _rates = BtcRates(
      usd: jitter(_rates.usd),
      gbp: jitter(_rates.gbp),
      eur: jitter(_rates.eur),
      jpy: jitter(_rates.jpy),
      cad: jitter(_rates.cad),
      aud: jitter(_rates.aud),
      chf: jitter(_rates.chf),
    );
    notifyListeners();
  }

  void _applyTick(KrakenTick tick) {
    if (_disposed) return;
    final updated = _mergeKrakenTick(_rates, tick);
    if (updated == null) return; // unrecognised pair
    if (_isNoOpUpdate(_rates, updated)) return;
    _rates = updated;
    _ratesCacheDirty = true;
    _throttler.request();
  }

  void _flushRatesCache() {
    if (!_ratesCacheDirty) return;
    _ratesCacheDirty = false;
    unawaited(_cache.save(_rates));
  }

  static BtcRates? _mergeKrakenTick(BtcRates current, KrakenTick tick) {
    final price = tick.last;
    return switch (tick.pairCode) {
      'BTC/USD' => current.copyWith(usd: price),
      'BTC/EUR' => current.copyWith(eur: price),
      'BTC/GBP' => current.copyWith(gbp: price),
      'BTC/JPY' => current.copyWith(jpy: price),
      'BTC/CAD' => current.copyWith(cad: price),
      'BTC/AUD' => current.copyWith(aud: price),
      'BTC/CHF' => current.copyWith(chf: price),
      _ => null,
    };
  }

  static bool _isNoOpUpdate(BtcRates a, BtcRates b) {
    bool close(double? x, double? y) {
      if (x == null || y == null) return x == y;
      if (x == y) return true;
      if (x == 0) return y == 0;
      return ((x - y).abs() / x.abs()) < _noOpRelTolerance;
    }

    return close(a.usd, b.usd) &&
        close(a.gbp, b.gbp) &&
        close(a.eur, b.eur) &&
        close(a.jpy, b.jpy) &&
        close(a.cad, b.cad) &&
        close(a.aud, b.aud) &&
        close(a.chf, b.chf);
  }

  /// The home screen calls this whenever it shows a chart range. Refreshes it
  /// now if needed, and keeps it fresh while the app is in the foreground.
  void setVisibleRange(BtcRange range) {
    _visibleRange = range;
    _refreshVisibleRange();
    _syncRefreshTimer();
  }

  void _refreshVisibleRange() {
    final range = _visibleRange;
    if (range == null) return;
    unawaited(
      range.usesAllHistory
          ? _history.refreshHistoryIfStale()
          : _history.fetchIntraday(range),
    );
  }

  void _syncRefreshTimer() {
    if (_appBackgrounded || _visibleRange == null) {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    } else {
      _refreshTimer ??= Timer.periodic(
        _refreshCheckInterval,
        (_) => _refreshVisibleRange(),
      );
    }
  }

  /// Bounce the WS so the live-price feed reconnects without waiting out the
  /// current backoff. Used by the chart's retry button, since both Kraken
  /// transports tend to fail together.
  void restartStream() => _stream.restart();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
        // Still on screen, just without focus: split screen, the notification
        // shade, a system prompt. The price keeps updating.
        break;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _appBackgrounded = true;
        _stream.stop();
        _flushRatesCache();
        _syncRefreshTimer();
      case AppLifecycleState.resumed:
        _appBackgrounded = false;
        _stream.start();
        _refreshVisibleRange();
        _syncRefreshTimer();
    }
  }

  @override
  void dispose() {
    _flushRatesCache();
    _disposed = true;
    _app?.removeListener(_syncFromApp);
    _throttler.dispose();
    _refreshTimer?.cancel();
    _streamSub?.cancel();
    _streamSub = null;
    unawaited(_stream.dispose());
    _history.removeListener(notifyListeners);
    _history.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
