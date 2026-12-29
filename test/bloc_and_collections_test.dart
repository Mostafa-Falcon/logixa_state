// Cascades obscure multi-step arrange/act sequencing in this tests file.
// ignore_for_file: cascade_invocations
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/core.dart';

enum _CounterAction { increment, decrement, reset, explode }

typedef _CounterMiddleware = LxMiddleware<int, _CounterAction>;

class _CounterBloc extends LxBloc<int, _CounterAction> {
  _CounterBloc({
    int initial = 0,
    super.middleware = const [],
  }) : super(
         initialState: initial,
         reducer: (state, action) => switch (action) {
           _CounterAction.increment => state + 1,
           _CounterAction.decrement => state - 1,
           _CounterAction.reset => 0,
           _CounterAction.explode => throw StateError('boom'),
         },
       );
}

class _CounterStore extends LxStore with LxBlocMixin<int, _CounterAction> {
  int decrementCount = 0;

  @override
  int initialState() => 5;

  @override
  int reduce(int state, _CounterAction action) => switch (action) {
    _CounterAction.increment => state + 1,
    _CounterAction.decrement => state - 1,
    _CounterAction.reset => 0,
    _CounterAction.explode => throw StateError('boom'),
  };

  @override
  List<_CounterMiddleware> get middlewares => [
    (int state, _CounterAction action, LxReducer<int, _CounterAction> next) {
      if (action == _CounterAction.decrement) {
        decrementCount++;
      }
      return next(state, action);
    },
  ];
}

class _SingleQueryKey extends LxKey {
  const _SingleQueryKey(this.id);

  final String id;

  @override
  List<Object?> get props => [id];
}

