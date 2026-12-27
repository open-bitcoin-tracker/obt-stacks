import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/services/apk_release.dart';
import 'package:open_bitcoin_tracker/state/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late DateTime now;
  late ApkRelease? latest;
  late int fetches;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2027);
    latest = const ApkRelease('1.11.0');
    fetches = 0;
  });

  Future<ApkUpdateController> open({String installed = '1.10.0'}) async {
    final controller = ApkUpdateController(
      prefs,
      fetch: () async {
        fetches++;
        return latest;
      },
      installedVersion: () async => installed,
      now: () => now,
    );
    addTearDown(controller.dispose);
    await controller.start();
    return controller;
  }

  test('even a patch release shows the banner right away', () async {
    latest = const ApkRelease('1.10.1');
    final updates = await open();
    expect(updates.available?.version, '1.10.1');
    expect(updates.shouldShowBanner, isTrue);
  });

  test('dismissing lasts until the next release', () async {
    (await open()).dismissBanner();
    now = now.add(const Duration(days: 30));
    final updates = await open();
    expect(updates.available?.version, '1.11.0');
    expect(updates.shouldShowBanner, isFalse);
    now = now.add(const Duration(days: 1));
    latest = const ApkRelease('1.11.1');
    await updates.checkIfDue();
    expect(updates.shouldShowBanner, isTrue);
  });

  test(
    'checks every 12 hours, and retries failures after 15 minutes',
    () async {
      latest = null;
      final updates = await open();
      expect(fetches, 1);
      now = now.add(const Duration(minutes: 14));
      await updates.checkIfDue();
      expect(fetches, 1);
      now = now.add(const Duration(minutes: 1));
      latest = const ApkRelease('1.11.0');
      await updates.checkIfDue();
      expect(fetches, 2);
      now = now.add(const Duration(hours: 11));
      updates.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(fetches, 2);
      now = now.add(const Duration(hours: 1));
      updates.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(fetches, 3);
    },
  );

  test('what was known survives a restart and failed checks', () async {
    await open();
    latest = null;
    now = now.add(const Duration(days: 8));
    final updates = await open();
    expect(fetches, 2);
    expect(updates.available?.version, '1.11.0');
    expect(updates.shouldShowBanner, isTrue);
  });

  test('installing the update clears it', () async {
    await open();
    final updates = await open(installed: '1.11.0');
    expect(updates.available, isNull);
    expect(updates.shouldShowBanner, isFalse);
  });

  test('nothing is fetched when the app version is unknown', () async {
    final updates = await open(installed: '');
    expect(fetches, 0);
    expect(updates.available, isNull);
  });
}
