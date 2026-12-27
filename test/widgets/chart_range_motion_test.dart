import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/api/api.dart';
import 'package:open_bitcoin_tracker/screens/home/header/area_chart.dart';

const daily = [
  PricePoint(0, 1),
  PricePoint(1000, 120),
  PricePoint(2000, 110),
  PricePoint(3000, 102),
];
const fine = [
  PricePoint(1500, 98),
  PricePoint(1800, 100),
  PricePoint(2200, 105),
  PricePoint(2600, 99),
  PricePoint(3000, 102),
];
const coarse = [
  PricePoint(500, 50),
  PricePoint(1700, 180),
  PricePoint(2500, 70),
  PricePoint(3500, 103),
];

// Every time in [daily] or [fine].
const union = [0, 1000, 1500, 1800, 2000, 2200, 2600, 3000];

Future<void> showChart(
  WidgetTester tester, {
  List<PricePoint> data = daily,
  String range = 'all',
  bool logScale = false,
  bool reducedMotion = false,
  bool selectionEnabled = true,
  ValueChanged<PricePoint?>? onHover,
  int? start,
  int? end,
}) => tester.pumpWidget(
  MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(800, 600),
        disableAnimations: reducedMotion,
      ),
      child: Scaffold(
        body: SizedBox(
          width: 400,
          height: 200,
          child: AreaChart(
            data: data,
            windowStartMs: start ?? (data.isEmpty ? 0 : data.first.t),
            windowEndMs: end ?? (data.isEmpty ? 1 : data.last.t),
            color: Colors.orange,
            logScale: logScale,
            rangeKey: range,
            selectionEnabled: selectionEnabled,
            onHover: onHover ?? (_) {},
          ),
        ),
      ),
    ),
  ),
);

AreaChartPlot frame(WidgetTester tester) =>
    tester.widget<AreaChartPlot>(find.byType(AreaChartPlot));
List<double> camera(AreaChartPlot chart) => [
  chart.camera.start,
  chart.camera.end,
  chart.camera.bottom,
  chart.camera.top,
];
List<double> times(AreaChartPlot chart) => chart.line.map((s) => s.x).toList();
double opacity(WidgetTester tester) =>
    tester.widget<Opacity>(find.byType(Opacity)).opacity;

