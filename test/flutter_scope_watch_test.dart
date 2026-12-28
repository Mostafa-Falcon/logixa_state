import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/logixa_state.dart';
import 'package:material_ui/material_ui.dart';

class _CounterStore extends LxStore {
  late final LxSignal<int> count = signal<int>(0, debugLabel: 'counter.count');
  late final LxSignal<String> label = signal<String>(
    'initial',
    debugLabel: 'counter.label',
  );
  late final LxComputed<int> doubled = computed<int>(() => count.value * 2);

  bool disposedFlag = false;

  @override
  void onDispose() {
    disposedFlag = true;
  }
}

class _SecondaryStore extends LxStore {
  late final LxSignal<bool> active = signal<bool>(false);
}

void main() {
  group('LxScope, LxMultiScope, LxWatch & LxSelector', () {
    testWidgets('LxScope isolates store per subtree and auto-disposes', (
      tester,
    ) async {
      late _CounterStore capturedStore;
      var showScope = true;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return MaterialApp(
              home: Column(
                children: [
                  if (showScope)
                    LxScope<_CounterStore>(
                      create: (_) => _CounterStore(),
                      child: Builder(
                        builder: (innerContext) {
                          capturedStore = innerContext.readLx<_CounterStore>();
                          return LxWatch(
                            (_) => Text(
                              'Count: ${capturedStore.count.value}',
                            ),
                          );
                        },
                      ),
                    ),
                  TextButton(
                    onPressed: () => setState(() => showScope = false),
                    child: const Text('Unmount'),
                  ),
                ],
              ),
            );
          },
        ),
      );

      expect(find.text('Count: 0'), findsOneWidget);
      expect(capturedStore.isInitialized, isTrue);
      expect(capturedStore.isDisposed, isFalse);

      capturedStore.count.value = 5;
      await tester.pump();
      expect(find.text('Count: 5'), findsOneWidget);

      await tester.tap(find.text('Unmount'));
      await tester.pump();
      expect(capturedStore.disposedFlag, isTrue);
      expect(capturedStore.isDisposed, isTrue);
    });

    testWidgets(
      'LxWatch rebuilds only affected leaf without rebuilding sibling',
      (tester) async {
        final store = _CounterStore()..initialize();
        var siblingBuilds = 0;
        var countWatchBuilds = 0;
        var labelWatchBuilds = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: LxScope<_CounterStore>.value(
              value: store,
              child: Builder(
                builder: (context) {
                  siblingBuilds++;
                  final s = context.readLx<_CounterStore>();
                  return Column(
                    children: [
                      LxWatch((_) {
                        countWatchBuilds++;
                        return Text('C:${s.count.value}');
                      }),
                      LxWatch((_) {
                        labelWatchBuilds++;
                        return Text('L:${s.label.value}');
                      }),
                    ],
                  );
                },
              ),
            ),
          ),
        );

        expect(siblingBuilds, 1);
        expect(countWatchBuilds, 1);
        expect(labelWatchBuilds, 1);

        store.count.value = 1;
        await tester.pump();
        expect(siblingBuilds, 1);
        expect(countWatchBuilds, 2);
        expect(labelWatchBuilds, 1);
        expect(find.text('C:1'), findsOneWidget);

        store.dispose();
        expect(store.disposedFlag, isTrue);
      },
    );

    testWidgets('LxSelector rebuilds only when selected slice changes', (
      tester,
    ) async {
      final store = _CounterStore()..initialize();
      var selectorBuilds = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: LxScope<_CounterStore>.value(
            value: store,
            child: LxSelector<_CounterStore, bool>(
              selector: (s) => s.count.value.isEven,
              builder: (context, isEven, child) {
                selectorBuilds++;
                return Text('Even:$isEven');
              },
            ),
          ),
        ),
      );

      expect(find.text('Even:true'), findsOneWidget);
      expect(selectorBuilds, 1);

      // 0 -> 2 stays even: must NOT rebuild LxSelector builder.
      store.count.value = 2;
      await tester.pump();
      expect(selectorBuilds, 1);

      // 2 -> 3 changes evenness: must rebuild once.
      store.count.value = 3;
      await tester.pump();
      expect(selectorBuilds, 2);
      expect(find.text('Even:false'), findsOneWidget);

      store.dispose();
    });

    testWidgets('LxMultiScope composes multiple scopes cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LxMultiScope(
            scopes: [
              LxScope.create<_CounterStore>((_) => _CounterStore()),
              LxScope.create<_SecondaryStore>((_) => _SecondaryStore()),
            ],
            child: Builder(
              builder: (context) {
                final counter = context.readLx<_CounterStore>();
                final secondary = context.readLx<_SecondaryStore>();
                return LxWatch(
                  (_) => Text(
                    '${counter.doubled.value}-${secondary.active.value}',
                  ),
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('0-false'), findsOneWidget);
    });
  });
}
