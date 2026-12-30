// Verifies the App shell snippet from README.md compiles and runs:
// LxAppBootstrap + LxMaterialApp + LxThemeBinding + LxBreakpoints.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/logixa_state.dart';

class _Settings {
  String theme = 'light';
}

class _Auth {
  bool restored = false;

  Future<void> restoreSession() async {
    restored = true;
  }
}

void main() {
  group('README app shell', () {
    testWidgets('bootstraps then renders LxMaterialApp with live state', (
      tester,
    ) async {
      final settings = _Settings();
      final auth = _Auth();
      final i18n = LxI18n(
        translations: LxTranslations(const {
          'ar-EG': {'greet': 'مرحباً {name}'},
          'en-US': {'greet': 'Hello {name}'},
        }),
        defaultLocale: const LxLocale('ar', 'EG'),
        supportedLocales: const [LxLocale('ar', 'EG'), LxLocale('en', 'US')],
        fallbackLocale: const LxLocale('en', 'US'),
      );
      final themeController = _ThemeController();
      final bootstrap = LxAppBootstrap(timeout: const Duration(seconds: 10))
        ..addAll([
          LxInitTask(name: 'settings', run: () async => settings.theme),
          LxInitTask(name: 'session', run: auth.restoreSession),
        ]);
      expect(await bootstrap.ready(), isTrue);

      await tester.pumpWidget(
        LxMaterialApp(
          title: 'TEMO STORE ERP',
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          themeBinding: LxThemeBinding(
            isDark: themeController.isDarkValue,
            setDark: themeController.setDark,
            listen: themeController.addListener,
            unlisten: themeController.removeListener,
          ),
          i18n: i18n,
          supportedLocales: const [Locale('ar', 'EG'), Locale('en', 'US')],
          // The shell builder is the place to install the breakpoint scope.
          // ignore: unnecessary_lambdas
          builder: (context, child) => LxBreakpoints.wrap(context, child),
          home: Builder(
            builder: (context) =>
                Text(context.tr('greet', {'name': 'Mostafa'})),
          ),
        ),
      );

      expect(find.text('مرحباً Mostafa'), findsOneWidget);
      expect(auth.restored, isTrue);
      expect(bootstrap.state.phase, LxStartupPhase.ready);
      expect(
        Directionality.of(tester.element(find.text('مرحباً Mostafa'))),
        TextDirection.rtl,
      );
    });
  });
}

class _ThemeController extends ChangeNotifier {
  bool _isDark = false;

  bool get isDark => _isDark;

  /// Bound getter so `LxThemeBinding(isDark: controller.isDark)` can use a
  /// tearoff instead of a closure.
  bool isDarkValue() => _isDark;

  void setDark(bool value) {
    if (_isDark == value) return;
    _isDark = value;
    notifyListeners();
  }
}
