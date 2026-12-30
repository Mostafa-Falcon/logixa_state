import 'dart:async';

import 'package:logixa_state/src/core/lx_async.dart';
import 'package:logixa_state/src/core/lx_observer.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';
import 'package:meta/meta.dart';

/// Handle returned by subscription helpers such as [LxStore.sub].
///
/// Calling the handle detaches the listener immediately and is idempotent, so
/// a store can either invoke it explicitly or let [LxStore.dispose] run it as
/// a teardown.
typedef LxTeardown = void Function();

/// Contract for objects owned by an `LxScope` that release resources when
/// unmounted.
abstract interface class LxDisposable {
  /// Whether [dispose] has completed.
  bool get isDisposed;

  /// Releases owned signals, streams, and subscriptions.
  void dispose();
}

/// Base class for feature stores/controllers scoped to a Flutter subtree or
/// tested in pure Dart.
///
/// Signals created via [signal], [computed], and [asyncSignal] (or registered
/// via [autoDispose]) are automatically disposed when [dispose] runs.
///
/// Stateful stores that need asynchronous setup implement [onStart] instead of
/// calling `init()` manually from every scope: [start] runs it once, joins
/// concurrent calls, and can be awaited from `main()` or registered as a
/// bootstrap task so startup progress is visible.
abstract class LxStore implements LxDisposable {
  final List<LxDisposable> _disposables = <LxDisposable>[];
  final List<LxTeardown> _teardowns = <LxTeardown>[];
  bool _initialized = false;
  bool _disposed = false;
  Future<void>? _startFuture;
  Object? _startError;

  @override
  bool get isDisposed => _disposed;

  /// Whether [initialize] has been executed.
  bool get isInitialized => _initialized;

  /// Whether [onStart] has completed successfully.
  bool get isStarted => _started;
  bool _started = false;

  /// Whether [start] has been called and [onStart] has not settled yet.
  bool get isStarting =>
      _startFuture != null && !_started && _startError == null;

  /// Error thrown by [onStart], if the last [start] failed.
  Object? get startError => _startError;

  /// Registers a teardown callback without needing a subclass body.
  ///
  /// `onTeardown` is [protected]; this public method lets composition roots
  /// (for example `main()` wiring a stream subscription) attach cleanup to a
  /// store they own.
  void addTeardown(LxTeardown callback) => onTeardown(callback);

  /// Runs [onInit] once when the store enters service.
  @nonVirtual
  void initialize() {
    if (_initialized || _disposed) {
      return;
    }
    _initialized = true;
    LxStateEngine.notifyCreate(this);
    onInit();
  }

  /// Runs the asynchronous startup hook [onStart] once.
  ///
  /// Concurrent calls join the same future. A failed start is cleared so a
  /// later retry (for example from an "إعادة المحاولة" button) runs again.
  /// Calling [start] on a disposed store resolves immediately without running
  /// [onStart].
  @nonVirtual
  Future<void> start() {
    if (_disposed) return Future<void>.value();
    final inFlight = _startFuture;
    if (inFlight != null) return inFlight;
    final future = _runStart();
    _startFuture = future;
    return future;
  }

  Future<void> _runStart() async {
    // `initialize` is idempotent and safe to call from `start`, so a store
    // started straight from `main()` still runs its `onInit` first.
    initialize();
    if (_disposed) {
      _startFuture = null;
      return;
    }
    try {
      await onStart();
      if (_disposed) {
        _startFuture = null;
        return;
      }
      _started = true;
      _startError = null;
    } on Object catch (error, stackTrace) {
      _startError = error;
      _startFuture = null;
      LxStateEngine.notifyError(
        this,
        error,
        stackTrace,
        label: '$runtimeType.onStart',
      );
      rethrow;
    }
  }

  /// Asynchronous startup hook executed by [start].
  ///
  /// Use it for loading settings, restoring a session, or connecting a
  /// database. Signals created in [onInit] are already available here.
  @protected
  Future<void> onStart() async {}

  /// Lifecycle hook invoked once right after the store is mounted or created.
  @protected
  void onInit() {}

  /// Lifecycle hook invoked before registered signals are disposed.
  @protected
  void onDispose() {}

  /// Creates an [LxSignal] bound to this store's lifecycle.
  @protected
  LxSignal<T> signal<T>(
    T initialValue, {
    String? debugLabel,
    LxEquality<T>? equals,
  }) => autoDispose(
    LxSignal<T>(
      initialValue,
      debugLabel: debugLabel,
      equals: equals,
      owner: this,
    ),
  );

  /// Creates an [LxComputed] bound to this store's lifecycle.
  @protected
  LxComputed<T> computed<T>(
    T Function() compute, {
    String? debugLabel,
    LxEquality<T>? equals,
  }) => autoDispose(
    LxComputed<T>(
      compute,
      debugLabel: debugLabel,
      equals: equals,
      owner: this,
    ),
  );

