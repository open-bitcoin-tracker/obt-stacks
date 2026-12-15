import 'dart:async';

import 'package:open_bitcoin_tracker/screens/home/header/area_chart.dart';

// The chart's resting dot sends out waves for as long as it is on screen,
// which would keep pumpAndSettle from ever settling.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  AreaChart.restingWaves = false;
  await testMain();
}
