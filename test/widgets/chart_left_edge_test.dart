import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/api/api.dart';
import 'package:open_bitcoin_tracker/screens/home/header/area_chart.dart';
import 'package:open_bitcoin_tracker/theme/theme.dart';

const _rangeDays = [
  60, 90, 120, 150, 180, 210, 240, 270, 300, 330, 365, //
  730,
  1095,
  1460,
  1825,
  2153,
  2190,
  2555,
  2920,
  3285,
  3650,
  4015,
  4380,
  4745,
  5110,
];

void main() {
  final history = [
    for (final line in File('assets/btc_history.csv').readAsLinesSync())
      if (line.split(',') case [final day, final price])
        if (DateTime.tryParse('${day}T00:00:00Z') case final date?)
          PricePoint(date.millisecondsSinceEpoch, double.parse(price)),
  ];

  // However far the price was from the range's own just before it started, the
  // line has to reach the screen's edge without leaving the plot on the way.
  for (final logScale in [false, true]) {
    testWidgets('every long range reaches the left edge (log: $logScale)', (
      tester,
    ) async {
      final gaps = <String>[];
      for (final daysAgo in [0, 40, 400]) {
        final data = history.sublist(0, history.length - daysAgo);
        for (final days in _rangeDays) {
          final start = data[data.length - 1 - days];
          final key = GlobalKey();
          await tester.pumpWidget(
            MaterialApp(
              theme: AppThemes.light(),
              home: Align(
                alignment: Alignment.topLeft,
                child: RepaintBoundary(
                  key: key,
                  child: SizedBox(
                    width: 412,
                    height: 330,
                    child: AreaChart(
                      key: UniqueKey(),
                      data: data,
                      windowStartMs: start.t,
                      windowEndMs: data.last.t,
                      color: const Color(0xFFF7931A),
                      logScale: logScale,
                      rangeKey: days,
                      onHover: (_) {},
                      formatLabel: (price) => '\$${price.round()}',
                      showHighLow: true,
                    ),
                  ),
                ),
              ),
            ),
          );
          final pixels = (await tester.runAsync(() async {
            final boundary =
                key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            image.dispose();
            return bytes!;
          }))!;
          for (var x = 0; x < 14; x++) {
            final reached = Iterable.generate(
              330,
              (y) => pixels.getUint8((y * 412 + x) * 4 + 3),
            ).any((alpha) => alpha > 120);
            if (!reached) {
              gaps.add('$days days, ending $daysAgo days ago');
              break;
            }
          }
        }
      }
      expect(gaps, isEmpty);
    });
  }
}
