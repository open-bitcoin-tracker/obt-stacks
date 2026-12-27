import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/screens/home/header/chart_simplifier.dart';
import 'package:open_bitcoin_tracker/screens/home/header/chart_spot_cache.dart';

void main() {
  test('a range with room for every price keeps them all', () {
    final spots = [for (var i = 0; i < 96; i++) ChartSpot(i * 900000.0, i % 7)];
    expect(
      ChartSimplifier().indicesFor(spots, span: 95 * 900000, width: 360),
      List.generate(96, (i) => i),
    );
  });

  test(
    'a long range keeps about a price every two pixels, spikes included',
    () {
      final spots = [
        for (var i = 0; i < 6000; i++)
          ChartSpot(
            i * 86400000.0,
            i == 1234
                ? 500
                : i == 4321
                ? -300
                : 100 + 10 * math.sin(i / 90) + i % 3,
          ),
      ];
      final kept = ChartSimplifier().indicesFor(
        spots,
        span: 5999 * 86400000,
        width: 360,
      );
      expect(kept.length, inInclusiveRange(140, 230));
      expect(kept.first, 0);
      expect(kept.last, 5999);
      expect(kept, containsAll([1234, 4321]));
      for (var i = 1; i < kept.length; i++) {
        expect(kept[i], greaterThan(kept[i - 1]));
      }
    },
  );

  test('small changes of span reuse the same line', () {
    final spots = [for (var i = 0; i < 5000; i++) ChartSpot(i * 1000.0, i % 9)];
    final simplifier = ChartSimplifier();
    final kept = simplifier.indicesFor(spots, span: 4999000, width: 360);
    expect(
      identical(simplifier.indicesFor(spots, span: 4999500, width: 360), kept),
      isTrue,
    );
  });
}
