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

      test('LxBloc processes interleaved async dispatches deterministically in '
          'FIFO arrival order', () async {
        final bloc = LxBloc<List<int>, int>(
          initialState: const <int>[],
          reducer: (state, action) =>
              List<int>.unmodifiable(<int>[...state, action]),
        );

        await Future.wait([
          Future<void>.delayed(
            const Duration(milliseconds: 2),
            () => bloc.dispatch(1),
          ),
          Future<void>.delayed(
            const Duration(milliseconds: 1),
            () => bloc.dispatch(2),
          ),
          Future<void>(() => bloc.dispatch(3)),
        ]);

        expect(bloc.value, const <int>[3, 2, 1]);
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
    },
  );
}
