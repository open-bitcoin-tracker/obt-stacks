import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/api/api.dart';
import 'package:open_bitcoin_tracker/data/data.dart' hide Stack;
import 'package:open_bitcoin_tracker/screens/home/header/area_chart.dart';
import 'package:open_bitcoin_tracker/screens/home/header/home_header.dart';
import 'package:open_bitcoin_tracker/state/state.dart';
import 'package:provider/provider.dart';

import '../support/app_test_host.dart';
import '../support/test_viewport.dart';

const _day = 86400000;
const _hint = 'Use two fingers to measure a change.';

// 15 January to 26 March 2025, noon UTC so the day holds in any time zone.
final _start = DateTime.utc(2025, 1, 15, 12).millisecondsSinceEpoch;
final _data = [
  PricePoint(_start, 80000),
  PricePoint(_start + 10 * _day, 100000),
  PricePoint(_start + 51 * _day, 78000),
  PricePoint(_start + 70 * _day, 90000),
];

void main() {
  late List<PriceSpan?> spans;

  Future<void> pumpHeader(WidgetTester tester, {List<PricePoint>? data}) async {
    setTestViewport(tester, const Size(400, 850));
    final points = data ?? _data;
    final hover = ValueNotifier<PricePoint?>(null);
    final measure = ValueNotifier<PriceSpan?>(null);
    addTearDown(hover.dispose);
    addTearDown(measure.dispose);
    spans = [];
    await tester.pumpWidget(
      await appTestHost(
        Scaffold(
          body: Builder(
            builder: (context) => HomeHeader(
              failed: false,
              showChart: true,
              currentPrice: points.last.price,
              hover: hover,
              measure: measure,
              range: BtcRange.m3,
              currency: Currency.usd,
              selectedCurrencies: const [Currency.usd],
              chartColor: Colors.orange,
              rangePct: 12.5,
              rangeAbsDiff: 10000,
              rollDirection: 1,
              showSwipeHint: false,
              currencyEverSwiped: false,
              onPriceTap: () {},
              onGraphSettingsTap: () {},
              onCurrencySwipe: (_) {},
              onDismissSwipeHint: () {},
              chartData: points,
              chartWindowStartMs: points.first.t,
              chartWindowEndMs: points.last.t,
              allHistoryEmpty: false,
              usesAllHistory: true,
              loading: false,
              onRange: (_) {},
              onHover: (point) => hover.value = point,
              onMeasure: (span) {
                spans.add(span);
                measure.value = span;
                if (span != null) {
                  context.read<AppStateNotifier>().dismissMeasureHint();
                }
              },
              onRetry: () {},
            ),
          ),
        ),
        initialState: '{"swipeChipHintDismissed":true}',
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  // The screen position of the point at [index], given the chart's side insets.
  Offset at(WidgetTester tester, int index) {
    final chart = tester.getRect(find.byType(AreaChart));
    final share = (_data[index].t - _start) / (_data.last.t - _start);
    return Offset(chart.left + 14 + (chart.width - 38) * share, chart.top + 60);
  }

  testWidgets('one finger shows the change since that point', (tester) async {
    await pumpHeader(tester);
    final finger = await tester.startGesture(at(tester, 1));
    await tester.pump();
    expect(find.text('January 25 · -10% since'), findsOneWidget);
    await finger.moveTo(at(tester, 3));
    await tester.pump();
    expect(find.text('March 26'), findsOneWidget);
    await finger.up();
    await tester.pump();
    expect(find.text(r'+$10,000 (+13%)'), findsOneWidget);
    expect(spans, isEmpty);
  });

  testWidgets('two fingers measure between their points in time order', (
    tester,
  ) async {
    await pumpHeader(tester);
    final late = await tester.startGesture(at(tester, 2), pointer: 1);
    final early = await tester.startGesture(at(tester, 1), pointer: 2);
    await tester.pump();
    expect(find.text(r'-$22,000 (-22%) in 41 days'), findsOneWidget);
    expect(spans.last, (from: _data[1], to: _data[2]));
    final plot = tester.widget<AreaChartPlot>(find.byType(AreaChartPlot));
    expect((plot.measureIndex, plot.selectedIndex), (1, 2));

    // Fingers may cross; the measure still reads forwards in time.
    await early.moveTo(at(tester, 3));
    await tester.pump();
    expect(spans.last, (from: _data[2], to: _data[3]));

    // Lifting one finger goes back to following the other.
    await early.up();
    await tester.pump();
    expect(spans.last, isNull);
    expect(find.text('March 7 · +15% since'), findsOneWidget);
    await late.up();
    await tester.pump();
    expect(find.text(r'+$10,000 (+13%)'), findsOneWidget);
  });

  testWidgets('two fingers on one point measure nothing', (tester) async {
    await pumpHeader(tester);
    final a = await tester.startGesture(at(tester, 1), pointer: 1);
    final b = await tester.startGesture(
      at(tester, 1) + const Offset(3, 40),
      pointer: 2,
    );
    await tester.pump();
    expect(spans, isEmpty);
    expect(find.text('January 25 · -10% since'), findsOneWidget);
    await a.up();
    await b.up();
    await tester.pump();
  });

  for (final (minutes, text) in [
    (15, 'in 15 minutes'),
    (60, 'in 1 hour'),
    (47 * 60, 'in 47 hours'),
    (1460 * 1440, 'in 1,460 days'),
  ]) {
    testWidgets('a measure reads "$text"', (tester) async {
      await pumpHeader(
        tester,
        data: [
          PricePoint(_start, 100),
          PricePoint(_start + minutes * 60000, 110),
        ],
      );
      final a = await tester.startGesture(at(tester, 0), pointer: 1);
      final b = await tester.startGesture(at(tester, 3), pointer: 2);
      await tester.pump();
      expect(find.text('+\$10 (+10%) $text'), findsOneWidget);
      await a.up();
      await b.up();
      await tester.pump();
    });
  }

  testWidgets('the hint shows for one touch, or until used', (tester) async {
    await pumpHeader(tester);
    expect(find.text(_hint), findsNothing);
    var finger = await tester.startGesture(at(tester, 1));
    await tester.pump();
    expect(find.text(_hint), findsOneWidget);
    await finger.up();
    await tester.pump();
    expect(find.text(_hint), findsNothing);
    finger = await tester.startGesture(at(tester, 1));
    await tester.pump();
    expect(find.text(_hint), findsNothing);
    final second = await tester.startGesture(at(tester, 2), pointer: 9);
    await tester.pump();
    final app = tester
        .element(find.byType(HomeHeader))
        .read<AppStateNotifier>();
    expect(app.measureHintDismissed, isTrue);
    await finger.up();
    await second.up();
    await tester.pump();
  });
}
