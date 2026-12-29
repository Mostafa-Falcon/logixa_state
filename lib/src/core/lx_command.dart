import 'dart:async';

import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_observer.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';
import 'package:meta/meta.dart';

/// Lifecycle snapshot of an [LxCommand] execution.
@immutable
sealed class LxCommandState<T> {
  const LxCommandState();

  /// Whether the command is currently executing.
  bool get isRunning => this is LxCommandRunning<T>;

  /// Whether the last execution completed successfully.
  bool get isSuccess => this is LxCommandSuccess<T>;

  /// Whether the last execution failed.
  bool get isFailure => this is LxCommandFailure<T>;

  /// Result of the last successful execution, if any.
  T? get resultOrNull => switch (this) {
    LxCommandSuccess<T>(:final result) => result,
    _ => null,
  };

  /// Error of the last failed execution, if any.
  Object? get errorOrNull => switch (this) {
    LxCommandFailure<T>(:final error) => error,
    _ => null,
  };
}

/// The command is running; [previousResult] keeps the last success visible.
final class LxCommandRunning<T> extends LxCommandState<T> {
  /// Creates a running snapshot.
  const LxCommandRunning({this.previousResult});

  /// Result of the previous successful execution, if any.
  final T? previousResult;

  @override
  bool operator ==(Object other) =>
      other is LxCommandRunning<T> && other.previousResult == previousResult;

  @override
  int get hashCode => Object.hash(LxCommandRunning, previousResult);

  @override
  String toString() => 'LxCommandRunning(previousResult: $previousResult)';
}

/// The command completed successfully with [result].
final class LxCommandSuccess<T> extends LxCommandState<T> {
  /// Creates a success snapshot.
  const LxCommandSuccess(this.result);

  /// Value returned by the task.
  final T result;

  @override
  bool operator ==(Object other) =>
      other is LxCommandSuccess<T> && other.result == result;

  @override
  int get hashCode => Object.hash(LxCommandSuccess, result);

  @override
  String toString() => 'LxCommandSuccess($result)';
}

/// The command failed with [error].
final class LxCommandFailure<T> extends LxCommandState<T> {
  /// Creates a failure snapshot.
  const LxCommandFailure(this.error, this.stackTrace, {this.previousResult});

  /// Thrown error.
  final Object error;

  /// Stack trace of [error].
  final StackTrace stackTrace;

  /// Result of the previous successful execution, if any.
  final T? previousResult;

  @override
  bool operator ==(Object other) =>
      other is LxCommandFailure<T> &&
      other.error == error &&
      other.previousResult == previousResult;

  @override
  int get hashCode => Object.hash(LxCommandFailure, error, previousResult);

  @override
  String toString() => 'LxCommandFailure($error)';
}

/// Shared observable lifecycle for commands regardless of the argument type.
///
/// Holds the reactive [state] signal, generation-based stale-result
/// cancellation, and the idle/running/success/failure transitions.
abstract class LxCommandBase<T> implements LxDisposable {
  final LxSignal<LxCommandState<T>> _state = LxSignal<LxCommandState<T>>(
    LxCommandIdle<T>(),
    debugLabel: 'LxCommand',
  );
  int _generation = 0;
  bool _disposed = false;

  /// Optional debug label used in observer records.
  String? get debugLabel => null;

  /// Optional owning [LxDisposable] forwarded to observer errors.
  LxDisposable? get owner => null;

  /// Reactive lifecycle snapshot.
  LxReadable<LxCommandState<T>> get state => _state;

  /// Current lifecycle snapshot.
  ///
  /// Reading this inside an `LxWatch` / `LxComputed` registers a dependency,
  /// so the widget rebuilds when the command transitions between
  /// idle / running / success / failure. Use [peek] when you deliberately
  /// want a non-reactive snapshot (for example inside a callback).
  LxCommandState<T> get value => _state.value;

  /// Current snapshot without creating a dependency.
  LxCommandState<T> peek() => _state.peek();

  /// Whether a run is in flight.
  bool get isRunning => _state.peek().isRunning;

  /// Last successful result, if any.
  T? get result => _state.peek().resultOrNull;

  /// Last error, if any.
  Object? get error => _state.peek().errorOrNull;

  @override
  bool get isDisposed => _disposed;

  /// Starts a tracked run and returns the current generation token.
  int beginRun() {
    final requestId = ++_generation;
    _state.value = LxCommandRunning<T>(
      previousResult: _state.peek().resultOrNull,
    );
    return requestId;
  }

  /// Whether the run identified by [requestId] is still the newest one.
  bool isCurrent(int requestId) => !_disposed && requestId == _generation;

