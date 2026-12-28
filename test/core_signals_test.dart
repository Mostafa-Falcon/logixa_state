import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/core.dart';

class _TestStore extends LxStore {
  late final LxSignal<int> count = signal<int>(0, debugLabel: 'count');
  late final LxSignal<int> multiplier = signal<int>(
    2,
    debugLabel: 'multiplier',
  );
  late final LxComputed<int> product = computed<int>(
    () => count.value * multiplier.value,
    debugLabel: 'product',
  );
  late final LxAsyncSignal<String> profile = asyncSignal<String>(
    loader: () async => 'Loaded:${count.peek()}',
    debugLabel: 'profile',
  );

  bool initCalled = false;
  bool disposeCalled = false;

  @override
  void onInit() {
    initCalled = true;
  }

  @override
  void onDispose() {
    disposeCalled = true;
  }
}

void main() {
  tearDown(() {
    LxStateEngine.observer = null;
  });

  group('LxSignal & LxComputed & LxBatch', () {
    test('deduplicates equal writes and tracks dependencies dynamically', () {
      final flag = LxSignal<bool>(true);
      final left = LxSignal<int>(10);
      final right = LxSignal<int>(20);

      var computeCount = 0;
      final selected = LxComputed<int>(() {
        computeCount++;
        return flag.value ? left.value : right.value;
      });

      var listenerCalls = 0;
      selected.addListener(() => listenerCalls++);

      expect(selected.value, 10);
      expect(computeCount, 1);

      // Writing same value should not trigger listeners or recompute.
      left.value = 10;
      expect(computeCount, 1);
      expect(listenerCalls, 0);

      // Updating active branch notifies once.
      left.value = 15;
      expect(selected.value, 15);
      expect(listenerCalls, 1);

      // Switch branch to right; old dependency left must unsubscribe.
      flag.value = false;
      expect(selected.value, 20);
      expect(listenerCalls, 2);

      final callsBeforeDeadLeftWrite = computeCount;
      left.value = 99;
      expect(computeCount, callsBeforeDeadLeftWrite);
      expect(listenerCalls, 2);

      selected.dispose();
      flag.dispose();
      left.dispose();
      right.dispose();
    });

    test('LxBatch coalesces multiple mutations into one notification pass', () {
      final first = LxSignal<int>(1);
      final second = LxSignal<int>(2);
      final sum = LxComputed<int>(() => first.value + second.value);

      var notifyCount = 0;
      sum.addListener(() => notifyCount++);

      LxBatch.run(() {
        first.value = 10;
        second.value = 20;
        expect(notifyCount, 0);
      });

      expect(sum.value, 30);
      expect(notifyCount, 1);

      sum.dispose();
      first.dispose();
      second.dispose();
    });

    test('detects circular dependencies safely', () {
      late LxComputed<int> a;
      late LxComputed<int> b;

      a = LxComputed<int>(() => b.value + 1);
      b = LxComputed<int>(() => a.value + 1);

      expect(() => a.value, throwsStateError);
    });

    test('lxUntracked suppresses dependency subscription', () {
      final tracked = LxSignal<int>(1);
      final untracked = LxSignal<int>(100);
      var runs = 0;

      final derived = LxComputed<int>(() {
        runs++;
        return tracked.value + lxUntracked(() => untracked.value);
      })..addListener(() {});
      expect(derived.value, 101);
      expect(runs, 1);

      untracked.value = 200;
      expect(runs, 1);

      tracked.value = 2;
      expect(derived.value, 202);
      expect(runs, 2);

      derived.dispose();
      tracked.dispose();
      untracked.dispose();
    });
  });

  group('LxAsyncSignal', () {
    test('ignores stale out-of-order async responses', () async {
      final slowCompleter = Completer<String>();
      final fastCompleter = Completer<String>();
      final asyncSignal = LxAsyncSignal<String>();

      final slowFuture = asyncSignal.run(() => slowCompleter.future);
      expect(asyncSignal.value.isLoading, isTrue);

      final fastFuture = asyncSignal.run(() => fastCompleter.future);
      fastCompleter.complete('fast-new');
      expect(await fastFuture, 'fast-new');
      expect(asyncSignal.value, const LxAsyncData<String>('fast-new'));

      // Stale slow request finishes after fast request: must NOT overwrite.
      slowCompleter.complete('slow-stale');
      expect(await slowFuture, isNull);
      expect(asyncSignal.value, const LxAsyncData<String>('fast-new'));

      asyncSignal.dispose();
    });

    test('retains previousData on error when reload fails', () async {
      var shouldFail = false;
      final signal = LxAsyncSignal<int>(
        loader: () async {
          if (shouldFail) {
            throw StateError('network down');
          }
          return 42;
        },
      );

      await signal.reload();
      expect(signal.value, const LxAsyncData<int>(42));

      shouldFail = true;
      await signal.reload();
      expect(signal.value.hasError, isTrue);
      expect(signal.value.previousData, 42);
      expect(signal.value.valueOrNull, 42);

      signal.dispose();
    });
  });

  group('LxStore & LxStateObserver', () {
    test('emits lifecycle, change, error, and dispose audit events', () async {
      final events = <String>[];
      LxStateEngine.observer = LxCallbackStateObserver((
        event,
        context, {
        error,
        stackTrace,
      }) {
        events.add('$event:${context['label'] ?? context['store']}');
      });

      final store = _TestStore()..initialize();
      expect(store.initCalled, isTrue);

      store.count.value = 3;
      expect(store.product.value, 6);

      await store.profile.run(() async => throw ArgumentError('boom'));
      store.dispose();

      expect(store.disposeCalled, isTrue);
      expect(store.count.isDisposed, isTrue);
      expect(store.product.isDisposed, isTrue);
      expect(events, contains('state.create:_TestStore'));
      expect(events, contains('state.change:count'));
      expect(events, contains('state.error:profile'));
      expect(events, contains('state.dispose:_TestStore'));
    });
  });
}
