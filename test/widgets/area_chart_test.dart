import 'package:flutter/material.dart';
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
}
