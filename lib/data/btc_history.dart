import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../api/price_data.dart';

Future<List<HistoryPoint>> loadBundledHistory() async {
  final raw = await rootBundle.loadString('assets/btc_history.csv');
  return compute(_parseHistoryCsv, raw);
}

/// Fast zero-allocation parser for ISO UTC calendar dates (`YYYY-MM-DD`).
/// Returns milliseconds since epoch at 00:00:00Z, or null for malformed dates.
int? parseUtcDateMs(String raw, int start, int end) {
  if (end - start != 10) return null;
  if (raw.codeUnitAt(start + 4) != 0x2D || raw.codeUnitAt(start + 7) != 0x2D) {
    return null;
  }
  final year = _parseDigits(raw, start, start + 4);
  final month = _parseDigits(raw, start + 5, start + 7);
  final day = _parseDigits(raw, start + 8, start + 10);
  if (year == null || month == null || day == null) return null;
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final dt = DateTime.utc(year, month, day);
  if (dt.year != year || dt.month != month || dt.day != day) return null;
  return dt.millisecondsSinceEpoch;
}

int? _parseDigits(String s, int start, int end) {
  var value = 0;
  for (var i = start; i < end; i++) {
    final digit = s.codeUnitAt(i) - 0x30;
    if (digit < 0 || digit > 9) return null;
    value = value * 10 + digit;
  }
  return value;
}

List<HistoryPoint> _parseHistoryCsv(String raw) {
  final out = <HistoryPoint>[];
  final len = raw.length;
  var lineStart = 0;
  while (lineStart < len) {
    var lineEnd = raw.indexOf('\n', lineStart);
    if (lineEnd == -1) lineEnd = len;
    var trimmedEnd = lineEnd;
    if (trimmedEnd > lineStart && raw.codeUnitAt(trimmedEnd - 1) == 0x0D) {
      trimmedEnd--;
    }
    final comma = raw.indexOf(',', lineStart);
    if (comma != -1 && comma < trimmedEnd) {
      final timeMs = parseUtcDateMs(raw, lineStart, comma);
      if (timeMs != null) {
        final price = double.tryParse(
          raw.substring(comma + 1, trimmedEnd).trim(),
        );
        if (price != null && price.isFinite && price > 0) {
          out.add(HistoryPoint(timeMs, price));
        }
      }
    }
    lineStart = lineEnd + 1;
  }
  return out;
}
