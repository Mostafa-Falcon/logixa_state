import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/logixa_state.dart';

class _RecordingObserver extends LxStateObserver {
  final List<String> errors = <String>[];

  @override
  void onError(
    LxDisposable? owner,
    Object error,
    StackTrace stackTrace, {
    String? label,
  }) {
    errors.add('$label:$error');
  }
}

/// Widget exercising the `LxI18nScope` + `LxTranslate` + `LxText` trio.
class _I18nDemo extends StatelessWidget {
  const _I18nDemo();

  @override
  Widget build(BuildContext context) => Column(
    children: <Widget>[
      const LxText('greet', args: <String, Object?>{'name': 'Mostafa'}),
      const LxTranslate(
        _translateItems,
      ),
      Builder(builder: (context) => Text(context.tr('greet'))),
    ],
  );
}

void main() {
  group('LxLocale', () {
    test('parses language, script and region', () {
      final eg = LxLocale.of('ar-EG')!;
      expect(eg.languageCode, 'ar');
      expect(eg.regionCode, 'EG');
      expect(eg.code, 'ar-EG');

      final hans = LxLocale.of('zh-Hans-CN')!;
      expect(hans.scriptCode, 'Hans');
      expect(hans.regionCode, 'CN');
      expect(hans.code, 'zh-Hans-CN');

      expect(LxLocale.of('en')!.code, 'en');
      expect(LxLocale.of(''), isNull);
      expect(LxLocale.of('en_US'), const LxLocale('en', 'US'));
    });

    test('equality and canonical code', () {
      expect(const LxLocale('ar', 'EG'), const LxLocale('ar', 'EG'));
      expect(
        const LxLocale('ar', 'EG').hashCode,
        const LxLocale('ar', 'EG').hashCode,
      );
      expect(const LxLocale('ar', 'EG').sameAs(LxLocale.of('ar-EG')!), isTrue);
      expect(LxLocale.ar.code, 'ar');
    });
  });

  group('LxTranslations', () {
    final catalogue = LxTranslations(const <String, Map<String, LxTranslation>>{
      'en': <String, LxTranslation>{
        'greet': 'Hello, {name}!',
        'items': '{count, plural, =0{No items} one{1 item} other{# items}}',
        'status': '{kind, select, ok{All good} other{Unknown}}',
        'builder': _builderMessage,
      },
      'ar': <String, LxTranslation>{
        'greet': 'مرحباً {name}!',
        'items':
            '{count, plural, zero{لا توجد عناصر} one{عنصر واحد} two{عنصران} '
            'few{# عناصر} many{# عنصراً} other{# عنصر}}',
      },
    });

    test('formats placeholders and nested plural branches', () {
      expect(
        LxTranslations.format('Hello, {name}!', const {'name': 'Mostafa'}),
        'Hello, Mostafa!',
      );
      expect(
        LxTranslations.format(
          '{count, plural, =0{No items} one{1 item} other{# items}}',
          const {'count': 0},
        ),
        'No items',
      );
      expect(
        LxTranslations.format(
          '{count, plural, =0{No items} one{1 item} other{# items}}',
          const {'count': 1},
        ),
        '1 item',
      );
      expect(
        LxTranslations.format(
          '{count, plural, =0{No items} one{1 item} other{# items}}',
          const {'count': 5},
        ),
        '5 items',
      );
      // Unbalanced brace is emitted verbatim instead of throwing.
      expect(LxTranslations.format('oops {name', const {}), 'oops {name');
    });

    test('select and function translations', () {
      expect(
        catalogue.translate(LxLocale.en, 'status', {'kind': 'ok'}),
        'All good',
      );
      expect(
        catalogue.translate(LxLocale.en, 'status', {'kind': 'nope'}),
        'Unknown',
      );
      expect(
        catalogue.translate(LxLocale.en, 'builder', {'name': 'A'}),
        'Hi A',
      );
    });

    test('Arabic plural categories', () {
      expect(
        catalogue.translate(LxLocale.ar, 'items', {'count': 0}),
        'لا توجد عناصر',
      );
      expect(
        catalogue.translate(LxLocale.ar, 'items', {'count': 1}),
        'عنصر واحد',
      );
      expect(catalogue.translate(LxLocale.ar, 'items', {'count': 2}), 'عنصران');
      expect(
        catalogue.translate(LxLocale.ar, 'items', {'count': 5}),
        '5 عناصر',
      );
      expect(
        catalogue.translate(LxLocale.ar, 'items', {'count': 11}),
        '11 عنصراً',
      );
      expect(
        catalogue.translate(LxLocale.ar, 'items', {'count': 100}),
        '100 عنصر',
      );
    });

    test('Slavic and Hebrew plural categories follow CLDR', () {
      String plural(String lang, num count) => LxTranslations.format(
        '{n, plural, one{one} few{few} many{many} other{other}}',
        {'n': count},
        language: lang,
      );

      // Russian: 1 one, 2 few, 5 many, 21 one, 11 many, 1.5 other.
      expect(plural('ru', 1), 'one');
      expect(plural('ru', 2), 'few');
      expect(plural('ru', 5), 'many');
      expect(plural('ru', 21), 'one');
      expect(plural('ru', 11), 'many');
      expect(plural('ru', 1.5), 'other');

      // Polish: 1 one, 2 few, 5 many, 22 few, 12 many, 1.5 other.
      expect(plural('pl', 1), 'one');
      expect(plural('pl', 2), 'few');
      expect(plural('pl', 5), 'many');
      expect(plural('pl', 22), 'few');
      expect(plural('pl', 12), 'many');
      expect(plural('pl', 1.5), 'other');

      // Czech: 1 one, 2 few, 5 other, 1.5 many.
      expect(plural('cs', 1), 'one');
      expect(plural('cs', 2), 'few');
      expect(plural('cs', 5), 'other');
      expect(plural('cs', 1.5), 'many');

      // Hebrew: 1 one, 2 two, 20 many, 3 other.
      expect(
        LxTranslations.format(
          '{n, plural, one{one} two{two} many{many} other{other}}',
          {'n': 1},
          language: 'he',
        ),
        'one',
      );
      expect(
        LxTranslations.format(
          '{n, plural, one{one} two{two} many{many} other{other}}',
          {'n': 2},
          language: 'he',
        ),
        'two',
      );
      expect(
        LxTranslations.format(
          '{n, plural, one{one} two{two} many{many} other{other}}',
          {'n': 20},
          language: 'he',
        ),
        'many',
      );

      // English keeps its two-form behaviour.
      expect(plural('en', 1), 'one');
      expect(plural('en', 2), 'other');
    });

    test('exact plural match uses the raw number, not a truncated int', () {
      // `=1` must not capture 1.5 (the old `number.toInt()` bug).
      expect(
        LxTranslations.format(
          '{n, plural, =1{exactly one} other{# items}}',
          {'n': 1.5},
        ),
        '1.5 items',
      );
      expect(
        LxTranslations.format(
          '{n, plural, =1.5{one and a half} other{# items}}',
          {'n': 1.5},
        ),
        'one and a half',
      );
      expect(
        LxTranslations.format(
          '{n, plural, =1{exactly one} other{# items}}',
          {'n': 1},
        ),
        'exactly one',
      );
    });

    test('messages are a deep unmodifiable copy of the caller map', () {
      final source = <String, Map<String, LxTranslation>>{
        'en': <String, LxTranslation>{'hello': 'Hello'},
      };
      final catalogue = LxTranslations(source);

      // Mutating the caller's map after construction must not leak in.
      source['en']!['hello'] = 'Hacked';
      source['fr'] = <String, LxTranslation>{'hello': 'Bonjour'};
      expect(catalogue.translate(LxLocale.en, 'hello'), 'Hello');
      expect(catalogue.lookup(const LxLocale('fr'), 'hello'), isNull);

      // The catalogue itself is unmodifiable at both levels.
      expect(
        () => catalogue.messages['en']!['x'] = 'y',
        throwsUnsupportedError,
      );
      expect(
        () => catalogue.messages['fr'] = <String, LxTranslation>{},
        throwsUnsupportedError,
      );
    });

    test('translate reports missing keys through the static hook', () {
      final reported = <String>[];
      final previous = LxTranslations.onMissingKey;
      LxTranslations.onMissingKey = (locale, key) =>
          reported.add('${locale.code}:$key');
      addTearDown(() => LxTranslations.onMissingKey = previous);

      final c = LxTranslations(const <String, Map<String, LxTranslation>>{
        'en': <String, LxTranslation>{'a': 'A'},
      });
      expect(c.translate(LxLocale.en, 'nope'), 'nope');
      expect(reported, <String>['en:nope']);

      // A hit does not report.
      expect(c.translate(LxLocale.en, 'a'), 'A');
      expect(reported, <String>['en:nope']);
    });

    test('merge extends a locale in a copy', () {
      final merged = catalogue.merge('en', {'bye': 'Bye {name}'});
      expect(merged.translate(LxLocale.en, 'bye', {'name': 'X'}), 'Bye X');
      expect(catalogue.lookup(LxLocale.en, 'bye'), isNull);
      expect(merged.locales, containsAll(<String>['en', 'ar']));
    });

    test('lookup falls back to base language catalogue', () {
      final c = LxTranslations(const <String, Map<String, LxTranslation>>{
        'en': {'a': 'A'},
      });
      expect(c.translate(const LxLocale('en', 'US'), 'a'), 'A');
      expect(c.translate(const LxLocale('en', 'US'), 'missing'), 'missing');
    });
  });

  group('LxI18n', () {
    late LxI18n i18n;
    final missing = <String>[];

    setUp(() {
      missing.clear();
      i18n = LxI18n(
        translations: LxTranslations(const <String, Map<String, LxTranslation>>{
          'en': <String, LxTranslation>{
            'greet': 'Hello, {name}!',
            'title': 'Home',
          },
          'ar': <String, LxTranslation>{
            'greet': 'مرحباً {name}!',
          },
        }),
        supportedLocales: const <LxLocale>[LxLocale.en, LxLocale.ar],
        fallbackLocale: LxLocale.en,
        defaultLocale: LxLocale.en,
        onMissingKey: (locale, key) => missing.add('${locale.code}:$key'),
      );
    });

    test('switches locale and translates reactively', () {
      expect(i18n.locale, LxLocale.en);
      expect(i18n.t('greet', {'name': 'Mostafa'}), 'Hello, Mostafa!');

      final seen = <String>[];
      final computed = LxComputed(() => i18n.t('greet', {'name': 'M'}));
      computed.addListener(() => seen.add(computed.value));
      i18n.setLocale(LxLocale.ar);
      expect(computed.value, 'مرحباً M!');
      expect(seen, <String>['مرحباً M!']);
      expect(i18n.languageCode, 'ar');
    });

    test('unsupported locale throws ArgumentError', () {
      expect(
        () => i18n.setLocale(const LxLocale('fr')),
        throwsArgumentError,
      );
    });

    test('falls back to fallbackLocale then reports missing keys', () {
      i18n.setLocale(LxLocale.ar);
      // Present only in the English fallback catalogue.
      expect(i18n.t('title'), 'Home');
      expect(i18n.t('nope'), 'nope');
      expect(missing, <String>['ar:nope']);
      expect(i18n.supportedLocales, hasLength(2));
    });

    test('setTranslations replaces the catalogue and notifies', () {
      final states = <String>[];
      void onChange() => states.add('changed');
      i18n.localeSignal.addListener(onChange);
      addTearDown(() => i18n.localeSignal.removeListener(onChange));
      i18n.setTranslations(
        i18n.translations.merge('en', {'title': 'Dashboard'}),
      );
      expect(i18n.t('title'), 'Dashboard');
      expect(states, isNotEmpty);
    });
  });

  group('LxCommand', () {
    test('idle -> running -> success', () async {
      final completer = Completer<int>();
      final command = LxCommand<int, String>((value) => completer.future);

      expect(command.value, isA<LxCommandIdle<int>>());
      expect(command.isRunning, isFalse);

      final pending = command.run(args: 'query');
      expect(command.isRunning, isTrue);
      expect(command.value, isA<LxCommandRunning<int>>());

      completer.complete(42);
      final result = await pending;
      expect(result, const LxCommandResultSuccess<int>(42));
      expect(result.valueOrNull, 42);
      expect(result.isSuccess, isTrue);
      expect(command.value, const LxCommandSuccess<int>(42));
      expect(command.result, 42);
      expect(command.isRunning, isFalse);
    });

    test('failure captures error and reports to observer', () async {
      final observer = _RecordingObserver();
      final previous = LxStateEngine.observer;
      LxStateEngine.observer = observer;
      addTearDown(() => LxStateEngine.observer = previous);

      final command = LxCommandVoid<int>(
        () async => throw StateError('boom'),
        debugLabel: 'loadProfile',
      );
      final result = await command.run();
      expect(result, isA<LxCommandResultFailure<int>>());
      expect(result.isFailure, isTrue);
      expect(result.errorOrNull, isA<StateError>());
      expect(command.value, isA<LxCommandFailure<int>>());
      expect(command.error, isA<StateError>());
      expect(command.value.errorOrNull, isA<StateError>());
      expect(observer.errors, <String>['loadProfile:Bad state: boom']);
    });

    test('restrict rejects concurrent runs', () async {
      final completer = Completer<int>();
      final command = LxCommand<int, String>((value) => completer.future);

      final first = command.run(args: 'a');
      final second = await command.run(args: 'b');
      expect(
        second,
        const LxCommandResultCancelled<int>(
          LxCommandCancellationReason.alreadyRunning,
        ),
      );
      expect(command.isRunning, isTrue);

      completer.complete(7);
      expect(await first, const LxCommandResultSuccess<int>(7));
    });

    test('non-restricted command discards stale results', () async {
      final completerA = Completer<String>();
      final completerB = Completer<String>();
      final command = LxCommand<String, String>(
        (value) => value == 'a' ? completerA.future : completerB.future,
        restrict: false,
      );

      final runA = command.run(args: 'a');
      final runB = command.run(args: 'b');
      expect(command.isRunning, isTrue);

      completerB.complete('B');
      completerA.complete('A');
      expect(await runB, const LxCommandResultSuccess<String>('B'));
      // The stale first run is reported as superseded and must not overwrite
      // state.
      expect(
        await runA,
        const LxCommandResultCancelled<String>(
          LxCommandCancellationReason.superseded,
        ),
      );
      expect(command.value, const LxCommandSuccess<String>('B'));
    });

    test('cancel discards the in-flight result', () async {
      final completer = Completer<int>();
      final command = LxCommandVoid<int>(() => completer.future);

      final pending = command.run();
      command.cancel();
      expect(command.value, isA<LxCommandIdle<int>>());
      expect(command.isRunning, isFalse);

      completer.complete(9);
      expect(
        await pending,
        const LxCommandResultCancelled<int>(
          LxCommandCancellationReason.superseded,
        ),
      );
      expect(command.value, isA<LxCommandIdle<int>>());
    });

    test('dispose prevents further runs', () async {
      final command = LxCommandVoid<int>(() async => 1);
      expect(await command.run(), const LxCommandResultSuccess<int>(1));
      command.dispose();
      expect(command.isDisposed, isTrue);
      expect(
        await command.run(),
        const LxCommandResultCancelled<int>(
          LxCommandCancellationReason.disposed,
        ),
      );
      expect(command.result, isNull);
    });

    test('reset clears result and error', () async {
      final command = LxCommandVoid<int>(() async => 5);
      await command.run();
      expect(command.result, 5);
      command.reset();
      expect(command.value, isA<LxCommandIdle<int>>());
      expect(command.result, isNull);
    });

    test('state equality semantics', () {
      expect(const LxCommandIdle<int>(), const LxCommandIdle<int>());
      expect(const LxCommandSuccess<int>(1), const LxCommandSuccess<int>(1));
      expect(
        const LxCommandSuccess<int>(1),
        isNot(const LxCommandSuccess<int>(2)),
      );
      expect(const LxCommandRunning<int>(previousResult: 1).isRunning, isTrue);
    });
  });

  group('LxI18nScope widgets', () {
    testWidgets('LxText, LxTranslate and context.tr rebuild on locale change', (
      tester,
    ) async {
      final i18n = LxI18n(
        translations: LxTranslations(const <String, Map<String, LxTranslation>>{
          'en': <String, LxTranslation>{
            'greet': 'Hello, {name}!',
            'items': '{count, plural, one{1 item} other{# items}}',
          },
          'ar': <String, LxTranslation>{
            'greet': 'مرحباً {name}!',
            'items': '{count, plural, other{# عناصر}}',
          },
        }),
        supportedLocales: const <LxLocale>[LxLocale.en, LxLocale.ar],
        defaultLocale: LxLocale.en,
      );

      await tester.pumpWidget(
        LxI18nScope(
          i18n: i18n,
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: Column(children: <Widget>[_I18nDemo()]),
          ),
        ),
      );
      expect(find.text('Hello, Mostafa!'), findsOneWidget);
      expect(find.text('3 items'), findsOneWidget);
      // `context.tr('greet')` without args leaves the placeholder empty.
      expect(find.text('Hello, !'), findsOneWidget);

      i18n.setLocale(LxLocale.ar);
      await tester.pump();
      expect(find.text('مرحباً Mostafa!'), findsOneWidget);
      expect(find.text('3 عناصر'), findsOneWidget);
    });

    testWidgets('LxI18nScope.maybeOf returns null when absent', (tester) async {
      LxI18n? found;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (context) {
              found = LxI18nScope.maybeOf(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(found, isNull);
    });
  });
}

String _builderMessage(Map<String, Object?> args) => 'Hi ${args['name']}';

/// Top-level tearoff so the widget tree can be fully `const`.
Widget _translateItems(BuildContext context, LxTranslateFn t) =>
    Text(t('items', <String, Object?>{'count': 3}));
