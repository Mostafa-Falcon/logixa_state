// Tests for the Logixa app shell added in 1.4.0:
//   * LxAppBootstrap — concurrent tasks, timeout, rollback, idempotent ready
//   * LxI18n — trySetLocale, isRtl, resolveSystemLocale
//   * LxMaterialApp — locale/direction/themeMode wiring and SDK delegates
//   * LxThemeBinding — ThemeMode projection
//   * LxBreakpoints / LxBreakpointScope — responsive ranges
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/logixa_state.dart';

LxTranslations _translations() => LxTranslations(
  const <String, Map<String, LxTranslation>>{
    'en': <String, LxTranslation>{'greet': 'Hello {name}'},
    'ar-EG': <String, LxTranslation>{'greet': 'أهلاً {name}'},
  },
);

LxI18n _i18n() => LxI18n(
  translations: _translations(),
  defaultLocale: const LxLocale('ar', 'EG'),
  supportedLocales: const [LxLocale('ar', 'EG'), LxLocale('en', 'US')],
  fallbackLocale: LxLocale.en,
);

void main() {
  group('LxAppBootstrap', () {
    test(
      'runs tasks concurrently and publishes progress until ready',
      () async {
        final bootstrap = LxAppBootstrap();
        final first = Completer<int>();
        final second = Completer<String>();
        final started = <String>[];

        bootstrap.addAll([
          LxInitTask(
            name: 'settings',
            run: () {
              started.add('settings');
              return first.future;
            },
          ),
          LxInitTask(
            name: 'session',
            run: () {
              started.add('session');
              return second.future;
            },
          ),
        ]);

        expect(bootstrap.state.phase, LxStartupPhase.idle);
        expect(bootstrap.state.progress, 0);

        final ready = bootstrap.ready();
        // Both tasks start before either completes (concurrent, not serial).
        expect(started, ['settings', 'session']);
        first.complete(42);
        second.complete('ok');

        expect(await ready, isTrue);
        final state = bootstrap.state;
        expect(state.phase, LxStartupPhase.ready);
        expect(state.progress, 1);
        expect(state.completedCount, 2);
        expect(state.elapsed, greaterThanOrEqualTo(Duration.zero));
        expect(bootstrap.results.map((r) => r.value), [42, 'ok']);
        bootstrap.dispose();
      },
    );

    test(
      'a second ready() joins the in-flight run instead of restarting',
      () async {
        final bootstrap = LxAppBootstrap();
        var runs = 0;
        final gate = Completer<void>();
        bootstrap.add(
          LxInitTask(
            name: 'init',
            run: () async {
              runs++;
              await gate.future;
              return null;
            },
          ),
        );

        final a = bootstrap.ready();
        final b = bootstrap.ready();
        gate.complete();
        expect(await a, isTrue);
        expect(await b, isTrue);
        expect(runs, 1);
        bootstrap.dispose();
      },
    );

    test('timeout fails the run with a TimeoutException', () async {
      final bootstrap =
          LxAppBootstrap(
            timeout: const Duration(milliseconds: 20),
          )..add(
            LxInitTask(
              name: 'slow',
              run: () => Completer<void>().future,
            ),
          );

      expect(await bootstrap.ready(), isFalse);
      expect(bootstrap.state.phase, LxStartupPhase.failed);
      expect(bootstrap.state.errorTaskName, 'slow');
      expect(bootstrap.state.error, isA<TimeoutException>());
      bootstrap.dispose();
    });

    test(
      'completed siblings are rolled back in reverse order on failure',
      () async {
        final bootstrap = LxAppBootstrap();
        final rollbacks = <String>[];
        bootstrap.addAll([
          LxInitTask(
            name: 'db',
            run: () async => 'db-open',
            rollback: () async {
              rollbacks.add('db');
            },
          ),
          LxInitTask(
            name: 'cache',
            run: () async => 'cache-open',
            rollback: () async {
              rollbacks.add('cache');
            },
          ),
          LxInitTask(
            name: 'session',
            run: () => Future<Object?>.error(StateError('bad token')),
          ),
        ]);

        expect(await bootstrap.ready(), isFalse);
        expect(rollbacks, ['cache', 'db']);
        final state = bootstrap.state;
        expect(state.phase, LxStartupPhase.failed);
        expect(state.errorTaskName, 'session');
        expect(state.error, isA<StateError>());
        expect(
          state.tasks.map((t) => t.status),
          [
            LxTaskStatus.rolledBack,
            LxTaskStatus.rolledBack,
            LxTaskStatus.failed,
          ],
        );
        bootstrap.dispose();
      },
    );

    test('tasks cannot be added while a run is in progress', () async {
      final bootstrap = LxAppBootstrap();
      final gate = Completer<void>();
      bootstrap.add(LxInitTask(name: 'a', run: () => gate.future));
      final run = bootstrap.ready();
      final extra = LxInitTask(name: 'b', run: () async => null);
      expect(bootstrap.add(extra), isFalse);
      gate.complete();
      await run;
      expect(bootstrap.tasks.map((t) => t.name), ['a']);
      bootstrap.dispose();
    });

    test('duplicate task names are rejected', () {
      final bootstrap = LxAppBootstrap()
        ..add(LxInitTask(name: 'a', run: () async => null));
      expect(
        () => bootstrap.add(LxInitTask(name: 'a', run: () async => null)),
        throwsArgumentError,
      );
      bootstrap.dispose();
    });

    test('empty bootstrap is immediately ready', () async {
      final bootstrap = LxAppBootstrap();
      expect(await bootstrap.ready(), isTrue);
      expect(bootstrap.state.phase, LxStartupPhase.ready);
      expect(bootstrap.state.progress, 1);
      bootstrap.dispose();
    });

    test(
      'ready() after dispose resolves false without touching state',
      () async {
        final bootstrap = LxAppBootstrap()
          ..add(LxInitTask(name: 'a', run: () async => null))
          ..dispose();
        expect(await bootstrap.ready(), isFalse);
      },
    );

    test('stateSignal drives LxWatch-style listeners', () async {
      final bootstrap = LxAppBootstrap();
      final observed = <LxStartupPhase>[];
      bootstrap.stateSignal.addListener(
        () => observed.add(bootstrap.state.phase),
      );
      bootstrap.add(LxInitTask(name: 'a', run: () async => null));
      await bootstrap.ready();
      // running (start) -> running (task running) -> ready
      expect(observed.first, LxStartupPhase.running);
      expect(observed.last, LxStartupPhase.ready);
      expect(observed.length, greaterThanOrEqualTo(2));
      bootstrap.dispose();
    });
  });

  group('LxI18n app-level helpers', () {
    test('isRtl follows the active language', () {
      final i18n = _i18n();
      expect(i18n.isRtl, isTrue);
      i18n.setLocale(const LxLocale('en', 'US'));
      expect(i18n.isRtl, isFalse);
      expect(i18n.localeCode, 'en-US');
    });

    test('trySetLocale ignores unsupported or unchanged locales', () {
      final i18n = _i18n();
      expect(i18n.trySetLocale(const LxLocale('fr')), isFalse);
      expect(i18n.trySetLocale(const LxLocale('ar', 'EG')), isFalse);
      expect(i18n.trySetLocale(const LxLocale('en', 'US')), isTrue);
      expect(i18n.localeCode, 'en-US');
    });

    test('resolveSystemLocale prefers exact tag, then language, then en', () {
      const supported = [LxLocale('ar', 'EG'), LxLocale('en', 'US')];
      expect(
        LxI18n.resolveSystemLocale(
          const [LxLocale('ar', 'SA')],
          supported,
        ),
        const LxLocale('ar', 'EG'),
      );
      expect(
        LxI18n.resolveSystemLocale(
          const [LxLocale('fr', 'FR'), LxLocale('en', 'US')],
          supported,
        ),
        const LxLocale('en', 'US'),
      );
      expect(
        LxI18n.resolveSystemLocale(const [LxLocale('fr')], supported),
        LxLocale.en,
      );
    });
  });

  group('LxThemeBinding', () {
    test('projects isDark to ThemeMode', () {
      var dark = false;
      final binding = LxThemeBinding(
        isDark: () => dark,
        setDark: (value) => dark = value,
      );
      expect(binding.themeMode, ThemeMode.light);
      binding.setDark!(true);
      expect(binding.themeMode, ThemeMode.dark);
    });
  });

  group('LxMaterialApp', () {
    testWidgets('wires locale, RTL direction and SDK delegates', (
      tester,
    ) async {
      final i18n = _i18n();
      late BuildContext captured;

      await tester.pumpWidget(
        LxMaterialApp(
          title: 'TEMO STORE ERP',
          i18n: i18n,
          home: Builder(
            builder: (context) {
              captured = context;
              return Text(context.tr('greet', {'name': 'مصطفى'}));
            },
          ),
        ),
      );

      expect(find.text('أهلاً مصطفى'), findsOneWidget);
      expect(Directionality.of(captured), TextDirection.rtl);
      // The SDK MaterialLocalizations lookup resolves in ar-EG (this is the
      // exact lookup that crashes when the wrong delegate brand is installed).
      expect(
        MaterialLocalizations.of(captured).okButtonLabel,
        isNotEmpty,
      );
      expect(Localizations.localeOf(captured).languageCode, 'ar');

      i18n.setLocale(const LxLocale('en', 'US'));
      await tester.pumpAndSettle();
      expect(find.text('Hello مصطفى'), findsOneWidget);
      expect(Directionality.of(captured), TextDirection.ltr);
      expect(Localizations.localeOf(captured).countryCode, 'US');
    });

    testWidgets('themeBinding drives ThemeMode and builder wraps child', (
      tester,
    ) async {
      var dark = false;
      final binding = LxThemeBinding(
        isDark: () => dark,
        setDark: (value) => dark = value,
      );
      var wrapped = false;

      await tester.pumpWidget(
        LxMaterialApp(
          title: 'App',
          i18n: _i18n(),
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          themeBinding: binding,
          builder: (context, child) {
            wrapped = true;
            return child;
          },
          home: const SizedBox.shrink(),
        ),
      );
      expect(wrapped, isTrue);

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.light);
    });

    testWidgets('tracker-backed theme mode rebuilds on setState', (
      tester,
    ) async {
      // A stateful host that reads LxThemeBinding through setState is the
      // canonical controller pattern (`LxThemeController` notifies listeners).
      late StateSetter setHostState;
      var dark = false;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return LxMaterialApp(
              title: 'App',
              i18n: _i18n(),
              themeBinding: LxThemeBinding(
                isDark: () => dark,
                setDark: (value) {
                  dark = value;
                  setState(() {});
                },
              ),
              home: const SizedBox.shrink(),
            );
          },
        ),
      );

      MaterialApp app() => tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app().themeMode, ThemeMode.light);

      dark = true;
      setHostState(() {});
      await tester.pump();
      expect(app().themeMode, ThemeMode.dark);
    });
  });

  group('LxBreakpoints', () {
    test('resolves default ranges at boundaries', () {
      expect(LxBreakpoints.of(0)!.name, LxBreakpointNames.mobile);
      expect(LxBreakpoints.of(599)!.name, LxBreakpointNames.mobile);
      expect(LxBreakpoints.of(600)!.name, LxBreakpointNames.tablet);
      expect(LxBreakpoints.of(899)!.name, LxBreakpointNames.tablet);
      expect(LxBreakpoints.of(900)!.name, LxBreakpointNames.desktop);
      expect(LxBreakpoints.of(1399)!.name, LxBreakpointNames.desktop);
      expect(LxBreakpoints.of(1400)!.name, LxBreakpointNames.wide);
      expect(LxBreakpoints.of(10000)!.name, LxBreakpointNames.wide);
      // Unmatched gap when the caller supplies a non-contiguous config.
      expect(
        LxBreakpoints.of(
          500,
          breakpoints: const [
            LxBreakpoint(start: 0, end: 100, name: 'tiny'),
          ],
        ),
        isNull,
      );
    });

    testWidgets('LxBreakpointScope exposes custom ranges to descendants', (
      tester,
    ) async {
      late String? name;
      await tester.pumpWidget(
        LxBreakpointScope(
          breakpoints: const [
            LxBreakpoint(start: 0, end: 500, name: 'PHONE'),
            LxBreakpoint(start: 500, end: double.infinity, name: 'DESK'),
          ],
          child: Builder(
            builder: (context) {
              name = LxBreakpoints.nameOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      // Default test surface is 800x600 -> DESK in this custom config.
      expect(name, 'DESK');
    });
  });
}
