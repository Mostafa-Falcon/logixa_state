import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/core.dart';

void main() {
  group(
    'Audit contracts: LxHistory, LxBloc concurrency & LxComputed cleanup',
    () {
      test('LxHistory preserves bounded immutable transitions and clears on '
          'dispose', () {
        final history = LxHistory<int>(initialState: 0, maxHistory: 3)
          ..commit(1)
          ..commit(2)
          ..commit(3)
          ..commit(4);

        // Bounded to maxHistory == 3
        expect(history.undoDepth, 3);
        expect(history.value, 4);
        expect(history.transitions, hasLength(3));
        expect(
          () => (history.transitions as List).clear(),
          throwsUnsupportedError,
        );

        expect(history.undo(), isTrue);
        expect(history.value, 3);
        expect(history.redo(), isTrue);
        expect(history.value, 4);

        history.dispose();
        expect(history.isDisposed, isTrue);
        expect(history.canUndo, isFalse);
        expect(history.canRedo, isFalse);
        expect(history.transitions, isEmpty);
      });

      test('LxBloc applies dispatches in the exact order they arrive, even '
          'when they come from interleaved async callbacks', () async {
        final bloc = LxBloc<List<int>, int>(
          initialState: const <int>[],
          reducer: (state, action) =>
              List<int>.unmodifiable(<int>[...state, action]),
        );

        // Dispatch order is controlled explicitly with completers: the
        // previous wall-clock delays (1ms vs 2ms) could complete in either
        // order on a loaded machine and made this test flaky.
        final firstArrived = Completer<void>();
        final secondArrived = Completer<void>();

        final slow = firstArrived.future.then((_) => bloc.dispatch(1));
        final middle = secondArrived.future.then((_) => bloc.dispatch(2));
        final fast = Future<void>.value().then((_) => bloc.dispatch(3));

        // 3 is dispatched synchronously in its microtask; 1 and 2 only after
        // the completers fire, in that order.
        await fast;
        firstArrived.complete();
        await slow;
        secondArrived.complete();
        await middle;

        expect(bloc.value, const <int>[3, 1, 2]);
        bloc.dispose();
      });

      test(
        'LxQuery drops stale response when superseded by refresh()',
        () async {
          var call = 0;
          final firstGate = Completer<String>();
          final secondGate = Completer<String>();

          final query = LxQuery<String>(
            queryFn: () {
              call++;
              return call == 1 ? firstGate.future : secondGate.future;
            },
          );

          final f1 = query.refresh();
          final f2 = query.refresh();

          secondGate.complete('fresh-2');
          expect(await f2, 'fresh-2');

          firstGate.complete('stale-1');
          expect(await f1, isNull);
          expect(query.data, 'fresh-2');

          query.dispose();
        },
      );

      test(
        'LxBloc commits next state before onTransition and isolates throwing '
        'callbacks',
        () {
          final reportedErrors = <Object>[];
          final seenValueInHook = <int>[];
          final previousListenerHook = LxStateEngine.onListenerError;
          LxStateEngine.onListenerError = (event, error, stackTrace) {
            reportedErrors.add(error);
          };
          addTearDown(
            () => LxStateEngine.onListenerError = previousListenerHook,
          );

          final bloc = LxBloc<int, int>(
            initialState: 0,
            reducer: (state, action) => state + action,
            onTransition: (transition) {
              seenValueInHook.add(transition.state);
              if (transition.action == 99) {
                throw StateError('observer crash');
              }
            },
          );
          addTearDown(bloc.dispose);

          late final LxBloc<int, int> selfObservingBloc;
          int? valueSeenDuringHook;
          selfObservingBloc = LxBloc<int, int>(
            initialState: 10,
            reducer: (state, action) => state + action,
            onTransition: (transition) {
              valueSeenDuringHook = selfObservingBloc.value;
            },
          );
          addTearDown(selfObservingBloc.dispose);

          selfObservingBloc.dispatch(5);
          expect(valueSeenDuringHook, 15);
          expect(selfObservingBloc.value, 15);

          // Throwing inside onTransition still commits state and reports error.
          bloc.dispatch(99);
          expect(bloc.value, 99);
          expect(seenValueInHook, <int>[99]);
          expect(reportedErrors.single, isA<StateError>());
        },
      );

      test(
        'LxBloc queues reentrant dispatches in FIFO order and chains '
        'currentState correctly',
        () {
          final transitions = <LxTransition<int, int>>[];
          late final LxBloc<int, int> bloc;
          bloc = LxBloc<int, int>(
            initialState: 0,
            reducer: (state, action) => state + action,
            onTransition: (transition) {
              transitions.add(transition);
              // A hook that dispatches again must not recurse: the nested
              // action is queued and applied after the current transition.
              if (transition.action == 1) {
                bloc.dispatch(10);
              }
              if (transition.action == 10) {
                bloc.dispatch(100);
              }
            },
          );
          addTearDown(bloc.dispose);

          final outerResult = bloc.dispatch(1);

          // The outer call returns the state produced by its own action.
          expect(outerResult, 1);
          // Nested actions ran in FIFO order after the outer one.
          expect(bloc.value, 111);
          expect(
            transitions.map((t) => t.action).toList(),
            <int>[1, 10, 100],
          );
          expect(
            transitions.map((t) => t.currentState).toList(),
            <int>[0, 1, 11],
          );
          expect(
            transitions.map((t) => t.state).toList(),
            <int>[1, 11, 111],
          );
        },
      );

      test(
        'LxBloc drains queued reentrant dispatches even when a listener '
        'dispatches from the synchronous stream',
        () {
          final seen = <int>[];
          final bloc = LxBloc<int, int>(
            initialState: 0,
            reducer: (state, action) => state + action,
          );
          addTearDown(bloc.dispose);

          bloc.stream.listen((transition) {
            seen.add(transition.state);
            if (transition.action == 2) {
              bloc.dispatch(5);
            }
          });

          bloc.dispatch(2);
          expect(seen, <int>[2, 7]);
          expect(bloc.value, 7);
        },
      );
    },
  );
}
