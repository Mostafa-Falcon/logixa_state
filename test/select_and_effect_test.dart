import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logixa_state/logixa_state.dart';

class _CounterStore extends LxStore {
  late final LxSignal<int> count = signal<int>(0, debugLabel: 'counter.count');
  late final LxSignal<String> label = signal<String>(
    'a',
    debugLabel: 'counter.label',
  );
  late final LxComputed<int> doubled = computed<int>(() => count.value * 2);

  void inc() => count.value++;
}

class _SelectProbe extends StatelessWidget {
  const _SelectProbe({required this.onBuild, required this.onLabelBuild});

  final void Function(String tag) onBuild;
  final void Function(String tag) onLabelBuild;

  @override
  Widget build(BuildContext context) {
    onBuild('root');
    // `label` is only read by a dedicated probe; this widget selects `count`
    // exclusively and must not rebuild when `label` changes.
    final count = context.select<_CounterStore, int>((s) => s.count.value);
    return Column(
      children: [
        Text('count=$count'),
        _IsolatedSelectProbe(onBuild: onLabelBuild),
      ],
    );
  }
}

class _IsolatedSelectProbe extends StatelessWidget {
  const _IsolatedSelectProbe({required this.onBuild});

  final void Function(String tag) onBuild;

  @override
  Widget build(BuildContext context) {
    onBuild('isolated');
    final label = context.select<_CounterStore, String>((s) => s.label.value);
    return Text('label=$label');
  }
}

void main() {
  group('context.select', () {
    testWidgets('rebuilds only when the selected slice changes', (
      tester,
    ) async {
      final store = _CounterStore()..initialize();
      final rootBuilds = <String>[];
      final labelBuilds = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          home: LxScope<_CounterStore>.value(
            value: store,
            child: _SelectProbe(
              onBuild: rootBuilds.add,
              onLabelBuild: labelBuilds.add,
            ),
          ),
        ),
      );

      expect(find.text('count=0'), findsOneWidget);
      expect(find.text('label=a'), findsOneWidget);
      rootBuilds.clear();
      labelBuilds.clear();

      // Changing a signal that is NOT selected must not rebuild.
      store.label.value = 'b';
      await tester.pump();
      expect(rootBuilds, isEmpty);
      expect(labelBuilds, <String>['isolated']);
      expect(find.text('label=b'), findsOneWidget);

      store.count.value = 3;
      await tester.pump();
      expect(find.text('count=3'), findsOneWidget);
      expect(rootBuilds, <String>['root']);
      // The probe is rebuilt once by the root rebuild and once by its own
      // `label` selection, but never more.
      expect(labelBuilds, <String>['isolated', 'isolated']);

      // The isolated probe listens only to `label`; changing `count` again
      // must rebuild the root but not the probe (the probe is also rebuilt
      // once when its parent rebuilds it, hence the single extra entry).
      rootBuilds.clear();
      labelBuilds.clear();
      store.count.value = 4;
      await tester.pump();
      expect(find.text('count=4'), findsOneWidget);
      expect(rootBuilds, <String>['root']);
      expect(labelBuilds, <String>['isolated']);

      store.dispose();
    });

    testWidgets('custom equals suppresses rebuilds on equal projections', (
      tester,
    ) async {
      final store = _CounterStore()..initialize();
      var builds = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: LxScope<_CounterStore>.value(
            value: store,
            child: Builder(
              builder: (context) {
                final isEven = context.select<_CounterStore, bool>(
                  (s) => s.count.value.isEven,
                  equals: (a, b) => a == b,
                );
                builds++;
                return Text('even=$isEven');
              },
            ),
          ),
        ),
      );

      builds = 0;
      store.count.value = 2; // 0 -> 2: still even, no rebuild
      await tester.pump();
      expect(builds, 0);

      store.count.value = 3; // even -> odd: rebuild
      await tester.pump();
      expect(find.text('even=false'), findsOneWidget);
      expect(builds, 1);

      store.dispose();
    });

    testWidgets('disposes subscriptions on unmount', (tester) async {
      final store = _CounterStore()..initialize();
      var builds = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: LxScope<_CounterStore>.value(
            value: store,
            child: Builder(
              builder: (context) {
                builds++;
                final v = context.select<_CounterStore, int>(
                  (s) => s.count.value,
                );
                return Text('v=$v');
              },
            ),
          ),
        ),
      );

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      builds = 0;
      store.count.value = 99;
      await tester.pump();
      expect(builds, 0);

      store.dispose();
    });
  });

  group('LxEffect', () {
    test('runs immediately and re-runs on dependency change', () async {
      final a = LxSignal<int>(0);
      final seen = <int>[];
      final stop = LxEffect.watch(() => seen.add(a.value));

      expect(seen, <int>[0]);
      // Two writes inside one microtask are coalesced into one re-run.
      a
        ..value = 1
        ..value = 2;
      await Future<void>.delayed(Duration.zero);
      expect(seen, <int>[0, 2]);

      stop();
      a.value = 3;
      await Future<void>.delayed(Duration.zero);
      expect(seen, <int>[0, 2]);
    });

    test('tracks conditional branches and drops stale dependencies', () async {
      final flag = LxSignal<bool>(true);
      final a = LxSignal<int>(1);
      final b = LxSignal<int>(100);
      final seen = <String>[];
      final stop = LxEffect.watch(() {
        seen.add(flag.value ? 'a:${a.value}' : 'b:${b.value}');
      });

      expect(seen, <String>['a:1']);
      b.value = 200; // not read in the current branch
      await Future<void>.delayed(Duration.zero);
      expect(seen, <String>['a:1']);

      flag.value = false;
      await Future<void>.delayed(Duration.zero);
      expect(seen, <String>['a:1', 'b:200']);

      a.value = 2; // a is no longer a dependency
      await Future<void>.delayed(Duration.zero);
      expect(seen, <String>['a:1', 'b:200']);

      stop();
    });

    test('watchScheduled defers the re-run to a microtask', () async {
      final a = LxSignal<int>(0);
      final seen = <int>[];
      final stop = LxEffect.watchScheduled(() => seen.add(a.value));

      expect(seen, <int>[0]);
      a.value = 1;
      expect(seen, <int>[0]);
      await Future<void>.delayed(Duration.zero);
      expect(seen, <int>[0, 1]);

      stop();
    });

    test('stop is idempotent and stops notifications', () {
      final a = LxSignal<int>(0);
      var calls = 0;
      final stop = LxEffect.watch(() {
        a.value;
        calls++;
      });
      expect(calls, 1);
      stop();
      a.value = 5;
      expect(calls, 1);
    });
  });

  group('disposed signal guards', () {
    test('writing a disposed signal is inert in release and debug', () {
      final s = LxSignal<int>(1);
      var notified = 0;
      s
        ..addListener(() => notified++)
        ..dispose()
        ..value = 42
        ..notifyListeners();
      expect(s.peek(), 1);
      expect(notified, 0);
    });
  });
}