  /// Publishes a successful result for [requestId]; returns `null` if stale.
  T? completeRun(int requestId, T result) {
    if (!isCurrent(requestId)) return null;
    _state.value = LxCommandSuccess<T>(result);
    return result;
  }

  /// Publishes a failure for [requestId]; reports to the observer.
  void failRun(int requestId, Object error, StackTrace stackTrace) {
    if (!isCurrent(requestId)) return;
    LxStateEngine.notifyError(
      owner,
      error,
      stackTrace,
      label: debugLabel ?? 'LxCommand',
    );
    _state.value = LxCommandFailure<T>(
      error,
      stackTrace,
      previousResult: _state.peek().resultOrNull,
    );
  }

  /// Cancels any in-flight run: its result will be discarded when it arrives.
  void cancel() {
    _generation++;
    if (!_disposed && _state.peek().isRunning) {
      _state.value = LxCommandIdle<T>();
    }
  }

  /// Resets to idle, discarding the last result/error.
  void reset() {
    _generation++;
    if (!_disposed) _state.value = LxCommandIdle<T>();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _generation++;
    _state.value = LxCommandIdle<T>();
    _disposed = true;
    _state.dispose();
  }
}

/// Reactive command: a task whose execution lifecycle (idle -> running ->
/// success/failure) is observable and safe to call from UI buttons.
///
/// Guarantees:
/// * Concurrent calls are rejected while a run is in flight (returns `null`).
/// * [cancel] and [dispose] supersede an in-flight run; stale results are
///   discarded instead of overwriting newer state.
/// * Errors are stored in [value] and reported to the observer, never thrown
///   from [run].
///
/// ```dart
/// final save = LxCommand<void>(() async => api.save(form));
/// await save.run();
/// save.value.isRunning; // false
/// save.value.isSuccess; // true
///
/// final find = LxCommand<int, String>((query) => api.search(query));
/// await find.run(args: 'mostafa');
/// ```
class LxCommand<T, A> extends LxCommandBase<T> {
  /// Creates a command executing [task] on every [run] call.
  ///
  /// When [restrict] is true (the default) a second [run] call while one is
  /// still executing returns `null` immediately instead of starting a race.
  LxCommand(
    this.task, {
    this.debugLabel,
    this.restrict = true,
    this.owner,
  });

  /// Task executed by [run]; receives the arguments passed to [run].
  final Future<T> Function(A args) task;

  /// Optional debug label used in observer records.
  @override
  final String? debugLabel;

  /// Whether concurrent executions are blocked while one is in flight.
  final bool restrict;

  /// Optional owning [LxDisposable] forwarded to observer errors.
  @override
  final LxDisposable? owner;

  /// Executes the task with [args].
  ///
  /// Returns the produced value, or `null` when the run was superseded,
  /// rejected because another run is active, or failed.
  Future<T?> run({required A args}) async {
    if (isDisposed) return null;
    if (restrict && _state.peek().isRunning) return null;
    final requestId = beginRun();
    try {
      final result = await task(args);
      return completeRun(requestId, result);
    } on Object catch (error, stackTrace) {
      failRun(requestId, error, stackTrace);
      return null;
    }
  }
}

/// Reactive command for a task that takes no arguments, e.g. a refresh or
/// logout button.
///
/// ```dart
/// final refresh = LxCommandVoid<int>(() async => api.refresh());
/// await refresh.run();
/// ```
class LxCommandVoid<T> extends LxCommandBase<T> {
  /// Creates a no-argument command executing [task] on every [run] call.
  LxCommandVoid(
    this.task, {
    this.debugLabel,
    this.restrict = true,
    this.owner,
  });

  /// Task executed by [run].
  final Future<T> Function() task;

  /// Optional debug label used in observer records.
  @override
  final String? debugLabel;

  /// Whether concurrent executions are blocked while one is in flight.
  final bool restrict;

  /// Optional owning [LxDisposable] forwarded to observer errors.
  @override
  final LxDisposable? owner;

  /// Executes [task]; returns `null` when rejected, superseded or failed.
  Future<T?> run() async {
    if (isDisposed) return null;
    if (restrict && _state.peek().isRunning) return null;
    final requestId = beginRun();
    try {
      final result = await task();
      return completeRun(requestId, result);
    } on Object catch (error, stackTrace) {
      failRun(requestId, error, stackTrace);
      return null;
    }
  }
}

/// Idle state before the first run or after [LxCommand.reset].
final class LxCommandIdle<T> extends LxCommandState<T> {
  /// Creates an idle snapshot.
  const LxCommandIdle();

  @override
  bool operator ==(Object other) => other is LxCommandIdle<T>;

  @override
  int get hashCode => Object.hash(LxCommandIdle, T);

  @override
  String toString() => 'LxCommandIdle<$T>()';
}
