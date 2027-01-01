import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/core.dart';

/// Store whose write count is observable to simulate a slow/failing backend.
class _SlowStore implements LxPersistStore {
  _SlowStore({this.delay = Duration.zero});

  final Map<String, String> data = <String, String>{};
  final Duration delay;
  final List<String> writes = <String>[];
  int reads = 0;
  Object? failOnWrite;
  Object? failOnRead;

  @override
  Future<String?> read(String key) async {
    reads++;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    final error = failOnRead;
    if (error != null) {
      Error.throwWithStackTrace(error, StackTrace.current);
    }
    return data[key];
  }

  @override
  Future<void> write(String key, String value) async {
    writes.add(key);
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    final error = failOnWrite;
    if (error != null) {
      Error.throwWithStackTrace(error, StackTrace.current);
    }
    data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    data.remove(key);
  }
}

void main() {
  group('LxPersist', () {
    test(
      'restores persisted values without echoing them back to storage',
      () async {
        final backend = _SlowStore()
          ..data['app.count'] = '7'
          ..data['app.name'] = '"Mostafa"';
        final count = LxSignal<int>(0);
        final name = LxSignal<String>('guest');
        final persist =
            LxPersist(
                store: backend,
                namespace: 'app',
                debounce: const Duration(milliseconds: 10),
              )
              ..bind('count', count)
              ..bind('name', name);

        final restored = await persist.restore();
        expect(restored, 2);
        expect(count.value, 7);
        expect(name.value, 'Mostafa');

        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(backend.writes, isEmpty);

        persist.dispose();
      },
    );

    test('debounces rapid mutations into a single write', () async {
      final backend = _SlowStore();
      final count = LxSignal<int>(0);
      final persist = LxPersist(
        store: backend,
        namespace: 'app',
        debounce: const Duration(milliseconds: 20),
      )..bind('count', count);

      count
        ..value = 1
        ..value = 2
        ..value = 3;
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(backend.writes, <String>['app.count']);
      expect(backend.data['app.count'], '3');

      persist.dispose();
    });

    test('flush writes immediately and bypasses the debounce window', () async {
      final backend = _SlowStore();
      final count = LxSignal<int>(0);
      final persist = LxPersist(
        store: backend,
        debounce: const Duration(seconds: 5),
      )..bind('count', count);

      count.value = 42;
      expect(await persist.flush(), isTrue);
      expect(backend.data['logixa_state.count'], '42');

      persist.dispose();
    });

    test('supports custom encode/decode for non-JSON values', () async {
      final backend = _SlowStore()..data['app.mode'] = '"dark"';
      final mode = LxSignal<String>('light');
      final persist = LxPersist(store: backend, namespace: 'app')
        ..bind<String>(
          'mode',
          mode,
          encode: (value) => value.toUpperCase(),
          decode: (raw) => (raw! as String).toLowerCase(),
        );

      expect(await persist.restore(), 1);
      expect(mode.value, 'dark');

      persist.dispose();
    });

    test('reports write failures without throwing into the signal', () async {
      final backend = _SlowStore()..failOnWrite = StateError('disk full');
      final errors = <String>[];
      final count = LxSignal<int>(0);
      final persist = LxPersist(
        store: backend,
        debounce: const Duration(milliseconds: 5),
        onError: (key, error, stackTrace) => errors.add('$key:$error'),
      )..bind('count', count);

      count.value = 5;
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(count.value, 5);
      expect(errors.single, contains('count'));
      expect(errors.single, contains('disk full'));

      persist.dispose();
    });

    test(
      'a corrupted value is reported and skipped while others restore',
      () async {
        final backend = _SlowStore()
          ..data['app.count'] = 'not-a-number'
          ..data['app.name'] = '"ok"';
        final errors = <String>[];
        final count = LxSignal<int>(10);
        final name = LxSignal<String>('');
        final persist =
            LxPersist(
                store: backend,
                namespace: 'app',
                onError: (key, error, stackTrace) => errors.add(key),
              )
              ..bind('count', count)
              ..bind('name', name);

        expect(await persist.restore(), 1);
        expect(errors, <String>['count']);
        expect(count.value, 10);
        expect(name.value, 'ok');

        persist.dispose();
      },
    );

    test('serializes per-key writes so older values never win', () async {
      final backend = _SlowStore(delay: const Duration(milliseconds: 15));
      final count = LxSignal<int>(0);
      final persist = LxPersist(
        store: backend,
        debounce: const Duration(milliseconds: 1),
      )..bind('count', count);

      count.value = 1;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      count.value = 2;
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(backend.data['logixa_state.count'], '2');

      persist.dispose();
    });

    test('dispose detaches listeners and cancels pending timers', () async {
      final backend = _SlowStore();
      final count = LxSignal<int>(0);
      final persist = LxPersist(
        store: backend,
        debounce: const Duration(milliseconds: 10),
      )..bind('count', count);

      count.value = 1;
      persist.dispose();
      expect(persist.isDisposed, isTrue);

      count.value = 2;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(backend.writes, isEmpty);
    });

    test('bind after dispose is ignored', () {
      final count = LxSignal<int>(0);
      final persist = LxPersist(store: _SlowStore())
        ..dispose()
        ..bind('count', count);
      expect(persist.keys.toList(), isEmpty);
    });
  });

  group('LxTest', () {
    test('record captures values in notification order', () {
      final count = LxSignal<int>(0);
      final recorder = LxTest.record(count);

      count
        ..value = 1
        ..value = 2
        ..value = 2; // equal value: no notification
      expect(recorder.values, <int>[1, 2]);
      expect(recorder.notifications.first.index, 0);
      expect(recorder.notifications.last.value, 2);

      recorder.dispose();
      count.value = 3;
      expect(recorder.count, 2);
    });

    test('captureChanges records transitions and restores the observer', () {
      final count = LxSignal<int>(0);
      final changes = LxTest.captureChanges(() {
        count
          ..value = 1
          ..value = 2;
      });
      expect(changes, hasLength(2));
      expect(changes.first.previousValue, 0);
      expect(changes.last.nextValue, 2);
      expect(LxStateEngine.observer, isNull);
    });

    test('valuesDuring records only during the action', () {
      final count = LxSignal<int>(0)..value = 99;
      final seen = LxTest.valuesDuring(count, () {
        count
          ..value = 1
          ..value = 2;
      });
      expect(seen, <int>[1, 2]);
    });

    test('disposeAll is idempotent and skips disposed items', () {
      final a = LxSignal<int>(0);
      final b = LxSignal<int>(1)..dispose();
      LxTest.disposeAll(<LxDisposable>[a, b]);
      expect(a.isDisposed, isTrue);
      expect(b.isDisposed, isTrue);
      LxTest.disposeAll(<LxDisposable>[a, b]);
    });
  });
}
