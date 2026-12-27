import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/screens/home/home_screen.dart';
import 'package:open_bitcoin_tracker/services/apk_release.dart';
import 'package:open_bitcoin_tracker/state/state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_test_host.dart';
import '../support/test_viewport.dart';

void main() {
  const channel = MethodChannel('com.openbitcointracker.app/platform_device');
  const banner = 'New version 1.11.0';
  late List<Object?> opened;

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<ApkUpdateController> pumpHome(WidgetTester tester) async {
    setTestViewport(tester, const Size(320, 700));
    opened = [];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAppVersion') return '1.10.0';
      if (call.method == 'openExternalUrl') {
        opened.add((call.arguments as Map)['url']);
        return true;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final host = await appTestHost(HomeScreen(onAddStack: () {}));
    final updates = ApkUpdateController(
      await SharedPreferences.getInstance(),
      fetch: () async => const ApkRelease('1.11.0'),
    );
    addTearDown(updates.dispose);
    // Above the navigator, as in AppProviders, so pushed screens see it too.
    await tester.pumpWidget(
      ChangeNotifierProvider.value(value: updates, child: host),
    );
    await updates.start();
    // The home screen measures its header before settling into its layout.
    await settle(tester);
    return updates;
  }

  testWidgets('Download opens the APK and puts the banner away', (
    tester,
  ) async {
    await pumpHome(tester);
    expect(find.text(banner), findsOneWidget);
    await tester.tap(find.text('Download'));
    await tester.pump();
    expect(opened, [apkReleaseUrl('1.11.0')]);
    expect(find.text(banner), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the banner can be dismissed without downloading', (
    tester,
  ) async {
    await pumpHome(tester);
    await tester.tap(find.byTooltip('Dismiss update notice'));
    await tester.pump();
    expect(find.text(banner), findsNothing);
    expect(opened, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('after dismissing, the menu and About still offer the update', (
    tester,
  ) async {
    (await pumpHome(tester)).dismissBanner();
    await tester.pump();
    expect(find.text(banner), findsNothing);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await settle(tester);
    expect(find.text('Update'), findsOneWidget);
    await tester.tap(
      find.ancestor(
        of: find.text('About'),
        matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
      ),
    );
    // The menu closes, then the About screen opens.
    await settle(tester);
    await settle(tester);
    await tester.tap(find.text('Download OBT Stacks 1.11.0'));
    await tester.pump();
    expect(opened, [apkReleaseUrl('1.11.0')]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
