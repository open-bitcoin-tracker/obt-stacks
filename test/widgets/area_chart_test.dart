import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/api/api.dart';
import 'package:open_bitcoin_tracker/screens/home/header/area_chart.dart';
import 'package:open_bitcoin_tracker/theme/theme.dart';

void main() {
  group('AreaChart Scale Fade Transition', () {
    testWidgets('fades out and fades in when toggling logScale', (
      tester,
    ) async {
      const data = [
        PricePoint(1000, 10.0),
        PricePoint(2000, 100.0),
        PricePoint(3000, 1000.0),
      ];

      // Pump AreaChart initially with logScale = false.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.light(),
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 200,
              child: AreaChart(
                data: data,
                windowStartMs: 1000,
                windowEndMs: 3000,
                color: Colors.orange,
                logScale: false,
                rangeKey: 'key',
                onHover: (_) {},
              ),
            ),
          ),
        ),
      );

      // Verify that initially the Opacity widget is at 1.0.
      Finder opacityFinder = find.byType(Opacity);
      expect(opacityFinder, findsOneWidget);
      Opacity opacityWidget = tester.widget<Opacity>(opacityFinder);
      expect(opacityWidget.opacity, 1.0);

      // Now toggle logScale.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.light(),
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 200,
              child: AreaChart(
                data: data,
                windowStartMs: 1000,
                windowEndMs: 3000,
                color: Colors.orange,
                logScale: true, // Toggled!
                rangeKey: 'key',
                onHover: (_) {},
              ),
            ),
          ),
        ),
      );

      // Pump 150ms. Opacity should decrease to 0.0.
      await tester.pump(const Duration(milliseconds: 150));
      opacityWidget = tester.widget<Opacity>(find.byType(Opacity));
      expect(opacityWidget.opacity, 0.0);

      // Pump to trigger the status listener microtask, rebuild and start forward().
      await tester.pump();
      await tester.pump();

      // Pump to complete the fade-in.
      await tester.pumpAndSettle();
      opacityWidget = tester.widget<Opacity>(find.byType(Opacity));
      expect(opacityWidget.opacity, 1.0);
    });
  });

  group('AreaChart high and low labels', () {
    Widget host({
      required Object rangeKey,
      required int start,
      String Function(double)? format,
    }) => MaterialApp(
      theme: AppThemes.light(),
      home: Scaffold(
        body: SizedBox(
          width: 300,
          height: 200,
          child: AreaChart(
            data: const [
              PricePoint(1000, 40),
              PricePoint(2000, 90),
              PricePoint(3000, 10),
              PricePoint(4000, 60),
              PricePoint(5000, 5),
            ],
            windowStartMs: start,
            windowEndMs: 4000,
            color: Colors.orange,
            logScale: false,
            rangeKey: rangeKey,
            onHover: (_) {},
            formatLabel: format,
            showHighLow: true,
          ),
        ),
      ),
    );

    Finder labels() => find.byWidgetPredicate(
      (w) =>
          w is CustomPaint &&
          w.painter.runtimeType.toString() == '_LabelsPainter',
    );

    double labelOpacity(WidgetTester tester) => tester
        .widget<AnimatedOpacity>(
          find.ancestor(of: labels(), matching: find.byType(AnimatedOpacity)),
        )
        .opacity;

    testWidgets('labels only the visible window, and only when asked', (
      tester,
    ) async {
      await tester.pumpWidget(host(rangeKey: 'a', start: 1000));
      expect(labels(), findsNothing);

      final formatted = <double>[];
      await tester.pumpWidget(
        host(
          rangeKey: 'a',
          start: 1000,
          format: (p) {
            formatted.add(p);
            return '\$$p';
          },
        ),
      );
      expect(labels(), findsOneWidget);
      expect(labelOpacity(tester), 1);
      // The start is 40; 5 at t=5000 sits outside the window, so the low is 10.
      expect(formatted.toSet(), {40.0, 90.0, 10.0});
    });

    testWidgets('hides while the range zooms, then relabels', (tester) async {
      final formatted = <double>[];
      String format(double p) {
        formatted.add(p);
        return '\$$p';
      }

      await tester.pumpWidget(host(rangeKey: 'a', start: 1000, format: format));
      formatted.clear();
      await tester.pumpWidget(host(rangeKey: 'b', start: 3000, format: format));
      await tester.pump(const Duration(milliseconds: 100));
      expect(labelOpacity(tester), 0);
      expect(formatted, isEmpty);

      await tester.pumpAndSettle();
      expect(labelOpacity(tester), 1);
      // The range opens at its low, 10, which the start label then gives.
      expect(formatted.toSet(), {60.0, 10.0});
    });
  });

  testWidgets('labelled and touched points stay on a simplified line', (
    tester,
  ) async {
    final data = [
      for (var i = 0; i < 3000; i++) PricePoint(i * 1000, 100.0 + i % 5),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemes.light(),
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            height: 200,
            child: AreaChart(
              data: data,
              windowStartMs: 1001000,
              windowEndMs: 2999000,
              color: Colors.orange,
              logScale: false,
              rangeKey: 'key',
              onHover: (_) {},
              formatLabel: (p) => '$p',
              showHighLow: true,
            ),
          ),
        ),
      ),
    );
    final finger = await tester.startGesture(const Offset(150, 100));
    await tester.pump();
    final plot = tester.widget<AreaChartPlot>(find.byType(AreaChartPlot));
    expect(plot.line.length, lessThan(400));
    // The start, the first high (104) and low (100) after it, and the touch.
    for (final index in [1001, 1004, 1005, plot.selectedIndex!]) {
      expect(plot.line, contains(plot.spots[index]));
    }
    await finger.up();
    await tester.pump();
  });

  group('AreaChart touches', () {
    PricePoint? hovered;

    // A hundred prices 3px apart, with the high at 30 and the low at 70.
    Future<void> pump(WidgetTester tester, {bool showHighLow = true}) =>
        tester.pumpWidget(
          MaterialApp(
            theme: AppThemes.light(),
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 338,
                height: 200,
                child: AreaChart(
                  data: [
                    for (var i = 0; i <= 100; i++)
                      PricePoint(i * 1000, switch (i) {
                        30 => 200,
                        70 => 50,
                        _ => 100.0 + i % 3,
                      }),
                  ],
                  windowStartMs: 0,
                  windowEndMs: 100000,
                  color: Colors.orange,
                  logScale: false,
                  rangeKey: 'key',
                  onHover: (point) => hovered = point,
                  formatLabel: (p) => '\$p',
                  showHighLow: showHighLow,
                ),
              ),
            ),
          ),
        );

    Offset at(num index) => Offset(14 + index * 3.0, 100);

    Finder painters(String type) => find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter.runtimeType.toString() == type,
    );

    // Circles painted by the big dots: two each, plus any waves.
    int circles(WidgetTester tester) {
      final canvas = TestRecordingCanvas();
      for (final paint in tester.widgetList<CustomPaint>(
        painters('_RipplePainter'),
      )) {
        paint.painter!.paint(canvas, const Size(300, 200));
      }
      return canvas.invocations
          .where((call) => call.invocation.memberName == #drawCircle)
          .length;
    }

    testWidgets('land on the high and low from nearby', (tester) async {
      await pump(tester);
      final finger = await tester.startGesture(at(26.5));
      expect(hovered!.t, 30000);
      await finger.moveTo(at(25));
      expect(hovered!.t, 25000);
      await finger.moveTo(at(73));
      expect(hovered!.t, 70000);
      await finger.moveTo(at(75));
      expect(hovered!.t, 75000);
      await finger.up();
      await tester.pump();
    });

    testWidgets('follow the finger exactly without high and low', (
      tester,
    ) async {
      await pump(tester, showHighLow: false);
      final finger = await tester.startGesture(at(28));
      expect(hovered!.t, 28000);
      await finger.up();
      await tester.pump();
    });

    testWidgets('keep a small dot on the latest price', (tester) async {
      await pump(tester);
      expect(painters('_LatestDotPainter'), findsNothing);
      final a = await tester.startGesture(at(10), pointer: 1);
      await tester.pump();
      expect(painters('_LatestDotPainter'), findsOneWidget);
      final b = await tester.startGesture(at(50), pointer: 2);
      await tester.pump();
      expect(painters('_LatestDotPainter'), findsOneWidget);
      await a.up();
      await b.up();
      await tester.pump();
      expect(painters('_LatestDotPainter'), findsNothing);
    });

    testWidgets('fade the line up to one finger, and outside two', (
      tester,
    ) async {
      await pump(tester);
      // How visible each drawn piece of the line is, and where it spans.
      List<(double, int, int)> pieces() {
        final paint = tester.widget<CustomPaint>(painters('_LinePainter'));
        final canvas = TestRecordingCanvas();
        paint.painter!.paint(canvas, const Size(300, 200));
        return [
          for (final call in canvas.invocations)
            if (call.invocation.memberName == #drawPath)
              if (call.invocation.positionalArguments case [
                final Path path,
                final Paint paint,
              ] when paint.strokeWidth == AreaChartPlot.lineWidth)
                (
                  (paint.color.a * 100).round() / 100,
                  path.getBounds().left.round(),
                  path.getBounds().right.round(),
                ),
        ];
      }

      expect(pieces(), [(1.0, 0, 300)]);
      final a = await tester.startGesture(at(10), pointer: 1);
      await tester.pump();
      expect(pieces(), [(0.35, 0, 30), (1.0, 30, 300)]);
      final b = await tester.startGesture(at(50), pointer: 2);
      await tester.pump();
      expect(pieces(), [(0.35, 0, 30), (1.0, 30, 150), (0.35, 150, 300)]);
      await b.up();
      // Nothing comes before the first point, or after the latest.
      await a.moveTo(at(0));
      await tester.pump();
      expect(pieces(), [(1.0, 0, 300)]);
      await a.moveTo(at(100));
      await tester.pump();
      expect(pieces(), [(0.35, 0, 300)]);
      await a.up();
      await tester.pump();
      expect(pieces(), [(1.0, 0, 300)]);
    });

    testWidgets('send out waves under one finger, never two', (tester) async {
      await pump(tester);
      final a = await tester.startGesture(at(10), pointer: 1);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(circles(tester), greaterThan(2));

      // On two points, and with both fingers on the same one.
      final b = await tester.startGesture(at(50), pointer: 2);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(circles(tester), 4);
      await b.moveTo(at(10));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(circles(tester), 2);

      await b.up();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(circles(tester), greaterThan(2));
      await a.up();
      await tester.pump();
    });
  });

  group('AreaChart start label', () {
    // Where the start's price is painted for prices a second apart, or null.
    Future<Offset?> startLabel(WidgetTester tester, List<double> prices) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.light(),
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 338,
              height: 200,
              child: AreaChart(
                data: [
                  for (final (i, price) in prices.indexed)
                    PricePoint(i * 1000, price),
                ],
                windowStartMs: 0,
                windowEndMs: (prices.length - 1) * 1000,
                color: Colors.orange,
                logScale: false,
                rangeKey: 'key',
                onHover: (_) {},
                formatLabel: (_) => '\$100',
              ),
            ),
          ),
        ),
      );
      final painter = tester
          .widget<CustomPaint>(
            find.byWidgetPredicate(
              (w) =>
                  w is CustomPaint &&
                  w.painter.runtimeType.toString() == '_LabelsPainter',
            ),
          )
          .painter!;
      final canvas = TestRecordingCanvas();
      painter.paint(canvas, const Size(300, 200));
      final texts = canvas.invocations.where(
        (call) => call.invocation.memberName == #drawParagraph,
      );
      // The start's dot shows only along with its price.
      final dots = canvas.invocations.where(
        (call) => call.invocation.memberName == #drawCircle,
      );
      expect(dots.length, texts.length);
      return texts.isEmpty
          ? null
          : texts.single.invocation.positionalArguments[1] as Offset;
    }

    testWidgets('sits on the side the curve leaves free', (tester) async {
      // 50 plots 104 down, given the room kept for the high and low.
      final below = await startLabel(tester, [50, 100, 100, 0, 0, 0]);
      expect(below!.dy, greaterThan(104));
      final above = await startLabel(tester, [50, 0, 0, 100, 100, 100]);
      expect(above!.dy + 13, lessThan(104));
    });

    testWidgets('keeps clear of the top when the range opens at its high', (
      tester,
    ) async {
      final label = await startLabel(tester, [100, 50, 40, 0, 20, 30]);
      expect(label!.dy, greaterThanOrEqualTo(11));
    });

    testWidgets('moves out past a curve that wobbles around it', (
      tester,
    ) async {
      final label = await startLabel(tester, [
        50,
        for (var i = 0; i < 60; i++) i.isEven ? 60 : 40,
        100,
        0,
      ]);
      // The wobble spans about 90 to 118, more than the usual 7px gap.
      expect(label, isNotNull);
      expect(label!.dy + 13 < 90 || label.dy > 118, isTrue);
    });

    testWidgets('is left out when the curve fills the space', (tester) async {
      final label = await startLabel(tester, [
        50,
        for (var i = 0; i < 60; i++) i.isEven ? 100 : 0,
      ]);
      expect(label, isNull);
    });
  });

  group('AreaChart left edge', () {
    const data = [
      PricePoint(0, 50),
      PricePoint(1000, 50),
      PricePoint(2000, 50),
      PricePoint(3000, 90),
      PricePoint(4000, 10),
    ];

    Future<ByteData> pumpAndRaster(
      WidgetTester tester, {
      required int start,
      ValueChanged<PricePoint?>? onHover,
    }) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.light(),
          home: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 300,
                height: 200,
                child: AreaChart(
                  data: data,
                  windowStartMs: start,
                  windowEndMs: 4000,
                  color: const Color(0xFFFF0000),
                  logScale: false,
                  rangeKey: 'key',
                  onHover: onHover ?? (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      return (await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final bytes = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        image.dispose();
        return bytes!;
      }))!;
    }

    // Strongest ink in pixel column [x].
    int ink(ByteData pixels, int x) {
      var most = 0;
      for (var y = 0; y < 200; y++) {
        final alpha = pixels.getUint8((y * 300 + x) * 4 + 3);
        if (alpha > most) most = alpha;
      }
      return most;
    }

    // With earlier prices, without any, and when the window opens between two.
    for (final (start, first) in [(1000, 14), (0, 14), (500, 50)]) {
      testWidgets('the line starts at the first price since $start', (
        tester,
      ) async {
        final pixels = await pumpAndRaster(tester, start: start);
        for (var x = 0; x < first - 2; x++) {
          expect(ink(pixels, x), 0, reason: 'column $x');
        }
        expect(ink(pixels, first + 3), greaterThan(150));
      });
    }

    testWidgets('touching it selects the start, not an earlier price', (
      tester,
    ) async {
      final selections = <PricePoint?>[];
      await pumpAndRaster(tester, start: 1000, onHover: selections.add);
      final gesture = await tester.startGesture(const Offset(1, 100));
      await tester.pump();
      expect(selections.last, data[1]);
      await gesture.up();
      await tester.pump();
    });

    testWidgets('nothing is painted under the line', (tester) async {
      final pixels = await pumpAndRaster(tester, start: 1000);
      // The line is level at 50, half way down, between t=1000 and t=2000.
      for (final y in [90, 110, 150, 199]) {
        expect(pixels.getUint8((y * 300 + 40) * 4 + 3), 0);
      }
    });
  });
}
