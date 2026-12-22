import 'dart:collection';
import 'dart:math' as math;

import '../../../api/price_data.dart';
import '../../../api/price_series.dart';

/// Immutable `(x, y)` chart coordinate replacing `fl_chart`'s `FlSpot`.
class ChartSpot {
  const ChartSpot(this.x, this.y);

  final double x;
  final double y;

  @override
  bool operator ==(Object other) =>
      other is ChartSpot && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'ChartSpot($x, $y)';
}

/// Keeps historical chart geometry intact when only the live tail changes.
class ChartSpotCache {
  List<PricePoint>? _base;
  List<ChartSpot>? _linear;
  List<ChartSpot>? _logarithmic;

  /// Returns only the requested scale's spots, lazily building the base list
  /// so unused scale geometry is never allocated.
  List<ChartSpot> spotsFor(List<PricePoint> data, {required bool logScale}) {
    final base = data is LivePriceSeries ? data.base : data;
    if (!identical(base, _base)) {
      _base = base;
      _linear = null;
      _logarithmic = null;
    }
    final List<ChartSpot> baseSpots;
    if (logScale) {
      baseSpots = _logarithmic ??= List.unmodifiable([
        for (final p in base) _logSpot(p),
      ]);
      if (data is LivePriceSeries) {
        return _SpotTail(baseSpots, _logSpot(data.tail));
      }
    } else {
      baseSpots = _linear ??= List.unmodifiable([
        for (final p in base) ChartSpot(p.t.toDouble(), p.price),
      ]);
      if (data is LivePriceSeries) {
        return _SpotTail(
          baseSpots,
          ChartSpot(data.tail.t.toDouble(), data.tail.price),
        );
      }
    }
    return baseSpots;
  }

  /// Returns both `(linear, logarithmic)` spot lists for [data].
  (List<ChartSpot>, List<ChartSpot>) compute(List<PricePoint> data) =>
      (spotsFor(data, logScale: false), spotsFor(data, logScale: true));

  ChartSpot _logSpot(PricePoint p) => ChartSpot(
    p.t.toDouble(),
    p.price > 0 ? math.log(p.price) / math.ln10 : p.price,
  );
}

class _SpotTail extends ListBase<ChartSpot> {
  _SpotTail(this._base, this._tail);
  final List<ChartSpot> _base;
  final ChartSpot _tail;
  @override
  int get length => _base.length + 1;
  @override
  ChartSpot operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return index == _base.length ? _tail : _base[index];
  }

  @override
  set length(int value) => throw UnsupportedError('Immutable chart geometry');
  @override
  void operator []=(int index, ChartSpot value) =>
      throw UnsupportedError('Immutable chart geometry');
}
