import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/logixa_state.dart';

/// Minimal store used to exercise [LxScope] ownership transitions.
class _ScopedStore extends LxStore {
  _ScopedStore({this.tag = ''});

  final String tag;

  late final LxSignal<int> count = signal<int>(0);

  @override
  void onDispose() {}
}

/// Observer whose every callback throws, to prove isolation.
class _ThrowingObserver extends LxStateObserver {
  const _ThrowingObserver();

  @override
  void onCreate(LxDisposable store) => throw StateError('create observer');

  @override
  void onChange(LxStateChange<Object?> change) =>
      throw StateError('change observer');

  @override
  void onError(
    LxDisposable? owner,
    Object error,
    StackTrace stackTrace, {
    String? label,
  }) => throw StateError('error observer');

  @override
  void onDispose(LxDisposable store) => throw StateError('dispose observer');
}

void main() {
  group('LxStateEngine observer isolation', () {
    test('a throwing observer never blocks listener notification', () {
      final previousObserver = LxStateEngine.observer;
      final previousHook = LxStateEngine.onObserverError;
      addTearDown(() {
        LxStateEngine.observer = previousObserver;
        LxStateEngine.onObserverError = previousHook;
      });

      final reported = <String>[];
      LxStateEngine.observer = const _ThrowingObserver();
      LxStateEngine.onObserverError = (event, error, stackTrace) =>
          reported.add(event);

      final value = LxSignal<int>(0, debugLabel: 'isolation.value');
      addTearDown(value.dispose);

      final seen = <int>[];
      value.addListener(() => seen.add(value.value));

      // The observer throws on change, but the listener must still run.
      value
        ..value = 1
        ..value = 2;

      expect(seen, <int>[1, 2]);
      expect(reported, <String>['change', 'change']);

      // Error and dispose notifications are isolated too.
      LxStateEngine.notifyError(value, StateError('boom'), StackTrace.current);
      expect(reported, contains('error'));
      // `LxStore.dispose()` is what emits the dispose notification.
      final store = _ScopedStore();
      addTearDown(store.dispose);
      store.dispose();
      expect(reported, contains('dispose'));
      value.dispose();
    });

    test('onObserverError itself may be null without throwing', () {
      final previousObserver = LxStateEngine.observer;
      final previousHook = LxStateEngine.onObserverError;
      addTearDown(() {
        LxStateEngine.observer = previousObserver;
        LxStateEngine.onObserverError = previousHook;
      });

      LxStateEngine.observer = const _ThrowingObserver();
      LxStateEngine.onObserverError = null;

      final value = LxSignal<int>(0);
      addTearDown(value.dispose);
      expect(() => value.value = 1, returnsNormally);
    });
  });

  group('LxScope ownership transitions', () {
    testWidgets('switching create -> value does not dispose the new external '
        'store on unmount', (tester) async {
      final created = <_ScopedStore>[];
      final external = _ScopedStore(tag: 'external')..initialize();
      var useExternal = false;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Column(
                children: [
                  if (useExternal)
                    LxScope<_ScopedStore>.value(
                      value: external,
                      child: const SizedBox(),
                    )
                  else
                    LxScope<_ScopedStore>(
                      create: (_) {
                        final store = _ScopedStore(tag: 'created');
                        created.add(store);
                        return store;
                      },
                      child: const SizedBox(),
                    ),
                  TextButton(
                    onPressed: () => setState(() => useExternal = true),
                    child: const Text('switch'),
                  ),
                ],
              );
            },
          ),
        ),
      );

      expect(created, hasLength(1));
      expect(created.single.isDisposed, isFalse);

      // Switch from create -> value: the created store is disposed, the
      // external one is adopted but not disposed.
      await tester.tap(find.text('switch'));
      await tester.pump();
      expect(created.single.isDisposed, isTrue);
      expect(external.isDisposed, isFalse);

      // Unmounting must not dispose the externally-owned store.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(external.isDisposed, isFalse);
    });

    testWidgets('switching value -> create adopts the created store', (
      tester,
    ) async {
      final external = _ScopedStore(tag: 'external')..initialize();
      final created = <_ScopedStore>[];
      var useExternal = true;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Column(
                children: [
                  if (useExternal)
                    LxScope<_ScopedStore>.value(
                      value: external,
                      child: const SizedBox(),
                    )
                  else
                    LxScope<_ScopedStore>(
                      create: (_) {
                        final store = _ScopedStore(tag: 'created');
                        created.add(store);
                        return store;
                      },
                      child: const SizedBox(),
                    ),
                  TextButton(
                    onPressed: () => setState(() => useExternal = false),
                    child: const Text('switch'),
                  ),
                ],
              );
            },
          ),
        ),
      );

      expect(created, isEmpty);

      await tester.tap(find.text('switch'));
      await tester.pump();
      expect(created, hasLength(1));
      expect(created.single.isDisposed, isFalse);
      expect(external.isDisposed, isFalse);

      // Now the created store is owned and must be disposed on unmount.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(created.single.isDisposed, isTrue);
      expect(external.isDisposed, isFalse);
    });

    testWidgets('swapping the external value adopts the new instance', (
      tester,
    ) async {
      final first = _ScopedStore(tag: 'first')..initialize();
      final second = _ScopedStore(tag: 'second')..initialize();
      var current = first;

      late _ScopedStore observed;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Column(
                children: [
                  LxScope<_ScopedStore>.value(
                    value: current,
                    child: Builder(
                      builder: (inner) {
                        observed = inner.readLx<_ScopedStore>();
                        return const SizedBox();
                      },
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => current = second),
                    child: const Text('swap'),
                  ),
                ],
              );
            },
          ),
        ),
      );

      expect(observed, same(first));

      await tester.tap(find.text('swap'));
      await tester.pump();
      expect(observed, same(second));

      // Neither external store is owned by the scope.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(first.isDisposed, isFalse);
      expect(second.isDisposed, isFalse);
    });
  });
}
