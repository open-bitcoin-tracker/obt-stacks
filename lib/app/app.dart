import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/data.dart';
import '../l10n/generated/app_localizations.dart';
import '../screens/home/home_screen.dart';
import '../screens/converter/converter_screen.dart';
import '../screens/new_stack_screens.dart';
import '../services/route_observer.dart';
import '../state/state.dart';
import '../theme/theme.dart';
import 'app_providers.dart';

class _HomeShell extends StatelessWidget {
  const _HomeShell();

  @override
  Widget build(BuildContext context) {
    return HomeScreen(
      onAddStack: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const NewStackAmountScreen()),
      ),
      onOpenConverter: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const ConverterScreen())),
    );
  }
}

class ObtStacksApp extends StatelessWidget {
  const ObtStacksApp({super.key, required this.prefs});

  final SharedPreferences prefs;

  @override
  Widget build(BuildContext context) {
    return AppProviders(
      prefs: prefs,
      child:
          Selector<
            AppStateNotifier,
            (LanguagePref, LightVariant, DarkVariant, AppTheme)
          >(
            selector: (_, app) =>
                (app.language, app.lightVariant, app.darkVariant, app.theme),
            builder: (_, sel, _) {
              final (language, lightVariant, darkVariant, theme) = sel;
              final locale = _localeFor(language);
              // Drives Intl.defaultLocale so DateFormat / NumberFormat without an
              // explicit locale render in the user's chosen language. Set on every
              // rebuild so changes via the Settings picker take effect immediately.
              Intl.defaultLocale = locale.toLanguageTag().replaceAll('-', '_');
              return MaterialApp(
                title: 'OBT Stacks',
                debugShowCheckedModeBanner: false,
                theme: lightVariant == LightVariant.pink
                    ? AppThemes.lightPink()
                    : AppThemes.light(),
                darkTheme: darkVariant == DarkVariant.blue
                    ? AppThemes.darkBlue()
                    : AppThemes.dark(),
                themeMode: theme.themeMode,
                scrollBehavior: noScrollbarsBehavior,
                navigatorObservers: [appRouteObserver],
                locale: locale,
                supportedLocales: _supportedLocales,
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                home: const _HomeShell(),
              );
            },
          ),
    );
  }
}

// English first: it is the fallback for every other language.
const _supportedLocales = [
  Locale('en', 'GB'),
  Locale('es', 'ES'),
  Locale('pt', 'BR'),
  Locale('ru', 'RU'),
  Locale('tr', 'TR'),
  Locale('vi', 'VN'),
  Locale('ja', 'JP'),
  Locale('fr', 'FR'),
  Locale('de', 'DE'),
  Locale('it', 'IT'),
];

/// The locale for [pref], following the device's language (in any region) when
/// it is [LanguagePref.system].
Locale _localeFor(LanguagePref pref) {
  final language = pref == LanguagePref.system
      ? WidgetsBinding.instance.platformDispatcher.locale.languageCode
      : pref.code.split('_').first;
  return _supportedLocales.firstWhere(
    (locale) => locale.languageCode == language,
    orElse: () => _supportedLocales.first,
  );
}