void main() {
  group('LxBloc reducer pipeline', () {
    test('dispatches through pure reducer and updates reactive state', () {
      final bloc = _CounterBloc();
      final events = <String>[];
      bloc.stream.listen((t) => events.add('${t.currentState}->${t.state}'));

      expect(bloc.value, 0);
      bloc.dispatch(_CounterAction.increment);
      bloc.dispatch(_CounterAction.increment);
      bloc.dispatch(_CounterAction.decrement);

      expect(bloc.value, 1);
      expect(events, ['0->1', '1->2', '2->1']);
      expect(bloc.read(), 1);
      bloc.dispose();
      expect(bloc.isDisposed, isTrue);
    });

    test('stream listeners observe the new state, not the previous one', () {
      final bloc = _CounterBloc();
      // The transition stream is a synchronous broadcast, so a listener that
      // reads `bloc.value` must already see the committed `next` state.
      final observed = <int>[];
      final subscription = bloc.stream.listen((t) {
        expect(t.state, bloc.value);
        observed.add(bloc.value);
      });
      addTearDown(subscription.cancel);

      bloc.dispatch(_CounterAction.increment);
      bloc.dispatch(_CounterAction.increment);

      expect(observed, <int>[1, 2]);
      bloc.dispose();
    });

    test('middleware can gate and transform actions', () {
      var blocked = 0;
      final bloc = _CounterBloc(
        middleware: [
          (
            int state,
            _CounterAction action,
            LxReducer<int, _CounterAction> next,
          ) {
            if (action == _CounterAction.reset) {
              blocked++;
              return state; // block reset entirely
            }
            return next(state, action);
          },
        ],
      );

      bloc.dispatch(_CounterAction.increment);
      bloc.dispatch(_CounterAction.reset);
      expect(bloc.value, 1);
      expect(blocked, 1);
      bloc.dispose();
    });

    test('tryDispatch reports reducer errors to the observer', () {
      final errors = <String>[];
      LxStateEngine.observer = LxCallbackStateObserver((
        event,
        context, {
        error,
        stackTrace,
      }) {
        errors.add('$event:${error.runtimeType}');
      });
      addTearDown(() => LxStateEngine.observer = null);

      final bloc = _CounterBloc();
      final result = bloc.tryDispatch(_CounterAction.explode);

      expect(result, isNull);
      expect(errors, contains('state.error:StateError'));
      bloc.dispose();
    });

    test('dispatched actions after dispose throw meaningful error', () {
      final bloc = _CounterBloc();
      bloc.dispose();
      expect(
        () => bloc.dispatch(_CounterAction.reset),
        throwsA(isA<StateError>()),
      );
    });

    test('observer events carry structured maps for telemetry', () {
      final events = <String>[];
      final contexts = <Map<String, Object?>>[];
      LxStateEngine.observer = LxCallbackStateObserver((
        event,
        context, {
        error,
        stackTrace,
      }) {
        events.add(event);
        contexts.add(context);
      });
      addTearDown(() => LxStateEngine.observer = null);

      final bloc = _CounterBloc();
      bloc.dispatch(_CounterAction.increment);

      expect(events, contains('state.change'));
      final changeContext = contexts[events.indexOf('state.change')];
      expect(changeContext['label'], isA<String>());
      expect(changeContext['owner'], 'LxSignal<int>');
      expect(changeContext['next'], '1');
      // Disposing the store emits the observer's dispose notification.
      final store = _CounterStore();
      store.dispose();
      expect(events, contains('state.dispose'));
    });

    test('dispatchDeferred executes asynchronously', () async {
      final bloc = _CounterBloc();
      bloc.dispatchDeferred(_CounterAction.increment);
      expect(bloc.value, 0);
      await Future<void>.delayed(Duration.zero);
      expect(bloc.value, 1);
      bloc.dispose();
    });

    test('addMiddleware can be added and removed at runtime', () {
      final bloc = _CounterBloc();
      var calls = 0;
      final remove = bloc.addMiddleware((state, action, next) {
        calls++;
        return next(state, action);
      });
      bloc.dispatch(_CounterAction.increment);
      expect(calls, 1);
      remove();
      bloc.dispatch(_CounterAction.increment);
      expect(calls, 1);
      bloc.dispose();
    });
  });

  group('LxBlocMixin', () {
    test('binds bloc lifecycle to LxStore auto-disposal', () {
      final store = _CounterStore();
      store.initialize();
      expect(store.value, 5);
      store.dispatch(_CounterAction.increment);
      expect(store.value, 6);
      expect(store.decrementCount, 0);
      store.dispatch(_CounterAction.decrement);
      expect(store.value, 5);
      expect(store.decrementCount, 1);

      var notified = 0;
      store.state.addListener(() => notified++);
      store.dispatch(_CounterAction.increment);
      expect(notified, 1);

      store.dispose();
      expect(store.isDisposed, isTrue);
      // Accessing the disposed state signal is safe and reports disposed.
      expect(store.value, 6);
    });

    test('emits transitions on the mixin stream', () async {
      final store = _CounterStore();
      store.initialize();
      final transitions = <LxTransition<int, _CounterAction>>[];
      final sub = store.transitions.listen(transitions.add);
      store.dispatch(_CounterAction.increment);
      expect(transitions.single.action, _CounterAction.increment);
      await sub.cancel();
      store.dispose();
    });
  });

  group('LxItems', () {
    test('mutates immutable snapshots and notifies listeners', () {
      final items = LxItems<String>(initialItems: ['a', 'b']);
      var notifications = 0;
      items.items.addListener(() => notifications++);

      items.add('c');
      items.insert(0, 'z');
      items.updateAt(1, 'updated');
      items.remove('c');
      items.removeAt(0);

      expect(items.items.value, ['updated', 'b']);
      expect(notifications, 5);
      expect(items.length, 2);
      expect(items.isNotEmpty, isTrue);

      items.replaceAll(['x']);
      expect(items.items.value, ['x']);
      items.clear();
      expect(items.isEmpty, isTrue);
      items.dispose();
      expect(items.isDisposed, isTrue);
    });

    test('ignores redundant structural writes', () {
      final items = LxItems<int>(initialItems: [1, 2]);
      var notifications = 0;
      items.items.addListener(() => notifications++);
      items.removeAt(99);
      items.updateAt(-1, 5);
      items.clear();
      items.clear();
      expect(notifications, 1);
      items.dispose();
    });
  });

  group('LxHistory', () {
    test('supports commit, undo, redo with bounded stacks', () async {
      final history = LxHistory<int>(initialState: 0, maxHistory: 3);

      history.commit(1);
      history.commit(2);
      history.commit(3);
      history.commit(4);
      expect(history.value, 4);
      expect(history.undoDepth, 3);

      expect(history.undo(), isTrue);
      expect(history.value, 3);
      expect(history.redo(), isTrue);
      expect(history.value, 4);

      history.commit(5);
      expect(history.canRedo, isFalse);
      expect(history.value, 5);

      expect(history.transitionCount, greaterThan(0));
      expect(history.transitions.length, lessThanOrEqualTo(3));
      expect(history.undo(), isTrue);
      history.dispose();
      expect(history.isDisposed, isTrue);
      await Future<void>.delayed(Duration.zero);
    });

    test('undo/redo return false when stack empty', () {
      final history = LxHistory<int>(initialState: 0);
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);
      expect(history.undo(), isFalse);
      expect(history.redo(), isFalse);
      history.commit(1);
      history.commit(1); // no-op equality
      expect(history.undoDepth, 1);
      history.dispose();
    });

    test('clearHistory empties both stacks but keeps state', () {
      final history = LxHistory<int>(initialState: 0);
      history.commit(1);
      history.commit(2);
      history.undo();
      history.clearHistory();
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);
      expect(history.value, 1);
      history.dispose();
    });

    test('stays bounded under heavy commit load', () {
      final history = LxHistory<int>(initialState: 0, maxHistory: 50);

      // 10x the configured cap: all three internal collections must stay
      // capped at maxHistory, proving no unbounded retention on hot paths.
      for (var i = 1; i <= 500; i++) {
        history.commit(i);
      }

      expect(history.value, 500);
      expect(history.undoDepth, 50);
      expect(history.redoDepth, 0);
      expect(history.transitionCount, 50);
      expect(history.transitions, hasLength(50));
      // Oldest retained entry is the 50th most recent commit.
      expect(history.transitions.first.state, 451);
      expect(history.transitions.last.state, 500);

      history.dispose();
    });

    test('undo/redo churn keeps both stacks bounded', () {
      final history = LxHistory<int>(initialState: 0, maxHistory: 20);
      for (var i = 1; i <= 100; i++) {
        history.commit(i);
      }

      // Interleave undo/redo repeatedly; neither stack may exceed the cap.
      for (var i = 0; i < 200; i++) {
        history.undo();
        history.redo();
      }

      expect(history.undoDepth, lessThanOrEqualTo(20));
      expect(history.redoDepth, lessThanOrEqualTo(20));
      expect(history.transitionCount, lessThanOrEqualTo(20));

      history.dispose();
    });

    test('dispose releases retained history and transitions', () {
      final history = LxHistory<int>(initialState: 0, maxHistory: 10);
      for (var i = 1; i <= 10; i++) {
        history.commit(i);
      }
      expect(history.undoDepth, 10);
      expect(history.transitionCount, 10);

      history.dispose();

      // Disposed history must not pin state snapshots or accept new writes.
      expect(history.undoDepth, 0);
      expect(history.redoDepth, 0);
      expect(history.transitionCount, 0);
      expect(history.undo(), isFalse);
      expect(history.redo(), isFalse);
      history.commit(11);
      expect(history.value, 10);
    });
  });

  group('LxSignalFamily', () {
    test('lazily builds per-key signals and disposes together', () {
      final family = LxSignalFamily<String, int>(
        (key) => LxSignal<int>(key.length),
      );

      expect(family.length, 0);
      expect(family.peek('abc'), isNull);
      expect(family.contains('abc'), isFalse);

      expect(family['abc'].value, 3);
      expect(family.contains('abc'), isTrue);
      expect(identical(family['abc'], family['abc']), isTrue);

      final signal = family['abc'];
      family.remove('abc');
      expect(signal.isDisposed, isTrue);
      expect(family.contains('abc'), isFalse);

      family['x'].value;
      family.dispose();
      expect(family.isDisposed, isTrue);
      expect(() => family['new'], throwsStateError);
    });
  });

  group('LxQuery', () {
    test('refresh, ensureLoaded, stale supersede and disposal', () async {
      var calls = 0;
      final query = LxQuery<int>(
        queryFn: () async {
          calls++;
          return calls * 10;
        },
      );

      expect(query.isLoading, isTrue);
      expect(await query.refresh(), 10);
      expect(query.hasData, isTrue);
      expect(query.data, 10);

      expect(await query.ensureLoaded(), 10);
      expect(calls, 1);

      final refetched = await query.refresh();
      expect(refetched, 20);
      expect(calls, 2);
      query.dispose();
      expect(query.isDisposed, isTrue);
    });

    test('concurrent ensureLoaded calls share one request', () async {
      var calls = 0;
      final gate = Completer<int>();
      final query = LxQuery<int>(
        queryFn: () {
          calls++;
          return gate.future;
        },
      );

      // Two callers before the first request resolves: one loader invocation.
      final first = query.ensureLoaded();
      final second = query.ensureLoaded();
      gate.complete(42);
      expect(await first, 42);
      expect(await second, 42);
      expect(calls, 1);
      expect(query.hasData, isTrue);

      // Once data exists, ensureLoaded is a no-op.
      expect(await query.ensureLoaded(), 42);
      expect(calls, 1);
      query.dispose();
    });

    test(
      'ensureLoaded retries after a failure because no data exists',
      () async {
        var calls = 0;
        final query = LxQuery<int>(
          queryFn: () async {
            calls++;
            if (calls == 1) throw StateError('offline');
            return 7;
          },
        );

        expect(await query.ensureLoaded(), isNull);
        expect(query.hasError, isTrue);
        // A failed query still has no data, so ensureLoaded tries again.
        expect(await query.ensureLoaded(), 7);
        expect(calls, 2);
        expect(query.hasData, isTrue);
        query.dispose();
      },
    );

    test('captures errors without losing cancellation semantics', () async {
      final completer = Completer<int>();
      final query = LxQuery<int>(queryFn: () => completer.future);
      final future = query.refresh();
      completer.completeError(StateError('boom'));
      expect(await future, isNull);
      expect(query.hasError, isTrue);
      expect(query.error, isA<StateError>());
      query.dispose();
    });
  });

  group('LxKey equality', () {
    test('compares structurally', () {
      expect(const _SingleQueryKey('a'), const _SingleQueryKey('a'));
      expect(
        const _SingleQueryKey('a').hashCode,
        const _SingleQueryKey('a').hashCode,
      );
      expect(const _SingleQueryKey('a'), isNot(const _SingleQueryKey('b')));
    });
  });
}
