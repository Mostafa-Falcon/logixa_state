import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/logixa_state.dart';

/// Store used to observe instance swaps inside an [LxScope].
class _SwapStore extends LxStore {
  _SwapStore(this.tag);

  final String tag;
  late final LxSignal<String> name = signal<String>(tag);
}

/// Store whose lifecycle callbacks are configurable to simulate failures.
class _FaultyStore extends _RegisterableStore {
  _FaultyStore({
    this.failOnDispose = false,
    this.failTeardown = false,
  });

  final bool failOnDispose;
  final bool failTeardown;

  /// Order in which cleanup steps actually executed.
  final List<String> cleanupLog = <String>[];

  @override
  void onDispose() {
    cleanupLog.add('onDispose');
    if (failOnDispose) {
      throw StateError('onDispose failure');
    }
  }

  @override
  void onInit() {
    // Teardowns registered during init run in reverse order on dispose.
    onTeardown(() {
      cleanupLog.add('teardown-1');
      if (failTeardown) {
        throw StateError('teardown failure');
      }
    });
    onTeardown(() => cleanupLog.add('teardown-2'));
  }
}

/// Subclass exposing the protected [LxStore.autoDispose] for tests.
class _RegisterableStore extends LxStore {
  T register<T extends LxDisposable>(T disposable) => autoDispose(disposable);
}

/// Helper to register a custom disposable that records its disposal.
class _TrackingDisposable implements LxDisposable {
  _TrackingDisposable(this.name, this.log, {this.shouldThrow = false});

  final String name;
  final List<String> log;
  final bool shouldThrow;
  bool _disposed = false;

  @override
  bool get isDisposed => _disposed;

  @override
  void dispose() {
    _disposed = true;
    log.add(name);
    if (shouldThrow) {
      throw StateError('$name failure');
    }
  }
}

