// Benchmark utility outputs timings to stdout.
// ignore_for_file: avoid_print

import 'package:logixa_state/core.dart';

void main() {
  _benchSignalWrites();
  _benchBatchCoalescing();
  _benchComputedChain();
  _benchComputedFanout();
  _benchSelectLikeProjection();
}

/// Raw signal write + listener notification throughput.
void _benchSignalWrites() {
  final count = LxSignal<int>(0);
  var observed = 0;
  void listener() => observed++;
  count.addListener(listener);

  for (var i = 0; i < 5000; i++) {
    count.value = i;
  }

  observed = 0;
  const writes = 200000;
  final sw = Stopwatch()..start();
  for (var i = 0; i < writes; i++) {
    count.value = i;
  }
  sw.stop();
  print(
    'signal: $writes writes+notify ($observed hits) '
    '${sw.elapsedMilliseconds} ms '
    '(${(sw.elapsedMicroseconds / writes).toStringAsFixed(3)} us/op)',
  );

  count
    ..removeListener(listener)
    ..dispose();
}

/// LxBatch should coalesce N mutations into one listener pass.
void _benchBatchCoalescing() {
  final a = LxSignal<int>(0);
  final b = LxSignal<int>(0);
  var notified = 0;
  void listener() => notified++;
  a.addListener(listener);
  b.addListener(listener);

  const rounds = 50000;
  final sw = Stopwatch()..start();
  for (var i = 1; i <= rounds; i++) {
    LxBatch.run(() {
      a.value = i;
      b.value = i * 2;
    });
  }
  sw.stop();
  print(
    'batch: $rounds rounds (2 writes each) -> $notified listener hits '
    '${sw.elapsedMilliseconds} ms',
  );

  a
    ..removeListener(listener)
    ..dispose();
  b
    ..removeListener(listener)
    ..dispose();
}

/// Deep computed chain: one source write should recompute each node once.
void _benchComputedChain() {
  const depth = 200;
  final source = LxSignal<int>(0);
  LxReadable<int> current = source;
  final nodes = <LxComputed<int>>[];
  for (var i = 0; i < depth; i++) {
    final previous = current;
    final node = LxComputed<int>(() => previous.value + 1);
    nodes.add(node);
    current = node;
  }
  var leafValue = 0;
  void listener() => leafValue = current.value;
  current.addListener(listener);
  // Prime the chain.
  leafValue = current.value;

  const rounds = 2000;
  final sw = Stopwatch()..start();
  for (var i = 1; i <= rounds; i++) {
    source.value = i;
  }
  sw.stop();
  print(
    'computed chain: depth $depth x $rounds rounds, leaf=$leafValue '
    '${sw.elapsedMilliseconds} ms '
    '(${(sw.elapsedMicroseconds / rounds).toStringAsFixed(2)} us/round)',
  );

  current.removeListener(listener);
  for (final node in nodes.reversed) {
    node.dispose();
  }
  source.dispose();
}

/// 1000 computed nodes fanned out from two sources under batch.
void _benchComputedFanout() {
  final a = LxSignal<int>(0);
  final b = LxSignal<int>(0);
  final computedNodes = List<LxComputed<int>>.generate(
    1000,
    (i) => LxComputed<int>(() => a.value + b.value + i),
  );
  for (final c in computedNodes) {
    c.addListener(() {});
  }

  final sw = Stopwatch()..start();
  for (var i = 1; i <= 100; i++) {
    LxBatch.run(() {
      a.value = i;
      b.value = i * 2;
    });
  }
  sw.stop();
  print(
    'computed fanout: 1000 nodes x 100 batch rounds '
    '${sw.elapsedMilliseconds} ms',
  );

  for (final c in computedNodes) {
    c.dispose();
  }
  a.dispose();
  b.dispose();
}

/// Simulates the `context.select` pattern: a cheap projection computed from a
/// store signal, re-evaluated only when its dependency changes.
void _benchSelectLikeProjection() {
  final store = LxSignal<int>(0);
  final projected = LxComputed<int>(() => store.value.isEven ? 1 : 0);
  var rebuilds = 0;
  void listener() => rebuilds++;
  projected.addListener(listener);

  const writes = 100000;
  final sw = Stopwatch()..start();
  for (var i = 1; i <= writes; i++) {
    store.value = i;
  }
  sw.stop();
  print(
    'projection: $writes source writes -> $rebuilds projection changes '
    '${sw.elapsedMilliseconds} ms',
  );

  projected
    ..removeListener(listener)
    ..dispose();
  store.dispose();
}
