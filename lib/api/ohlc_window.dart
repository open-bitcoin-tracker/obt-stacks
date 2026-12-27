import '../data/app_enums.dart';
import 'price_data.dart';

/// The shared candle policy for fetching, slicing, and freshness checks.
class OhlcWindow {
  const OhlcWindow(this.intervalMinutes, {required this.takeLast});

  final int intervalMinutes;

  /// Candles the range itself spans.
  final int takeLast;

  /// Candles kept before the range, so the chart's line can run on to the
  /// screen's left edge. That margin is about 5% of the plot on the narrowest
  /// phones.
  int get leadIn => (takeLast * 0.06).ceil() + 1;
  Duration get candleInterval => Duration(minutes: intervalMinutes);

  /// Index in [series] where the range starts, past any lead-in.
  int startIndex(List<HistoryPoint> series) {
    if (series.isEmpty) return 0;
    final startMs =
        series.last.timeMs - candleInterval.inMilliseconds * (takeLast - 1);
    final index = series.indexWhere((p) => p.timeMs >= startMs);
    return index < 0 ? 0 : index;
  }

  static OhlcWindow? forRange(BtcRange range) {
    final days = range.days;
    if (days != null) return OhlcWindow(15, takeLast: days * 96);
    final weeks = range.weeks;
    if (weeks != null) return OhlcWindow(60, takeLast: weeks * 168);
    if (range == BtcRange.m1) return const OhlcWindow(60, takeLast: 720);
    return null;
  }
}
