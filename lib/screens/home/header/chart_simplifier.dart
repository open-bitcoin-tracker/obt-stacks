import 'dart:math' as math;

import 'chart_spot_cache.dart';

/// Picks the prices the line is drawn through when a range holds more of them
/// than the screen can show apart, so long ranges read as a line instead of
/// fuzz. It only leaves prices out: every one it keeps is real.
///
/// Prices are grouped by time, and each group keeps the one that stands out
/// most from its neighbours (largest-triangle-three-buckets), which preserves
/// peaks and dips. Ranges with room for every price keep them all.
class ChartSimplifier {
  /// Horizontal pixels that share one price. Wider than the line itself, so
  /// sharp swings don't run together, and about what a day's candles take on a
  /// phone, so every range looks equally detailed.
  static const double _pixelsPerPoint = 3.5;

  List<ChartSpot>? _spots;
  double? _bucket;
  List<int> _kept = const [];

  /// Indices into [spots] to draw when [span] of x covers [width] pixels.
  List<int> indicesFor(
    List<ChartSpot> spots, {
    required double span,
    required double width,
  }) {
    if (spots.isEmpty || span <= 0 || width <= 0) return const [];
    // Rounded to eighths of a power of two: small changes of span reuse the
    // line, and no range ends up more than 5% off the spacing.
    final exact = span / width * _pixelsPerPoint;
    final step = (math.log(exact) / math.ln2 * 8).round() / 8;
    final bucket = math.pow(2, step).toDouble();
    if (identical(spots, _spots) && bucket == _bucket) return _kept;
    _spots = spots;
    _bucket = bucket;
    return _kept = _simplify(spots, bucket);
  }

  static List<int> _simplify(List<ChartSpot> spots, double bucket) {
    final last = spots.length - 1;
    if (last < 2) return [for (var i = 0; i <= last; i++) i];

    // Where each group of the prices between the first and last starts. Groups
    // sit at fixed times, so they hold still while the window moves.
    final starts = <int>[];
    double? group;
    for (var i = 1; i < last; i++) {
      final own = (spots[i].x / bucket).floorToDouble();
      if (own != group) starts.add(i);
      group = own;
    }
    starts.add(last);

    final kept = [0];
    for (var g = 0; g < starts.length - 1; g++) {
      final from = starts[g], to = starts[g + 1];
      if (to - from == 1) {
        kept.add(from);
        continue;
      }
      // Compare with the last kept price and the next group's average.
      final nextEnd = g + 2 < starts.length ? starts[g + 2] : last + 1;
      var nextX = 0.0, nextY = 0.0;
      final a = spots[kept.last];
      for (var i = to; i < nextEnd; i++) {
        nextX += spots[i].x - a.x;
        nextY += spots[i].y - a.y;
      }
      nextX /= nextEnd - to;
      nextY /= nextEnd - to;
      var best = from;
      var bestArea = -1.0;
      for (var i = from; i < to; i++) {
        final area = (nextX * (spots[i].y - a.y) - (spots[i].x - a.x) * nextY)
            .abs();
        if (area > bestArea) {
          bestArea = area;
          best = i;
        }
      }
      kept.add(best);
    }
    return kept..add(last);
  }
}
