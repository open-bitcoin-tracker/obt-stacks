import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/api/api.dart';
import 'package:open_bitcoin_tracker/data/data.dart';
import 'package:open_bitcoin_tracker/state/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stream extends KrakenStreamService {
  bool running = false;
  @override
  void start() => running = true;
  @override
  void stop() => running = false;
}

class _Ohlc extends KrakenOhlcClient {
  final requests = <BtcRange>[];
  @override
  Future<List<HistoryPoint>?> intraday(BtcRange range) async {
    requests.add(range);
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late _Stream stream;
  late _Ohlc ohlc;
  late LivePriceController controller;

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    prefs = await SharedPreferences.getInstance();
    stream = _Stream();
    ohlc = _Ohlc();
    controller = LivePriceController(
      stream: stream,
      ohlc: ohlc,
      cache: BtcRatesCache(prefs),
      historyCache: BtcHistoryCache(),
    );
  });

  test('the price keeps streaming while visible without focus', () {
    addTearDown(controller.dispose);
    stream.start();
    controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect(stream.running, isTrue);
    controller.didChangeAppLifecycleState(AppLifecycleState.hidden);
    expect(stream.running, isFalse);
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(stream.running, isTrue);
  });

  test('the visible range is checked every minute in the foreground only', () {
    fakeAsync((async) {
      // Failing downloads, so every check retries.
      controller.setVisibleRange(BtcRange.w1);
      async.flushMicrotasks();
      expect(ohlc.requests, [BtcRange.w1]);
      async.elapse(const Duration(minutes: 1));
      expect(ohlc.requests, hasLength(2));

      controller.didChangeAppLifecycleState(AppLifecycleState.paused);
      async.elapse(const Duration(minutes: 10));
      expect(ohlc.requests, hasLength(2));

      controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
      async.flushMicrotasks();
      expect(ohlc.requests, hasLength(3));
      controller.dispose();
      async.elapse(const Duration(minutes: 10));
      expect(ohlc.requests, hasLength(3));
    });
  });
}