void main() {
  for (final logarithmic in [false, true]) {
    testWidgets('intraday to daily preserves detail ($logarithmic)', (
      tester,
    ) async {
      await showChart(tester, data: fine, range: 'day', logScale: logarithmic);
      final original = frame(tester);
      await showChart(tester, logScale: logarithmic);
      expect(camera(frame(tester)), camera(original));
      // Both lines' points, with the outgoing one's shape still in place.
      expect(times(frame(tester)), union);
      expect(frame(tester).line, containsAllInOrder(original.line));
      expect(
        frame(tester).line.singleWhere((s) => s.x == 2000).y,
        closeTo((original.line[1].y + original.line[2].y) / 2, 1e-7),
      );
      expect(opacity(tester), 1);
      await tester.pump(const Duration(milliseconds: 150));
      final t = Curves.easeInOutCubic.transform(1 / 3);
      expect(frame(tester).camera.start, closeTo(1500 * (1 - t), 1e-7));
      final low = logarithmic ? 0.0 : 1.0;
      final high = logarithmic ? math.log(120) / math.ln10 : 120.0;
      final bottom = low - (high - low) * .05;
      final top = high + (high - low) * .05;
      expect(
        frame(tester).camera.bottom,
        closeTo(
          original.camera.bottom + (bottom - original.camera.bottom) * t,
          1e-7,
        ),
      );
      expect(
        frame(tester).camera.top,
        closeTo(original.camera.top + (top - original.camera.top) * t, 1e-7),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(times(frame(tester)), daily.map((p) => p.t.toDouble()).toList());
      expect(frame(tester).camera.start, 0);
      expect(opacity(tester), 1);
    });
  }

  testWidgets(
    'zooming between candle sizes draws the points of both until it settles',
    (tester) async {
      await showChart(tester, data: fine, range: 'day');
      await showChart(tester, data: coarse, range: 'week');
      const both = [500, 1500, 1700, 1800, 2200, 2500, 2600, 3000, 3500];
      expect(times(frame(tester)), both);
      await tester.pump(const Duration(milliseconds: 200));
      expect(times(frame(tester)), both);
      await tester.pump(const Duration(milliseconds: 249));
      expect(times(frame(tester)), both);
      await tester.pump(const Duration(milliseconds: 1));
      expect(times(frame(tester)), [500, 1700, 2500, 3500]);
      expect(
        coarse.length,
        4,
      ); // Transition geometry did not mutate actual data.
    },
  );

  testWidgets('zoom-in reaches the incoming curve by 450 ms, without a jump', (
    tester,
  ) async {
    await showChart(tester);
    await showChart(tester, data: fine, range: 'day');
    await tester.pump(const Duration(milliseconds: 449));
    expect(times(frame(tester)), union);
    for (final point in fine) {
      expect(
        frame(tester).line.singleWhere((s) => s.x == point.t).y,
        closeTo(point.price, .01),
      );
    }
    expect(opacity(tester), 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(times(frame(tester)), [1500, 1800, 2200, 2600, 3000]);
  });

  testWidgets('interrupted zoom continues from every displayed camera bound', (
    tester,
  ) async {
    await showChart(tester);
    await showChart(tester, data: fine, range: 'day');
    await tester.pump(const Duration(milliseconds: 150));
    final interrupted = camera(frame(tester));
    final line = frame(tester).line;
    await showChart(tester, data: coarse, range: 'week');
    expect(camera(frame(tester)), interrupted);
    // The line as it stood, not the range it was heading for.
    expect(frame(tester).line, containsAllInOrder(line));
    await tester.pump(const Duration(milliseconds: 450));
    expect(times(frame(tester)), [500, 1700, 2500, 3500]);
    expect(frame(tester).camera.start, 500);
    expect(frame(tester).camera.end, 3500);
  });

  testWidgets(
    'interrupted cross-resolution zoom retains the displayed detail',
    (tester) async {
      await showChart(tester, data: fine, range: 'day');
      await showChart(tester);
      await tester.pump(const Duration(milliseconds: 150));
      final interrupted = camera(frame(tester));
      final displayedTimes = times(frame(tester));
      await showChart(tester, data: fine, range: 'day');
      expect(camera(frame(tester)), interrupted);
      expect(times(frame(tester)), displayedTimes);
      await tester.pump(const Duration(milliseconds: 450));
      expect(times(frame(tester)), [1500, 1800, 2200, 2600, 3000]);
    },
  );

  testWidgets('ticks and rebuilds update targets without resetting the clock', (
    tester,
  ) async {
    await showChart(tester);
    await showChart(tester, data: fine, range: 'day');
    await tester.pump(const Duration(milliseconds: 150));
    final updated = [...fine.take(4), const PricePoint(3100, 104)];
    await showChart(tester, data: updated, range: 'day');
    await tester.pump(const Duration(milliseconds: 300));
    expect(frame(tester).camera.start, 1500);
    expect(frame(tester).camera.end, 3100);
    expect(times(frame(tester)), [1500, 1800, 2200, 2600, 3100]);
    await showChart(
      tester,
      data: updated,
      range: 'day',
      start: 1600,
      end: 3200,
    );
    expect(
      frame(tester).camera.start,
      1600,
    ); // No transition on ordinary rebuilds.
    expect(frame(tester).camera.end, 3200);
  });

  testWidgets(
    'uncached range retains outgoing camera and animates on arrival',
    (tester) async {
      await showChart(tester);
      final original = frame(tester);
      await showChart(
        tester,
        data: const [],
        range: 'day',
        selectionEnabled: false,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(camera(frame(tester)), camera(original));
      expect(times(frame(tester)), times(original));
      expect(opacity(tester), 1);
      await showChart(tester, data: fine, range: 'day');
      expect(camera(frame(tester)), camera(original));
      await tester.pump(const Duration(milliseconds: 450));
      expect(times(frame(tester)), [1500, 1800, 2200, 2600, 3000]);
    },
  );

  testWidgets('scale geometry changes only between the two 150 ms fades', (
    tester,
  ) async {
    await showChart(tester);
    final original = camera(frame(tester));
    await showChart(tester, logScale: true);
    await tester.pump(const Duration(milliseconds: 75));
    expect(camera(frame(tester)), original);
    expect(opacity(tester), closeTo(.5, 1e-7));
    await tester.pump(const Duration(milliseconds: 75));
    expect(opacity(tester), 0);
    expect(frame(tester).spots.first.y, 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(opacity(tester), closeTo(.5, 1e-7));
    await tester.pump(const Duration(milliseconds: 75));
    expect(opacity(tester), 1);
  });

  testWidgets(
    'rapid scale toggles and ranges during fade settle on latest data',
    (tester) async {
      await showChart(tester);
      await showChart(tester, logScale: true);
      await tester.pump(const Duration(milliseconds: 75));
      final before = opacity(tester);
      expect(before, closeTo(.5, 1e-7));
      await showChart(tester, data: fine, range: 'day');
      expect(opacity(tester), before);
      await tester.pumpAndSettle();
      expect(opacity(tester), 1);
      expect(frame(tester).spots.first.y, 98);
      expect(times(frame(tester)), [1500, 1800, 2200, 2600, 3000]);
    },
  );

  testWidgets('reduced motion settles zooms and scale changes immediately', (
    tester,
  ) async {
    await showChart(tester);
    await showChart(tester, data: fine, range: 'day');
    await tester.pump(const Duration(milliseconds: 150));
    await showChart(tester, data: fine, range: 'day', reducedMotion: true);
    expect(frame(tester).camera.start, 1500);
    expect(times(frame(tester)), [1500, 1800, 2200, 2600, 3000]);
    await showChart(tester, logScale: true, reducedMotion: true);
    expect(opacity(tester), 1);
    expect(frame(tester).spots[1].y, closeTo(math.log(120) / math.ln10, 1e-7));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets(
    'scrubbing selects real target samples and is suppressed in motion',
    (tester) async {
      final selections = <PricePoint?>[];
      await showChart(
        tester,
        data: fine,
        range: 'day',
        onHover: selections.add,
      );
      final position =
          tester.getTopLeft(find.byType(AreaChart)) + const Offset(120, 100);
      var gesture = await tester.startGesture(position);
      await tester.pump();
      expect(selections.last, fine[1]);
      await gesture.up();
      await showChart(tester, onHover: selections.add);
      gesture = await tester.startGesture(position);
      await tester.pump();
      expect(selections.last, isNull);
      expect(frame(tester).selectedIndex, isNull);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 450));
      gesture = await tester.startGesture(position);
      await tester.pump();
      expect(
        selections.last,
        daily[1],
      ); // No held intraday sample can be selected.
      await gesture.moveBy(const Offset(260, 0));
      await tester.pump();
      expect(selections.last, daily.last);
      await gesture.up();
    },
  );

  testWidgets('a long zoom glides without re-choosing its points', (
    tester,
  ) async {
    final random = math.Random(1);
    var price = 100.0;
    final data = [
      for (var i = 0; i < 4000; i++)
        PricePoint(i * 1000, price += random.nextDouble() * 4 - 2),
    ];
    await showChart(tester, data: data, range: 'year', start: 3600000);
    await showChart(tester, data: data);
    final points = times(frame(tester));
    final from = frame(tester).line;
    var last = from;
    for (var ms = 16; ms < 450; ms += 16) {
      await tester.pump(const Duration(milliseconds: 16));
      final line = frame(tester).line;
      expect(times(frame(tester)), points);
      last = line;
    }
    // Each point heads one way: the end lies on the far side of every frame.
    await tester.pump(const Duration(milliseconds: 16));
    final settled = {for (final s in frame(tester).line) s.x: s.y};
    for (var i = 0; i < points.length; i++) {
      final end = settled[points[i]];
      if (end == null) continue;
      expect(
        (end - last[i].y).abs(),
        lessThanOrEqualTo((end - from[i].y).abs() + 1e-9),
      );
    }
  });

  testWidgets('changing the scale mid-zoom fades the line out as it stands', (
    tester,
  ) async {
    final data = [
      for (var i = 0; i < 4000; i++)
        PricePoint(i * 1000, 100 + 50 * math.sin(i * i / 900)),
    ];
    await showChart(tester, data: data, range: 'year', start: 3600000);
    await showChart(tester, data: data);
    await tester.pump(const Duration(milliseconds: 200));
    final line = frame(tester).line;
    final bounds = camera(frame(tester));
    await showChart(tester, data: data, logScale: true);
    await tester.pump(const Duration(milliseconds: 75));
    expect(opacity(tester), closeTo(.5, 1e-7));
    expect(camera(frame(tester)), bounds);
    expect(frame(tester).line, line);
    await tester.pumpAndSettle();
    expect(frame(tester).line.first.y, closeTo(2, 1e-7));
  });
}
