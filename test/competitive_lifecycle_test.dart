import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/logixa_state.dart';

class _ChurnStore extends LxStore {
  late final LxSignal<int> counter = signal<int>(
    0,
    debugLabel: 'churn.counter',
  );
  late final LxAsyncSignal<String> remote = asyncSignal<String>(
    debugLabel: 'churn.remote',
  );

  int disposeCalls = 0;

  @override
  void onDispose() {
    disposeCalls++;
  }
}

void main() {
  group('Competitive stress, leak, and glitch freedom', () {
    testWidgets('zero memory/listener leaks across 200 mount/unmount cycles', (
      tester,
    ) async {
      final created = <_ChurnStore>[];
      var visible = true;
      late StateSetter hostSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              if (!visible) return const SizedBox.shrink();
              return LxScope<_ChurnStore>(
                create: (_) {
                  final s = _ChurnStore();
                  created.add(s);
                  return s;
                },
                child: Builder(
                  builder: (innerContext) {
                    final store = innerContext.readLx<_ChurnStore>();
                    return LxWatch((_) => Text('${store.counter.value}'));
                  },
                ),
              );
            },
          ),
        ),
      );

      for (var i = 0; i < 200; i++) {
        hostSetState(() => visible = false);
        await tester.pump();
        hostSetState(() => visible = true);
        await tester.pump();
      }
      hostSetState(() => visible = false);
      await tester.pump();

      expect(created.length, 201);
      for (final store in created) {
        expect(store.isDisposed, isTrue);
        expect(store.disposeCalls, 1);
        expect(store.counter.isDisposed, isTrue);
      }
    });

    test(
      'disposing store while LxAsyncSignal is pending never leaks or writes',
      () async {
        final completer = Completer<String>();
        final store = _ChurnStore()..initialize();

        final pending = store.remote.run(() => completer.future);
        expect(store.remote.value.isLoading, isTrue);

        store.dispose();
        completer.complete('late-payload');
        expect(await pending, isNull);
        expect(store.isDisposed, isTrue);
        expect(store.remote.isDisposed, isTrue);
      },
    );

    test(
      'batched diamond graph notifies downstream once with consistent value',
      () {
        final source = LxSignal<int>(1, debugLabel: 'root');
        final left = LxComputed<int>(() => source.value * 2);
        final right = LxComputed<int>(() => source.value * 3);
        final diamond = LxComputed<int>(() => left.value + right.value);

        final seen = <int>[];
        diamond.addListener(() => seen.add(diamond.peek()));

        LxBatch.run(() {
          source.value = 10;
        });
        // Evaluating diamond observes coherent (20 + 30 = 50), fired once.
        expect(seen, <int>[50]);

        diamond.dispose();
        left.dispose();
        right.dispose();
        source.dispose();
      },
    );

    test('handles 2000 reactive signals fanout without errors', () {
      final root = LxSignal<int>(0);
      final leaves = List<LxComputed<int>>.generate(
        2000,
        (i) => LxComputed<int>(() => root.value + i),
      );

      var hits = 0;
      for (final leaf in leaves) {
        leaf.addListener(() => hits++);
      }

      root.value = 42;
      expect(hits, 2000);
      expect(leaves.last.value, 2041);

      for (final leaf in leaves) {
        leaf.dispose();
      }
      root.dispose();
    });
  });
}
