// The snippets below are copied verbatim from README.md, so their formatting
// is intentionally not rewritten to satisfy style lints.
//
// ignore_for_file: cascade_invocations
// Verifies that every Dart snippet in README.md compiles and runs.
//
// The snippets are copied verbatim from the README, so this test fails the
// moment the documentation drifts from the public API.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/logixa_state.dart';

// --- README: "Define a Store (LxStore)" -------------------------------------

class CounterStore extends LxStore {
  late final LxSignal<int> count = signal<int>(0, debugLabel: 'counter.count');
  late final LxComputed<int> doubled = computed<int>(
    () => count.value * 2,
    debugLabel: 'counter.doubled',
  );

  void increment() => count.update((v) => v + 1);
}

// --- README: "Reducer-driven state (LxBloc + middleware)" --------------------

sealed class CounterAction {}

final class Increment extends CounterAction {}

final class Decrement extends CounterAction {}

class CounterBloc extends LxBloc<int, CounterAction> {
  CounterBloc()
    : super(
        initialState: 0,
        reducer: (state, action) => switch (action) {
          Increment() => state + 1,
          Decrement() => state - 1,
        },
      );
}

// --- README: "Or add the reducer API to any LxStore via the LxBlocMixin" ----

class CartStore extends LxStore with LxBlocMixin<CartState, CartAction> {
  @override
  CartState initialState() => CartState.initial();

  @override
  CartState reduce(CartState state, CartAction action) => state.apply(action);
}

enum CartAction { add, remove }

class CartState {
  const CartState(this.count);

  factory CartState.initial() => const CartState(0);

  final int count;

  CartState apply(CartAction action) =>
      CartState(action == CartAction.add ? count + 1 : count - 1);
}

