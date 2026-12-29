import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/core.dart';

void main() {
  group('CommandResult<T> (P2-7)', () {
    test('success exposes the value and isSuccess', () async {
      final command = LxCommand<int, String>((value) async => value.length);
      final result = await command.run(args: 'abc');

      expect(result, const LxCommandResultSuccess<int>(3));
      expect(result.isSuccess, isTrue);
      expect(result.isFailure, isFalse);
      expect(result.isCancelled, isFalse);
      expect(result.valueOrNull, 3);
      expect(result.errorOrNull, isNull);
    });

    test('failure exposes error and stack trace, never throws', () async {
      final command = LxCommandVoid<int>(() async => throw StateError('boom'));
      final result = await command.run();

      expect(result, isA<LxCommandResultFailure<int>>());
      expect(result.isFailure, isTrue);
      expect(result.isSuccess, isFalse);
      expect(result.errorOrNull, isA<StateError>());
      expect((result as LxCommandResultFailure<int>).stackTrace, isNotNull);
      expect(result.valueOrNull, isNull);
    });

    test('disposed command reports cancelled(disposed)', () async {
      final command = LxCommandVoid<int>(() async => 1)..dispose();

      expect(
        await command.run(),
        const LxCommandResultCancelled<int>(
          LxCommandCancellationReason.disposed,
        ),
      );
    });

    test('concurrent run is rejected with cancelled(alreadyRunning)', () async {
      final gate = Completer<int>();
      final command = LxCommandVoid<int>(() => gate.future);

      final first = command.run();
      final second = await command.run();
      expect(
        second,
        const LxCommandResultCancelled<int>(
          LxCommandCancellationReason.alreadyRunning,
        ),
      );

      gate.complete(5);
      expect(await first, const LxCommandResultSuccess<int>(5));
    });

    test(
      'cancel supersedes an in-flight run with cancelled(superseded)',
      () async {
        final gate = Completer<int>();
        final command = LxCommandVoid<int>(() => gate.future);

        final pending = command.run();
        command.cancel();
        gate.complete(9);

        expect(
          await pending,
          const LxCommandResultCancelled<int>(
            LxCommandCancellationReason.superseded,
          ),
        );
      },
    );

    test(
      'a superseded failure is reported as cancelled, not failure',
      () async {
        final gate = Completer<int>();
        final command = LxCommand<int, String>(
          (value) async {
            await gate.future;
            throw StateError('late failure');
          },
          restrict: false,
        );

        final runA = command.run(args: 'a');
        // A newer run supersedes runA before it throws.
        final runB = command.run(args: 'b');
        gate.complete(1);
        // runB also throws, but it is the newest run, so it reports failure.
        expect(await runA, isA<LxCommandResultCancelled<int>>());
        expect(await runB, isA<LxCommandResultFailure<int>>());
        expect(command.value, isA<LxCommandFailure<int>>());
      },
    );

    test('result value types are strongly typed per command T', () {
      const CommandResult<String> ok = LxCommandResultSuccess<String>('done');
      expect(ok.valueOrNull, 'done');
      expect(ok, const LxCommandResultSuccess<String>('done'));
      expect(ok, isNot(const LxCommandResultSuccess<String>('other')));
      expect(
        const LxCommandResultCancelled<String>(
          LxCommandCancellationReason.disposed,
        ),
        isNot(
          const LxCommandResultCancelled<String>(
            LxCommandCancellationReason.superseded,
          ),
        ),
      );
    });

    test('switching on the sealed result is exhaustive', () async {
      final command = LxCommand<int, String>((value) async => value.length);
      final result = await command.run(args: 'hello');
      final label = switch (result) {
        LxCommandResultSuccess(:final value) => 'ok:$value',
        LxCommandResultFailure(:final error) => 'err:$error',
        LxCommandResultCancelled(:final reason) => 'cancelled:${reason.name}',
      };
      expect(label, 'ok:5');
    });
  });
}
