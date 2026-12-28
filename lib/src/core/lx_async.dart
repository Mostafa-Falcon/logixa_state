import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_observer.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';
import 'package:meta/meta.dart';

/// Immutable representation of an asynchronous operation lifecycle.
@immutable
sealed class LxAsyncState<T> {
  const LxAsyncState({this.previousData});

  /// Optional last successfully loaded value retained across reloads/errors.
  final T? previousData;

  /// Whether this state is currently loading.
  bool get isLoading => this is LxAsyncLoading<T>;

  /// Whether this state contains resolved data.
  bool get hasData => this is LxAsyncData<T> || previousData != null;

  /// Whether this state represents a failure.
  bool get hasError => this is LxAsyncError<T>;

  /// Returns the resolved value or [previousData] if present.
  T? get valueOrNull => switch (this) {
    LxAsyncData<T>(:final data) => data,
    LxAsyncLoading<T>(:final previousData) => previousData,
    LxAsyncError<T>(:final previousData) => previousData,
  };

  /// Exhaustively maps all async lifecycle variants to [R].
  R when<R>({
    required R Function(T data) data,
    required R Function(T? previousData) loading,
    required R Function(
      Object error,
      StackTrace stackTrace,
      T? previousData,
    )
    error,
  }) => switch (this) {
    LxAsyncData<T>(data: final value) => data(value),
    LxAsyncLoading<T>(:final previousData) => loading(previousData),
    LxAsyncError<T>(
      error: final err,
      stackTrace: final st,
      :final previousData,
    ) =>
      error(err, st, previousData),
  };

  /// Exhaustively maps async lifecycle variants with a default [orElse] path.
  R maybeWhen<R>({
    required R Function() orElse,
    R Function(T data)? data,
    R Function(T? previousData)? loading,
    R Function(Object error, StackTrace stackTrace, T? previousData)? error,
  }) => switch (this) {
    LxAsyncData<T>(data: final value) => data != null ? data(value) : orElse(),
    LxAsyncLoading<T>(:final previousData) =>
      loading != null ? loading(previousData) : orElse(),
    LxAsyncError<T>(
      error: final err,
      stackTrace: final st,
      :final previousData,
    ) =>
      error != null ? error(err, st, previousData) : orElse(),
  };
}

/// Loading state of an [LxAsyncSignal].
final class LxAsyncLoading<T> extends LxAsyncState<T> {
  /// Creates an [LxAsyncLoading] snapshot.
  const LxAsyncLoading({super.previousData});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LxAsyncLoading<T> && other.previousData == previousData;

  @override
  int get hashCode => Object.hash(LxAsyncLoading, previousData);

  @override
  String toString() => 'LxAsyncLoading(previousData: $previousData)';
}

/// Resolved data state of an [LxAsyncSignal].
final class LxAsyncData<T> extends LxAsyncState<T> {
  /// Creates an [LxAsyncData] snapshot holding [data].
  const LxAsyncData(this.data) : super(previousData: data);

  /// Successfully loaded value.
  final T data;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is LxAsyncData<T> && other.data == data;

  @override
  int get hashCode => Object.hash(LxAsyncData, data);

  @override
  String toString() => 'LxAsyncData($data)';
}

/// Failure state of an [LxAsyncSignal].
final class LxAsyncError<T> extends LxAsyncState<T> {
  /// Creates an [LxAsyncError] snapshot capturing [error] and [stackTrace].
  const LxAsyncError(
    this.error,
    this.stackTrace, {
    super.previousData,
  });

  /// Error thrown by the async task.
  final Object error;

  /// Stack trace associated with [error].
  final StackTrace stackTrace;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LxAsyncError<T> &&
          other.error == error &&
          other.previousData == previousData;

  @override
  int get hashCode => Object.hash(LxAsyncError, error, previousData);

  @override
  String toString() => 'LxAsyncError($error)';
}

/// Reactive async state holder with built-in stale-request cancellation.
///
/// Only the latest active invocation commits its result to [value], preventing
/// out-of-order async responses from overwriting newer requests.
class LxAsyncSignal<T> implements LxReadable<LxAsyncState<T>>, LxDisposable {
  /// Creates an [LxAsyncSignal] with an optional default [loader] and
  /// [initialState].
  LxAsyncSignal({
    Future<T> Function()? loader,
    LxAsyncState<T>? initialState,
    this.debugLabel,
    this.owner,
  }) : _loader = loader,
       _signal = LxSignal<LxAsyncState<T>>(
         initialState ?? LxAsyncLoading<T>(),
         debugLabel: debugLabel,
         owner: owner,
       );

  final Future<T> Function()? _loader;
  final LxSignal<LxAsyncState<T>> _signal;

  /// Optional owning [LxDisposable] forwarded to [LxStateObserver] errors.
  final LxDisposable? owner;

  int _generation = 0;

  @override
  final String? debugLabel;

  @override
  bool get isDisposed => _signal.isDisposed;

  @override
  LxAsyncState<T> get value => _signal.value;

  @override
  LxAsyncState<T> peek() => _signal.peek();

  /// Executes [task] and transitions through [LxAsyncLoading] to
  /// [LxAsyncData] or [LxAsyncError].
  ///
  /// When [preservePreviousData] is `true`, [LxAsyncState.previousData] is
  /// kept during loading and errors.
  Future<T?> run(
    Future<T> Function() task, {
    bool preservePreviousData = true,
  }) async {
    if (isDisposed) {
      return null;
    }
    final requestId = ++_generation;
    final previous = preservePreviousData ? _signal.peek().valueOrNull : null;
    _signal.value = LxAsyncLoading<T>(previousData: previous);

    try {
      final result = await task();
      if (isDisposed || requestId != _generation) {
        return null;
      }
      _signal.value = LxAsyncData<T>(result);
      return result;
    } on Object catch (error, stackTrace) {
      if (isDisposed || requestId != _generation) {
        return null;
      }
      LxStateEngine.notifyError(
        owner,
        error,
        stackTrace,
        label: debugLabel ?? 'LxAsyncSignal',
      );
      _signal.value = LxAsyncError<T>(
        error,
        stackTrace,
        previousData: previous,
      );
      return null;
    }
  }

  /// Re-runs the default loader passed to the constructor.
  Future<T?> reload({bool preservePreviousData = true}) {
    final loader = _loader;
    if (loader == null) {
      throw StateError(
        'Cannot call reload() on LxAsyncSignal without a loader.',
      );
    }
    return run(loader, preservePreviousData: preservePreviousData);
  }

  /// Directly sets a resolved [data] snapshot and supersedes any in-flight
  /// requests.
  void setData(T data) {
    if (isDisposed) {
      return;
    }
    _generation++;
    _signal.value = LxAsyncData<T>(data);
  }

  /// Directly sets an error snapshot and supersedes any in-flight requests.
  void setError(
    Object error,
    StackTrace stackTrace, {
    bool preservePreviousData = true,
  }) {
    if (isDisposed) {
      return;
    }
    _generation++;
    final previous = preservePreviousData ? _signal.peek().valueOrNull : null;
    LxStateEngine.notifyError(
      owner,
      error,
      stackTrace,
      label: debugLabel ?? 'LxAsyncSignal',
    );
    _signal.value = LxAsyncError<T>(
      error,
      stackTrace,
      previousData: previous,
    );
  }

  @override
  void addListener(LxVoidCallback listener) => _signal.addListener(listener);

  @override
  void removeListener(LxVoidCallback listener) =>
      _signal.removeListener(listener);

  @override
  void dispose() {
    _generation++;
    _signal.dispose();
  }
}
