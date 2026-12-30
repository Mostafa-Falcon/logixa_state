// Benchmark utility outputs timings to stdout.
// ignore_for_file: avoid_print

import 'package:logixa_state/core.dart';

void main() {
  final count = LxSignal<int>(0);
  var observed = 0;
  void listener() => observed++;
  count.addListener(listener);

  // Warmup
  for (var i = 0; i < 5000; i++) {
    count.value = i;
  }

  observed = 0;
  const writes = 200000;
  final swSignal = Stopwatch()..start();
  for (var i = 0; i < writes; i++) {
    count.value = i;
  }
  swSignal.stop();
  print(
    'LxSignal $writes writes+notify ($observed hits): '
    '${swSignal.elapsedMilliseconds} ms '
    '(${(swSignal.elapsedMicroseconds / writes).toStringAsFixed(3)} us/op)',
  );

  // 1000-node computed fanout under batch
  final a = LxSignal<int>(0);
  final b = LxSignal<int>(0);
  final computedNodes = List<LxComputed<int>>.generate(
    1000,
    (i) => LxComputed<int>(() => a.value + b.value + i),
  );
  for (final c in computedNodes) {
    c.addListener(() {});
  }

  final swFanout = Stopwatch()..start();
  for (var i = 1; i <= 100; i++) {
    LxBatch.run(() {
      a.value = i;
      b.value = i * 2;
    });
  }
  swFanout.stop();
  print(
    '1000-computed batch fanout x100 rounds: '
    '${swFanout.elapsedMilliseconds} ms',
  );

  for (final c in computedNodes) {
    c.dispose();
  }
  count
    ..removeListener(listener)
    ..dispose();
  a.dispose();
  b.dispose();
}
