import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/logixa_state.dart';
import 'package:material_ui/material_ui.dart';

class _LazyStore extends LxStore {
  _LazyStore() {
    created++;
  }

  static int created = 0;

  late final LxSignal<int> count = signal<int>(0, debugLabel: 'lazy.count');
  late final LxAsyncSignal<String> async = asyncSignal<String>(
    loader: () async => 'loaded',
    debugLabel: 'lazy.async',
  );
}

void main() {
  tearDown(() {
    _LazyStore.created = 0;
  });

  group('LxProvider & lazy LxScope', () {
    testWidgets('LxProvider defers creation until first lookup', (
      tester,
    ) async {
      var lookup = false;
      late StateSetter rebuild;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return LxProvider<_LazyStore>(
                create: (_) => _LazyStore(),
                child: lookup
                    ? Builder(
                        builder: (context) {
                          final store = context.readLx<_LazyStore>();
                          return LxWatch((_) => Text('v:${store.count.value}'));
                        },
                      )
                    : const SizedBox.shrink(),
              );
            },
          ),
        ),
      );

      // Provider mounted but store never looked up -> not created.
      expect(_LazyStore.created, 0);

      rebuild(() => lookup = true);
      await tester.pump();

      expect(_LazyStore.created, 1);
      expect(find.text('v:0'), findsOneWidget);
    });

    testWidgets('LxProvider.value does not own store lifecycle', (
      tester,
    ) async {
      final store = _LazyStore()..initialize();
      await tester.pumpWidget(
        MaterialApp(
          home: LxProvider<_LazyStore>.value(
            value: store,
            child: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      expect(store.isDisposed, isFalse);
      store.dispose();
    });
  });

  group('LxAsyncBuilder & LxConsumer & LxListener', () {
    testWidgets('LxAsyncBuilder rebuilds across loading -> data transitions', (
      tester,
    ) async {
      final store = _LazyStore()..initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: LxScope<_LazyStore>.value(
            value: store,
            child: LxAsyncBuilder<String>(
              asyncSignal: store.async,
              builder: (context, state) => state.when(
                loading: (_) => const Text('loading'),
                data: (data) => Text('data:$data'),
                error: (_, _, _) => const Text('error'),
              ),
            ),
          ),
        ),
      );

      expect(find.text('loading'), findsOneWidget);

      await store.async.reload();
      await tester.pump();
      expect(find.text('data:loaded'), findsOneWidget);

      store.dispose();
    });

    testWidgets('LxConsumer reads store and rebuilds via LxWatch', (
      tester,
    ) async {
      final store = _LazyStore()..initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: LxScope<_LazyStore>.value(
            value: store,
            child: LxConsumer<_LazyStore>(
              builder: (context, s, _) => Text('c:${s.count.value}'),
            ),
          ),
        ),
      );

      expect(find.text('c:0'), findsOneWidget);
      store.count.value = 3;
      await tester.pump();
      expect(find.text('c:3'), findsOneWidget);
      store.dispose();
    });

    testWidgets('LxListener fires callbacks without rebuilding child', (
      tester,
    ) async {
      final store = _LazyStore()..initialize();
      var calls = 0;
      var childBuilds = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: LxScope<_LazyStore>.value(
            value: store,
            child: LxListener(
              listenable: store.count,
              listener: () => calls++,
              child: Builder(
                builder: (context) {
                  childBuilds++;
                  return const Text('static');
                },
              ),
            ),
          ),
        ),
      );

      expect(childBuilds, 1);
      store.count.value = 7;
      await tester.pump();
      expect(calls, 1);
      expect(childBuilds, 1);
      store.dispose();
    });
  });
}
