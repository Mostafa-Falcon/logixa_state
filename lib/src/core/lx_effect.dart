import 'dart:async';

import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';

/// Runs a side-effect callback whenever any reactive source read inside
/// `effect` changes.
///
/// `LxEffect` is the imperative counterpart of `LxWatch`: use it for
/// reactions that are *not* UI (analytics, navigation, showing a snackbar,
/// syncing a controller) and for logic that must stay outside the build
/// phase.
///
/// ```dart
/// final stop = LxEffect.watch(() {
///   if (store.error.value != null) showSnackBar(store.error.value!);
/// });
/// // later
/// stop();
/// ```
///
/// Every read of a `LxReadable` via `.value` inside the effect is tracked.
/// When a dependency changes the effect runs again and the dependency set is
/// re-collected so conditional branches unsubscribe correctly.
///
/// The returned callback is idempotent and cancels the effect. Effects are
/// not owned by any store; dispose them when their owner dies (for example in
/// a `State.dispose` or `LxStore.onDispose`).
abstract final class LxEffect {
  /// Starts a reactive side effect and returns a teardown callback.
  ///
  /// The effect runs once immediately to collect its dependencies and execute
  /// the initial reaction.
  static LxTeardown watch(LxVoidCallback effect) {
    final runner = _LxEffectRunner(effect)..start();
    return runner.stop;
  }

  /// Starts an effect whose re-runs are scheduled through [schedule] instead
  /// of running synchronously inside the notification that triggered them.
  ///
  /// Use this when the effect performs work that may re-enter the reactive
  /// graph (navigation, focus changes, dispatching another store action).
  /// The default scheduler defers to a microtask.
  static LxTeardown watchScheduled(
    LxVoidCallback effect, {
    LxEffectScheduler? schedule,
  }) {
    final runner = _LxEffectRunner(effect, schedule: schedule)..start();
    return runner.stop;
  }
}

/// Scheduling strategy used by [LxEffect.watchScheduled].
typedef LxEffectScheduler = void Function(LxVoidCallback callback);

class _LxEffectRunner implements LxDisposable {
  _LxEffectRunner(this._effect, {LxEffectScheduler? schedule})
    : _schedule = schedule ?? _microtask;

  final LxVoidCallback _effect;
  final LxEffectScheduler _schedule;
  final Set<LxListenable> _dependencies = <LxListenable>{};
  bool _disposed = false;
  bool _scheduled = false;

  static void _microtask(LxVoidCallback callback) {
    unawaited(Future<void>.microtask(callback));
  }

  @override
  bool get isDisposed => _disposed;

  void start() {
    _run();
  }

  void _run() {
    if (_disposed) {
      return;
    }
    final nextDependencies = <LxListenable>{};
    try {
      LxDependencyTracker.trackWrites<void>(
        nextDependencies,
        () => LxDependencyTracker.track<void>(nextDependencies, _effect),
      );
    } finally {
      _syncDependencies(nextDependencies);
    }
  }

  void _onDependencyChanged() {
    if (_disposed || _scheduled) {
      return;
    }
    _scheduled = true;
    _schedule(() {
      _scheduled = false;
      if (_disposed) {
        return;
      }
      _run();
    });
  }

  void _syncDependencies(Set<LxListenable> nextDependencies) {
    for (final dep in _dependencies) {
      if (!nextDependencies.contains(dep)) {
        dep.removeListener(_onDependencyChanged);
      }
    }
    for (final dep in nextDependencies) {
      if (!_dependencies.contains(dep)) {
        dep.addListener(_onDependencyChanged);
      }
    }
    _dependencies
      ..clear()
      ..addAll(nextDependencies);
  }

  void stop() => dispose();

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final dep in _dependencies) {
      dep.removeListener(_onDependencyChanged);
    }
    _dependencies.clear();
  }
}
