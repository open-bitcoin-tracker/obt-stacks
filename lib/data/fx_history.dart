import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_enums.dart';
import 'btc_history.dart';

/// Bundled daily USD->fiat exchange-rate history (ECB reference rates).
///
/// Mirrors [loadBundledHistory] / `btc_history.dart`: the USD-only BTC series
/// is converted per-day by looking up that day's FX rate, so a long-range
/// non-USD chart reflects historic currency moves instead of being a flat
/// rescale by today's rate.
///
/// Source CSV is `assets/fx_history.csv`, one row per date with columns
/// `date,EUR,GBP,AUD,CAD,CHF,JPY` (no USD column — it is always 1.0).
class FxHistory {
  FxHistory._(this._days, this._rates);

  // currency -> compact typed parallel arrays, sorted ascending by time.
  // When every currency shares the same date vector (the shipped CSV case),
  // all map entries reference the same Int64List instance.
  final Map<Currency, Int64List> _days; // timeMs
  final Map<Currency, Float64List> _rates; // usd->currency

  /// USD->[c] rate effective on or before [timeMs] (binary search).
  ///
  /// [Currency.usd] is always 1.0. Out-of-range times clamp to the first /
  /// last known entry. Returns 1.0 if the currency has no data at all.
  double rateAt(Currency c, int timeMs) {
    if (c == Currency.usd) return 1.0;
    final days = _days[c];
    final rates = _rates[c];
    if (days == null || rates == null || days.isEmpty) return 1.0;

    if (timeMs <= days.first) return rates.first;
    if (timeMs >= days.last) return rates.last;

    // Largest index with days[index] <= timeMs.
    var lo = 0;
    var hi = days.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (days[mid] <= timeMs) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return rates[lo];
  }

  /// The last day [c] has a rate for, or null without any. [Currency.usd]
  /// needs none, so it has none.
  int? lastDayMs(Currency c) {
    final days = _days[c];
    return days == null || days.isEmpty ? null : days.last;
  }
}

Future<FxHistory> loadBundledFxHistory() async {
  final raw = await rootBundle.loadString('assets/fx_history.csv');
  return compute(_parseFxCsv, raw);
}

// Column order in assets/fx_history.csv after the `date` column. Fixed.
const List<Currency> _fxColumns = [
  Currency.eur,
  Currency.gbp,
  Currency.aud,
  Currency.cad,
  Currency.chf,
  Currency.jpy,
];

FxHistory _parseFxCsv(String raw) {
  final colCount = _fxColumns.length;
  final dayBuffers = List.generate(colCount, (_) => <int>[]);
  final rateBuffers = List.generate(colCount, (_) => <double>[]);
  var allRowsComplete = true;

  final len = raw.length;
  var lineStart = 0;
  while (lineStart < len) {
    var lineEnd = raw.indexOf('\n', lineStart);
    if (lineEnd == -1) lineEnd = len;
    var trimmedEnd = lineEnd;
    if (trimmedEnd > lineStart && raw.codeUnitAt(trimmedEnd - 1) == 0x0D) {
      trimmedEnd--;
    }

    final firstComma = raw.indexOf(',', lineStart);
    if (firstComma != -1 && firstComma < trimmedEnd) {
      final timeMs = parseUtcDateMs(raw, lineStart, firstComma);
      if (timeMs != null) {
        var colStart = firstComma + 1;
        var parsedCols = 0;
        for (var i = 0; i < colCount; i++) {
          if (colStart > trimmedEnd) {
            allRowsComplete = false;
            break;
          }
          var colEnd = raw.indexOf(',', colStart);
          if (colEnd == -1 || colEnd > trimmedEnd) colEnd = trimmedEnd;
          final rate = double.tryParse(raw.substring(colStart, colEnd));
          if (rate != null && rate.isFinite && rate > 0) {
            dayBuffers[i].add(timeMs);
            rateBuffers[i].add(rate);
            parsedCols++;
          } else {
            allRowsComplete = false;
          }
          colStart = colEnd + 1;
        }
        if (parsedCols != colCount) allRowsComplete = false;
      }
    }
    lineStart = lineEnd + 1;
  }

  final daysMap = <Currency, Int64List>{};
  final ratesMap = <Currency, Float64List>{};
  Int64List? sharedDays;
  if (allRowsComplete && dayBuffers.first.isNotEmpty) {
    sharedDays = Int64List.fromList(dayBuffers.first);
  }
  for (var i = 0; i < colCount; i++) {
    final c = _fxColumns[i];
    daysMap[c] = sharedDays ?? Int64List.fromList(dayBuffers[i]);
    ratesMap[c] = Float64List.fromList(rateBuffers[i]);
  }
  return FxHistory._(daysMap, ratesMap);
}
