import '../support/test_viewport.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:open_bitcoin_tracker/api/api.dart';
import 'package:open_bitcoin_tracker/data/data.dart';
import 'package:open_bitcoin_tracker/l10n/generated/app_localizations.dart';
import 'package:open_bitcoin_tracker/screens/home/home_screen.dart';
import 'package:open_bitcoin_tracker/state/state.dart';
import 'package:open_bitcoin_tracker/theme/theme.dart';

Future<(Widget, AppStateNotifier)> _wrap(
  WidgetTester tester, {
  String? initialState,
  required VoidCallback onAddStack,
}) async {
  setTestViewport(tester, const Size(800, 1200));
  SharedPreferences.setMockInitialValues(
    initialState == null ? const {} : {'btc_tracker': initialState},
  );
  final prefs = await SharedPreferences.getInstance();
  final appNotifier = AppStateNotifier(AppStateRepository(prefs));
  final stream = KrakenStreamService();
  final ohlc = KrakenOhlcClient(
    httpGet: (_) async => (statusCode: 500, body: ''),
  );
  final cache = BtcRatesCache(prefs);
  final historyCache = BtcHistoryCache(
    directory: Directory.systemTemp.createTempSync('bt_home_empty_test_'),
  );

  final widget = MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: appNotifier),
      ChangeNotifierProvider(
        create: (ctx) => StacksLockController(app: appNotifier),
      ),
      ChangeNotifierProvider(
        create: (_) => LivePriceController(
          stream: stream,
          ohlc: ohlc,
          cache: cache,
          historyCache: historyCache,
        ),
      ),
    ],
    child: MaterialApp(
      home: HomeScreen(onAddStack: onAddStack),
      theme: AppThemes.light(),
      locale: const Locale('en', 'GB'),
      supportedLocales: const [Locale('en', 'GB'), Locale('es', 'ES')],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
    ),
  );
  return (widget, appNotifier);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'renders Add Stack button when stacks is empty and triggers callback on tap',
    (tester) async {
      var addStackTapped = false;
      final (w, app) = await _wrap(
        tester,
        onAddStack: () => addStackTapped = true,
      );

      await tester.pumpWidget(w);
      await tester.pump();

      // Verify the button with the label 'Add stack' is rendered.
      final buttonFinder = find.widgetWithText(FilledButton, 'Add stack');
      expect(buttonFinder, findsOneWidget);

      // Verify that the 'Stacks' header is not rendered when empty.
      expect(find.text('Stacks'), findsNothing);

      // Preserve the existing orange call-to-action styling.
      final button = tester.widget<FilledButton>(buttonFinder);
      expect(
        button.style?.backgroundColor?.resolve({}),
        AppColors.bitcoinOrange,
      );

      // Tap the button and verify callback triggers.
      await tester.tap(buttonFinder);
      await tester.pump();

      expect(addStackTapped, isTrue);
    },
  );
}