void main() {
  group('README quick start', () {
    test('1. Define a store (LxStore)', () {
      final store = CounterStore();
      expect(store.count.value, 0);
      expect(store.doubled.value, 0);

      store.increment();
      expect(store.count.value, 1);
      expect(store.doubled.value, 2);

      store.dispose();
    });

    testWidgets('2. Scope it to the widget tree (LxScope + LxWatch)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LxScope<CounterStore>(
            create: (_) => CounterStore(),
            lazy: true,
            child: Builder(
              builder: (context) {
                final store = context.readLx<CounterStore>();
                return Column(
                  children: [
                    LxWatch((_) => Text('Count: ${store.count.value}')),
                    ElevatedButton(
                      onPressed: store.increment,
                      child: const Text('+1'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('Count: 0'), findsOneWidget);

      await tester.tap(find.text('+1'));
      await tester.pump();

      expect(find.text('Count: 1'), findsOneWidget);
    });

    testWidgets('2b. LxProvider wraps LxScope with provider ergonomics', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LxProvider<CounterStore>(
            create: (_) => CounterStore(),
            child: const Text('child'),
          ),
        ),
      );

      expect(find.text('child'), findsOneWidget);
    });

    test('3. Reducer-driven state (LxBloc + middleware)', () async {
      final bloc = CounterBloc();
      final seen = <int>[];
      final sub = bloc.stream.listen((t) => seen.add(t.state));

      bloc.dispatch(Increment());
      bloc.dispatch(Decrement());
      await Future<void>.delayed(Duration.zero);

      expect(seen, [1, 0]);
      expect(bloc.value, 0);

      await sub.cancel();
      bloc.dispose();
    });

    test('3b. Middleware composes a (state, action, next) chain', () {
      final dispatched = <Object>[];
      final bloc = LxBloc<int, CounterAction>(
        initialState: 0,
        middleware: [
          (state, action, next) {
            dispatched.add(action);
            return next(state, action);
          },
        ],
        reducer: (state, action) => switch (action) {
          Increment() => state + 1,
          Decrement() => state - 1,
        },
      );

      bloc.dispatch(Increment());
      expect(dispatched, isNotEmpty);
      expect(bloc.value, 1);

      bloc.dispose();
    });

    test('3c. LxBlocMixin binds a reducer to any LxStore', () {
      final store = CartStore();

      store.dispatch(CartAction.add);
      expect(store.value.count, 1);

      store.dispatch(CartAction.remove);
      expect(store.value.count, 0);

      expect(store.state.value.count, 0);
      expect(store.transitions, isA<Stream<Object?>>());

      store.dispose();
    });

    test('4. Undo / redo history (LxHistory)', () {
      final history = LxHistory<String>(initialState: 'Hello');
      history.commit('Hello world'); // undo depth: 1
      expect(history.undo(), isTrue);
      expect(history.value, 'Hello');
      expect(history.redo(), isTrue);
      expect(history.value, 'Hello world');
      expect(history.canUndo, isTrue);
      expect(history.undoDepth, 1);

      history.dispose();
    });

    test('5. Parameterized signals (LxSignalFamily)', () {
      final counters = LxSignalFamily<String, int>(
        (key) => LxSignal<int>(0, debugLabel: 'counter.$key'),
      );

      expect(counters['red'].value, 0);
      counters['red'].update((v) => v + 1);
      expect(counters['red'].value, 1);

      counters.remove('red');
      counters.dispose();
    });

    test('6. Declarative async queries (LxQuery)', () async {
      var calls = 0;
      final usersQuery = LxQuery<List<String>>(
        queryFn: () async {
          calls++;
          return ['a', 'b'];
        },
      );

      await usersQuery.ensureLoaded();
      await usersQuery.ensureLoaded();
      expect(calls, 1);

      await usersQuery.refresh();
      expect(calls, 2);

      usersQuery.dispose();
    });

    test('7. Localization (LxI18n + LxTranslations)', () {
      final translations = LxTranslations(const {
        'en': {
          'greet': 'Hello, {name}!',
          'cart':
              '{count, plural, =0{Your cart is empty} '
              'one{1 item} other{# items}}',
          'status': '{kind, select, ok{All good} other{Unknown}}',
        },
        'ar': {
          'greet': 'مرحباً {name}!',
          'cart':
              '{count, plural, zero{السلة فارغة} one{عنصر واحد} '
              'two{عنصران} few{# عناصر} many{# عنصراً} other{# عنصر}}',
        },
      });

      var missing = '';
      final i18n = LxI18n(
        translations: translations,
        supportedLocales: const [LxLocale.en, LxLocale.ar],
        defaultLocale: LxLocale.en,
        fallbackLocale: LxLocale.en,
        onMissingKey: (locale, key) => missing = '$locale:$key',
      );

      i18n.setLocale(LxLocale.ar);
      expect(i18n.t('greet', {'name': 'Mostafa'}), 'مرحباً Mostafa!');

      expect(i18n.t('cart', {'count': 0}), 'السلة فارغة');
      expect(i18n.t('cart', {'count': 3}), '3 عناصر');

      i18n.setLocale(LxLocale.en);
      expect(i18n.t('status', {'kind': 'ok'}), 'All good');

      expect(missing, isEmpty);
    });

    testWidgets('7b. Flutter wiring (LxI18nScope)', (tester) async {
      final i18n = LxI18n(
        translations: LxTranslations(const {
          'en': {'greet': 'Hello, {name}!'},
          'ar': {'greet': 'مرحباً {name}!'},
        }),
        supportedLocales: const [LxLocale.en, LxLocale.ar],
        defaultLocale: LxLocale.en,
        fallbackLocale: LxLocale.en,
      );

      await tester.pumpWidget(
        LxI18nScope(
          i18n: i18n,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Column(
              children: [
                const LxText('greet', args: {'name': 'Mostafa'}),
                LxTranslate(
                  (context, t) => Text(t('greet', {'name': 'Mostafa'})),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Hello, Mostafa!'), findsNWidgets(2));
    });

    test('8. Commands (LxCommand / LxCommandVoid)', () async {
      final save = LxCommandVoid<void>(() async {}, debugLabel: 'profile.save');
      final search = LxCommand<List<String>, String>(
        (query) async => [query],
      );

      await save.run();
      expect(save.isRunning, isFalse);
      expect(save.error, isNull);
      expect(save.value, isA<LxCommandSuccess<void>>());

      // Typed commands take their argument as a named parameter.
      await search.run(args: 'a');
      expect(search.result, ['a']);

      save.dispose();
      search.dispose();
    });

    testWidgets('8b. Command UI states render correctly', (tester) async {
      final store = CounterStore();
      final completer = Completer<void>();
      final failing = LxCommandVoid<String>(
        () async {
          await completer.future;
          throw StateError('boom');
        },
        debugLabel: 'failing',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: LxWatch(
            (context) => switch (failing.value) {
              LxCommandRunning() => const CircularProgressIndicator(),
              LxCommandFailure(:final error) => Text('$error'),
              LxCommandSuccess(:final result) => Text(result),
              LxCommandIdle() => const SizedBox.shrink(),
            },
          ),
        ),
      );

      // Idle renders nothing.
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Running renders the progress indicator.
      // `LxWatch` schedules its rebuild as a post-frame callback, so the
      // first pump flushes the frame and the second renders the new state.
      final pending = failing.run();
      await tester.pump();
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Failure renders the captured error message.
      completer.complete();
      await pending;
      await tester.pump();
      expect(find.textContaining('boom'), findsOneWidget);

      store.dispose();
      failing.dispose();
    });

    test('10. Wire global audit logging (logixa_logger bridge)', () {
      final events = <String>[];
      LxStateEngine.observer = LxCallbackStateObserver(
        (event, data, {error, stackTrace}) {
          if (error != null) {
            events.add('error:$event');
          } else {
            events.add('debug:$event');
          }
        },
      );

      final store = CounterStore();
      store.increment();
      store.dispose();

      expect(events, isNotEmpty);
      LxStateEngine.observer = null;
    });
  });
}