  /// Creates an [LxAsyncSignal] bound to this store's lifecycle.
  @protected
  LxAsyncSignal<T> asyncSignal<T>({
    Future<T> Function()? loader,
    LxAsyncState<T>? initialState,
    String? debugLabel,
  }) => autoDispose(
    LxAsyncSignal<T>(
      loader: loader,
      initialState: initialState,
      debugLabel: debugLabel,
      owner: this,
    ),
  );

  /// Subscribes to [source] and invokes [onEvent] for every datum.
  ///
  /// The subscription is cancelled automatically when the store disposes, and
  /// [onError] receives stream errors without them becoming uncaught. Returns
  /// a teardown handle so callers can cancel early.
  @protected
  LxTeardown sub<T>(
    Stream<T> source,
    void Function(T value) onEvent, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
  }) {
    final subscription = source.listen(
      onEvent,
      onError: onError,
      onDone: onDone,
    );
    return _registerTeardown(subscription.cancel);
  }

  /// Registers [callback] to run when this store disposes and returns a handle
  /// that runs it immediately and detaches it from the teardown list.
  @protected
  LxTeardown _registerTeardown(LxTeardown callback) {
    var cancelled = false;
    void cancel() {
      if (cancelled) return;
      cancelled = true;
      _teardowns.remove(callback);
      callback();
    }

    onTeardown(cancel);
    return cancel;
  }

  /// Schedules a one-shot [callback] after [delay], cancelled on dispose.
  ///
  /// Uses the existing teardown list so periodic timers started in [onInit]
  /// never outlive the store.
  @protected
  LxTeardown schedule(
    Duration delay,
    void Function() callback, {
    bool periodic = false,
  }) {
    final Timer timer;
    if (periodic) {
      timer = Timer.periodic(delay, (_) => callback());
    } else {
      timer = Timer(delay, callback);
    }
    return _registerTeardown(timer.cancel);
  }

  /// Mirrors a stream into an [LxSignal] created with [signal].
  ///
  /// The signal starts at [initial] (or the stream's first value), receives
  /// every event, and becomes [onError]'s mapped value instead of throwing.
  /// The subscription is cancelled on dispose.
  @protected
  LxSignal<T> onSignal<T>(
    Stream<T> source,
    T initial, {
    String? debugLabel,
    T Function(Object error, StackTrace stackTrace)? onError,
  }) {
    final result = signal<T>(initial, debugLabel: debugLabel);
    final errorMapper = onError;
    sub<T>(
      source,
      (value) => result.value = value,
      onError: errorMapper == null
          ? null
          : (error, stackTrace) =>
                result.value = errorMapper(error, stackTrace),
    );
    return result;
  }

  /// Registers any [LxDisposable] (such as a signal or child store) for
  /// automatic disposal when this store disposes.
  @protected
  T autoDispose<T extends LxDisposable>(T resource) {
    if (_disposed) {
      resource.dispose();
      return resource;
    }
    _disposables.add(resource);
    return resource;
  }

  /// Registers a custom teardown callback executed during [dispose].
  @protected
  void onTeardown(void Function() callback) {
    if (_disposed) {
      callback();
      return;
    }
    _teardowns.add(callback);
  }

  /// Reports an operational error to [LxStateEngine.observer].
  @protected
  void reportError(Object error, StackTrace stackTrace, {String? label}) {
    LxStateEngine.notifyError(this, error, stackTrace, label: label);
  }

  @override
  @mustCallSuper
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    // Every teardown and owned disposable runs regardless of earlier failures,
    // so a single faulty callback can never leak the remaining resources.
    // Failures are reported after the full cleanup pass completes.
    final errors = <({String source, Object error, StackTrace stackTrace})>[];
    void capture(String source, void Function() body) {
      try {
        body();
      } on Object catch (error, stackTrace) {
        errors.add((source: source, error: error, stackTrace: stackTrace));
      }
    }

    capture('LxStore.onDispose', onDispose);
    final teardowns = List<LxTeardown>.of(_teardowns);
    _teardowns.clear();
    for (final teardown in teardowns.reversed) {
      capture('LxStore.teardown', teardown);
    }
    final disposables = List<LxDisposable>.of(_disposables);
    _disposables.clear();
    _startFuture = null;
    _started = false;
    for (final disposable in disposables.reversed) {
      capture('LxStore.dispose(${disposable.runtimeType})', disposable.dispose);
    }
    for (final failure in errors) {
      LxStateEngine.reportError(
        failure.source,
        failure.error,
        failure.stackTrace,
      );
    }
    LxStateEngine.notifyDispose(this);
  }
}