void main() {
  group('LxScope instance swap notifications', () {
    testWidgets('LxConsumer rebuilds when the scope swaps its store', (
      tester,
    ) async {
      final first = _SwapStore('first')..initialize();
      final second = _SwapStore('second')..initialize();
      var current = first;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Column(
                children: [
                  LxScope<_SwapStore>.value(
                    value: current,
                    child: LxConsumer<_SwapStore>(
                      builder: (context, store, child) =>
                          Text('name:${store.name.value}'),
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

      expect(find.text('name:first'), findsOneWidget);

      await tester.tap(find.text('swap'));
      await tester.pump();

      // Before the fix the inherited scope compared the same State instance
      // with itself and LxConsumer never rebuilt after the swap.
      expect(find.text('name:second'), findsOneWidget);
    });

    testWidgets('LxSelector rebuilds when the scope swaps its store', (
      tester,
    ) async {
      final first = _SwapStore('first')..initialize();
      final second = _SwapStore('second')..initialize();
      var current = first;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Column(
                children: [
                  LxScope<_SwapStore>.value(
                    value: current,
                    child: LxSelector<_SwapStore, String>(
                      selector: (store) => store.name.value,
                      builder: (context, value, child) => Text('sel:$value'),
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

      expect(find.text('sel:first'), findsOneWidget);

      await tester.tap(find.text('swap'));
      await tester.pump();

      expect(find.text('sel:second'), findsOneWidget);
    });
  });

  group('LxSignal listener isolation', () {
    test('a throwing listener does not stop the remaining listeners', () {
      final previousHook = LxStateEngine.onListenerError;
      addTearDown(() => LxStateEngine.onListenerError = previousHook);

      final reported = <String>[];
      LxStateEngine.onListenerError = (event, error, stackTrace) =>
          reported.add('$event:${(error as StateError).message}');

      final signal = LxSignal<int>(0, debugLabel: 'iso.signal');
      addTearDown(signal.dispose);

      final seen = <int>[];
      signal
        ..addListener(() => throw StateError('listener-1'))
        ..addListener(() => seen.add(signal.value));

      signal
        ..value = 1
        ..value = 2;

      expect(seen, <int>[1, 2]);
      expect(reported, hasLength(2));
      expect(reported.first, contains('LxSignal.listener(iso.signal)'));
    });

    test('computed listener isolation keeps downstream subscribers alive', () {
      final previousHook = LxStateEngine.onListenerError;
      addTearDown(() => LxStateEngine.onListenerError = previousHook);

      final reported = <String>[];
      LxStateEngine.onListenerError = (event, error, stackTrace) =>
          reported.add(event);

      final source = LxSignal<int>(0);
      final computed = LxComputed<int>(() => source.value * 2);
      addTearDown(() {
        computed.dispose();
        source.dispose();
      });

      final seen = <int>[];
      computed
        ..addListener(() => throw StateError('computed-listener-1'))
        ..addListener(() => seen.add(computed.value));

      source.value = 1;

      // The throwing computed listener is isolated inside the computed's own
      // emission loop, so the healthy subscriber still receives the update
      // and the source signal's own listener loop is never interrupted.
      expect(seen, <int>[2]);
      expect(reported, isNotEmpty);
      expect(reported, contains('LxSignal.listener(LxSignal)'));

      // A standalone computed emitting directly also isolates failures.
      final direct = LxComputed<int>(() => source.value + 1);
      addTearDown(direct.dispose);
      final directSeen = <int>[];
      direct
        ..addListener(() => throw StateError('direct-listener'))
        ..addListener(() => directSeen.add(direct.value));
      source.value = 2;
      expect(directSeen, isNotEmpty);
    });
  });

  group('LxBatch callback isolation', () {
    test('a throwing callback does not abort the rest of the flush', () {
      final previousHook = LxStateEngine.onListenerError;
      addTearDown(() => LxStateEngine.onListenerError = previousHook);

      final reported = <String>[];
      LxStateEngine.onListenerError = (event, error, stackTrace) =>
          reported.add(event);

      final first = LxSignal<int>(0);
      final second = LxSignal<int>(0);
      addTearDown(() {
        first.dispose();
        second.dispose();
      });

      final seen = <String>[];
      first.addListener(() {
        seen.add('first:${first.value}');
        throw StateError('batch-callback failure');
      });
      second.addListener(() => seen.add('second:${second.value}'));

      LxBatch.run(() {
        first.value = 1;
        second.value = 1;
      });

      // The second callback must still run even though the first threw.
      expect(seen, contains('second:1'));
      expect(seen, contains('first:1'));
      expect(reported, isNotEmpty);
    });
  });

  group('LxStore teardown isolation', () {
    test('all teardowns and disposables run even when some throw', () {
      final previousHook = LxStateEngine.onListenerError;
      addTearDown(() => LxStateEngine.onListenerError = previousHook);

      final reported = <String>[];
      LxStateEngine.onListenerError = (event, error, stackTrace) =>
          reported.add('$event:${(error as StateError).message}');

      final store = _FaultyStore(failOnDispose: true, failTeardown: true)
        ..initialize();

      // Register a throwing child disposable followed by a healthy one.
      final first = _TrackingDisposable(
        'child-1',
        store.cleanupLog,
        shouldThrow: true,
      );
      final second = _TrackingDisposable('child-2', store.cleanupLog);
      store
        ..register(first)
        ..register(second)
        ..dispose();

      // onDispose ran, both teardowns ran, and both children were disposed
      // despite the earlier failures.
      expect(store.cleanupLog, contains('onDispose'));
      expect(store.cleanupLog, contains('teardown-1'));
      expect(store.cleanupLog, contains('teardown-2'));
      expect(first.isDisposed, isTrue);
      expect(second.isDisposed, isTrue);
      expect(reported.length, 3);
      expect(
        reported.any((entry) => entry.startsWith('LxStore.onDispose')),
        isTrue,
      );
      expect(
        reported.any((entry) => entry.startsWith('LxStore.teardown')),
        isTrue,
      );
      expect(
        reported.any((entry) => entry.startsWith('LxStore.dispose(')),
        isTrue,
      );
    });
  });

  group('LxComputed failure recovery', () {
    test('a failed recompute detaches dependencies and recovers cleanly', () {
      final flag = LxSignal<bool>(true);
      final branch = LxSignal<int>(0);
      final calls = <int>[];
      final computed = LxComputed<int>(() {
        final active = flag.value;
        if (!active) {
          throw StateError('inactive branch');
        }
        final value = branch.value;
        calls.add(value);
        return value * 10;
      });
      addTearDown(() {
        computed.dispose();
        flag.dispose();
        branch.dispose();
      });

      expect(computed.value, 0);
      expect(calls, <int>[0]);

      // Reading a failing branch must throw and leave the computed dirty
      // without keeping stale subscriptions to the previous dependencies.
      flag.value = false;
      expect(() => computed.value, throwsStateError);

      // While still failing, a dependency change must not resurrect the error
      // into an unhandled path; the next read retries and throws again.
      branch.value = 1;
      expect(() => computed.value, throwsStateError);

      // Recovering the flag must evaluate the new branch cleanly.
      flag.value = true;
      expect(computed.value, 10);
      expect(calls, <int>[0, 1]);
    });

    test('an observed computed that starts failing notifies its listeners', () {
      final previousHook = LxStateEngine.onListenerError;
      addTearDown(() => LxStateEngine.onListenerError = previousHook);
      final reported = <String>[];
      LxStateEngine.onListenerError = (event, error, stackTrace) =>
          reported.add(event);

      final shouldFail = LxSignal<bool>(false);
      final computed = LxComputed<int>(() {
        if (shouldFail.value) {
          throw StateError('boom');
        }
        return 1;
      });
      addTearDown(() {
        computed.dispose();
        shouldFail.dispose();
      });

      var notifications = 0;
      computed.addListener(() {
        notifications++;
        // Force the failing read the way a widget builder would.
        computed.value;
      });

      // Listener notification propagates the error to the observer without
      // escaping into the signal that triggered the change.
      shouldFail.value = true;
      expect(reported, isNotEmpty);
      expect(notifications, greaterThan(0));
    });
  });
}
