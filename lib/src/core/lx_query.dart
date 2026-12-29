import 'package:logixa_state/src/core/lx_async.dart';
import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';
import 'package:meta/meta.dart';

/// Base class for immutable keys consumed by [LxQuery] caching keys.
///
/// Implementations declare structural [props] so equality and hashing behave
/// deterministically without manual boilerplate.
@immutable
abstract class LxKey {
  /// Const constructor for subclasses.
  const LxKey();

  /// Values that uniquely identify this key instance.
  List<Object?> get props;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! LxKey || other.runtimeType != runtimeType) {
      return false;
    }
    final otherKey = other;
    if (props.length != otherKey.props.length) {
      return false;
    }
    for (var index = 0; index < props.length; index++) {
      if (props[index] != otherKey.props[index]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[runtimeType, ...props]);
}

/// Declarative async query/command primitive modeled after TanStack Query:
/// the loader runs through [LxAsyncSignal] so out-of-order responses are
/// discarded while reactive widgets observe [stateReadable] directly.
///
/// Use [ensureLoaded] for idempotent first-load behavior (e.g. `initState`) and
/// [refresh] for explicit retries or pull-to-refresh.
class LxQuery<T> implements LxDisposable {
  /// Creates a query driven by [queryFn].
  LxQuery({
    required Future<T> Function() queryFn,
    this.debugLabel,
  }) : _queryFn = queryFn;

  final Future<T> Function() _queryFn;

  /// Optional debug label forwarded to observer records.
  final String? debugLabel;

  late final LxAsyncSignal<T> _runner = LxAsyncSignal<T>(
    loader: _queryFn,
    debugLabel: debugLabel,
  );

  /// Whether a request issued by this query is currently in flight.
  ///
  /// The underlying [LxAsyncSignal] starts in [LxAsyncLoading], so its
  /// `isLoading` flag cannot distinguish "never loaded" from "loading right
  /// now". This flag tracks the latter, which is what [ensureLoaded] needs in
  /// order to stay idempotent without swallowing the first load.
  bool _inFlight = false;

  /// The in-flight request, so concurrent [ensureLoaded] calls await the same
  /// future instead of starting a second fetch.
  Future<T?>? _pending;

  /// The underlying async signal backing this query.
  LxAsyncSignal<T> get signal => _runner;

  /// Whether the underlying signal was disposed.
  @override
  bool get isDisposed => _runner.isDisposed;

  /// Reactive handle exposing the full async lifecycle.
  LxReadable<LxAsyncState<T>> get stateReadable => _runner;

  /// Current async state snapshot.
  LxAsyncState<T> get state => _runner.value;

  /// Whether the query is loading.
  bool get isLoading => _runner.peek().isLoading;

  /// Whether the query resolved to data.
  bool get hasData => _runner.peek().hasData;

  /// Whether the query failed.
  bool get hasError => _runner.peek().hasError;

  /// Latest resolved value.
  T? get data => _runner.peek().valueOrNull;

  /// Latest error, if present.
  Object? get error => switch (_runner.peek()) {
    LxAsyncError<T>(:final error) => error,
    _ => null,
  };

  /// Executes the query and returns the result (stale requests are ignored).
  Future<T?> refresh() {
    // `LxAsyncSignal.run` is `async`: it flips the state to loading and calls
    // the loader only when the returned future is driven. Register the shared
    // future before returning so a second caller (concurrent `ensureLoaded`)
    // can never observe a window where `_inFlight` is false.
    late final Future<T?> future;
    future = _runner.run(_queryFn).whenComplete(() {
      if (identical(_pending, future)) {
        _inFlight = false;
        _pending = null;
      }
    });
    _inFlight = true;
    _pending = future;
    return future;
  }

  /// Executes the query only when no data nor active request exists.
  ///
  /// Safe to call from `initState` or `build`: concurrent calls share a single
  /// request, and repeated calls after a successful load do not re-fetch.
  /// A previous error is retried because the query has no data yet.
  Future<T?> ensureLoaded() {
    if (hasData) {
      return Future<T?>.value(data);
    }
    final pending = _pending;
    if (_inFlight && pending != null) {
      return pending;
    }
    return refresh();
  }

  /// Cancels in-flight work and disposes the underlying signal.
  @override
  void dispose() => _runner.dispose();
}
