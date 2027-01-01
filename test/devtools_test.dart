import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/core.dart';

void main() {
  group('LxDevTools', () {
    test('records change events with label, owner type and values', () {
      final count = LxSignal<int>(0, debugLabel: 'count');
      final devtools = LxDevTools()..install();
      addTearDown(devtools.dispose);

      count
        ..value = 1
        ..value = 2;

      final changes = devtools.eventsOf(LxDevToolsEventKind.change);
      expect(changes, hasLength(2));
      expect(changes.first.label, 'count');
      expect(changes.first.previousValue, 0);
      expect(changes.first.nextValue, 1);
      expect(changes.last.nextValue, 2);
      expect(changes.first.sequence, lessThan(changes.last.sequence));
    });

    test('respects capacity by evicting the oldest events', () {
      final count = LxSignal<int>(0);
      final devtools = LxDevTools(capacity: 3)..install();
      addTearDown(devtools.dispose);

      for (var i = 1; i <= 6; i++) {
        count.value = i;
      }

      expect(devtools.length, 3);
      expect(
        devtools.events.map((event) => event.nextValue).toList(),
        <int>[4, 5, 6],
      );
    });

    test('chains to the previously installed observer', () {
      final forwarded = <Object?>[];
      final previous = _ForwardingObserver(forwarded);
      final savedObserver = LxStateEngine.observer;
      LxStateEngine.observer = previous;
      addTearDown(() => LxStateEngine.observer = savedObserver);

      final count = LxSignal<int>(0);
      final devtools = LxDevTools()..install();
      addTearDown(devtools.dispose);

      count.value = 1;

      expect(forwarded, hasLength(1));
      expect(forwarded.single, 1);
      expect(devtools.events, hasLength(1));

      devtools.uninstall();
      expect(LxStateEngine.observer, same(previous));
    });

    test('records errors reported through the engine observer', () {
      final devtools = LxDevTools()..install();
      addTearDown(devtools.dispose);

      LxStateEngine.notifyError(null, StateError('boom'), StackTrace.current);

      final errors = devtools.eventsOf(LxDevToolsEventKind.error);
      expect(errors, hasLength(1));
      expect(errors.single.error, isA<StateError>());
    });

    test('exportJson round-trips the captured events', () {
      final count = LxSignal<int>(0, debugLabel: 'counter');
      final devtools = LxDevTools()..install();
      addTearDown(devtools.dispose);

      count.value = 3;

      final decoded = jsonDecode(devtools.exportJson()) as List<Object?>;
      expect(decoded, hasLength(1));
      final first = decoded.single! as Map<String, Object?>;
      expect(first['kind'], 'change');
      expect(first['label'], 'counter');
      expect(first['next'], '3');
      expect(devtools.exportJson(pretty: true), contains('\n'));
    });

    test('dispose uninstalls and clears the buffer', () {
      final count = LxSignal<int>(0);
      final devtools = LxDevTools()..install();
      final observerDuringInstall = LxStateEngine.observer;

      count.value = 1;
      devtools.dispose();

      expect(devtools.isDisposed, isTrue);
      expect(devtools.isEmpty, isTrue);
      expect(LxStateEngine.observer, isNot(same(observerDuringInstall)));
    });

    test('install is idempotent and does not double record', () {
      final count = LxSignal<int>(0);
      final devtools = LxDevTools()
        ..install()
        ..install();
      addTearDown(devtools.dispose);

      count.value = 1;

      expect(devtools.length, 1);
    });
  });
}

class _ForwardingObserver extends LxStateObserver {
  const _ForwardingObserver(this.seen);

  final List<Object?> seen;

  @override
  void onChange(LxStateChange<Object?> change) => seen.add(change.nextValue);
}
