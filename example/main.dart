// Standalone example for `logixa_state` (pure Dart core).
//
// Run with:
//   dart run example/main.dart
//
// Shows the three building blocks you reach for first:
//   1. A `LxStore` owning `signal` and `computed` values.
//   2. Tracked dependency reads via `LxDependencyTracker.track`.
//   3. An `LxBloc` reducer with a middleware chain.
import 'package:logixa_state/core.dart';

/// A tiny counter store: `count` is writable, `doubled` is derived from it.
class CounterStore extends LxStore {
  /// Writable counter value.
  late final LxSignal<int> count = signal<int>(0, debugLabel: 'counter.count');

  /// Derived value: always twice [count].
  late final LxComputed<int> doubled = computed<int>(
    () => count.value * 2,
    debugLabel: 'counter.doubled',
  );

  /// Increments [count] by one.
  void increment() => count.update((v) => v + 1);

  /// Adds [delta] to [count] in a single update.
  void add(int delta) => count.update((v) => v + delta);

  /// Resets [count] to zero.
  void reset() => count.value = 0;
}

/// Actions understood by [CounterBloc].
sealed class CounterAction {}

/// Adds one to the counter.
final class Increment extends CounterAction {}

/// Subtracts one from the counter.
final class Decrement extends CounterAction {}

/// Reducer-driven counter with a logging middleware.
class CounterBloc extends LxBloc<int, CounterAction> {
  CounterBloc()
    : super(
        initialState: 0,
        reducer: (state, action) => switch (action) {
          Increment() => state + 1,
          Decrement() => state - 1,
        },
        middleware: [
          (state, action, next) {
            // Middleware runs around every transition; `next` is the reducer.
            final result = next(state, action);
            // Prints are the point of this CLI example.
            // ignore: avoid_print
            print('  [middleware] ${action.runtimeType}: $state -> $result');
            return result;
          },
        ],
      );
}

Future<void> main() async {
  // --- 1. Store + computed -------------------------------------------------
  final store = CounterStore();

  // Increment twice, then read the derived value.
  // The print between the calls is intentional.
  // ignore: cascade_invocations
  store.add(2);

  // `doubled` is recomputed lazily when read and caches its result.
  // Prints are the point of this CLI example.
  // ignore: avoid_print
  print('count=${store.count.value} doubled=${store.doubled.value}');

  // Reset returns the counter to zero so the next read starts clean.
  store.reset();

  // Prints are the point of this CLI example.
  // ignore: avoid_print
  print('after reset: count=${store.count.value}');

  // --- 2. Tracked dependency read -----------------------------------------
  // `LxDependencyTracker.track` collects every signal read inside the
  // callback, which is exactly what `LxWatch` and `LxComputed` do under the
  // hood. Here we just print the dependency count.
  final dependencies = <LxListenable>{};
  LxDependencyTracker.track(dependencies, () {
    // Read both signals so the tracker records two dependencies.
    store.count.value;
    store.doubled.value;
  });
  // Prints are the point of this CLI example.
  // ignore: avoid_print
  print('tracked dependencies: ${dependencies.length}');

  // --- 3. Reducer + middleware --------------------------------------------
  final bloc = CounterBloc();
  // `dispatch` returns the new state after the reducer chain runs.
  // Prints are the point of this CLI example.
  // ignore: avoid_print
  print('bloc: ${bloc.dispatch(Increment())}');
  // Prints are the point of this CLI example.
  // ignore: avoid_print
  print('bloc: ${bloc.dispatch(Decrement())}');

  // Always release listeners owned by stores/blocs when you are done.
  store.dispose();
  bloc.dispose();
}
