import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/api/api.dart';
import 'package:open_bitcoin_tracker/data/data.dart' hide Stack;
import 'package:open_bitcoin_tracker/screens/home/header/area_chart.dart';
import 'package:open_bitcoin_tracker/screens/home/header/home_header.dart';
import 'package:open_bitcoin_tracker/widgets/rolling_number.dart';

import '../support/app_test_host.dart';
import '../support/test_viewport.dart';

const _change = r'-$1,282 (-3%)';

void main() {
  late ValueNotifier<PricePoint?> hover;

  Future<void> pumpHeader(
    WidgetTester tester, {
    Size size = const Size(400, 850),
    BtcRange range = BtcRange.d1,
    bool showChart = true,
  }) async {
    setTestViewport(tester, size);
    hover = ValueNotifier(null);
    addTearDown(hover.dispose);
    await tester.pumpWidget(
      await appTestHost(
        Scaffold(
          body: HomeHeader(
            failed: false,
            showChart: showChart,
            currentPrice: 41000,
            hover: hover,
            range: range,
            currency: Currency.usd,
            selectedCurrencies: const [Currency.usd],
            chartColor: Colors.orange,
            rangePct: -3,
            rangeAbsDiff: -1282,
            rollDirection: 1,
            showSwipeHint: false,
            currencyEverSwiped: false,
            onPriceTap: () {},
            onGraphSettingsTap: () {},
            onCurrencySwipe: (_) {},
            onDismissSwipeHint: () {},
            chartData: const [],
            chartWindowStartMs: 0,
            chartWindowEndMs: 1,
            allHistoryEmpty: false,
            usesAllHistory: range.usesAllHistory,
            loading: false,
            onRange: (_) {},
            onHover: (_) {},
            onRetry: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  for (final size in const [Size(400, 850), Size(850, 400)]) {
    testWidgets('the range change sits under the live price ($size)', (
      tester,
    ) async {
      await pumpHeader(tester, size: size, showChart: size.height > size.width);
      final change = tester.getRect(find.text(_change));
      expect(
        change.top,
        greaterThanOrEqualTo(tester.getRect(find.byType(RollingNumber)).bottom),
      );
      expect(
        change.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(AreaChart)).top),
      );
      expect(change.left, lessThan(size.width / 4));
    });
  }

  testWidgets('touching the chart swaps the range change for the time', (
    tester,
  ) async {
    await pumpHeader(tester);
    hover.value = const PricePoint(0, 40000);
    await tester.pump();
    expect(find.text(_change), findsNothing);
    hover.value = null;
    await tester.pump();
    expect(find.text(_change), findsOneWidget);
  });

  testWidgets('All and a hidden chart show no range change', (tester) async {
    await pumpHeader(tester, range: BtcRange.all);
    expect(find.text(_change), findsNothing);
    await pumpHeader(tester, showChart: false);
    expect(find.text(_change), findsNothing);
  });
}
