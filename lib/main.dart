import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app/app.dart';
import 'services/app_orientation.dart';
export 'app/app.dart' show OpenBitcoinTrackerApp;
export 'services/app_orientation.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Fire orientation preference concurrently so it doesn't delay the first frame.
  // Date symbols for all supported locales are initialized by
  // GlobalMaterialLocalizations.delegate without duplicating CLDR tables here.
  unawaited(SystemChrome.setPreferredOrientations(kDefaultOrientations));
  final prefs = await SharedPreferences.getInstance();
  runApp(OpenBitcoinTrackerApp(prefs: prefs));
}
