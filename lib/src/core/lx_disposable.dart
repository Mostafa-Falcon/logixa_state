import 'package:logixa_state/src/core/lx_async.dart';
import 'package:logixa_state/src/core/lx_observer.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';
import 'package:meta/meta.dart';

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
abstract class LxStore implements LxDisposable {
  final List<LxDisposable> _disposables = <LxDisposable>[];
  final List<void Function()> _teardowns = <void Function()>[];
  bool _initialized = false;
  bool _disposed = false;

  @override
  bool get isDisposed => _disposed;

  /// Whether [initialize] has been executed.
  bool get isInitialized => _initialized;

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
    try {
      onDispose();
    } finally {
      for (final teardown in _teardowns.reversed) {
        teardown();
      }
      _teardowns.clear();
      for (final disposable in _disposables.reversed) {
        disposable.dispose();
      }
      _disposables.clear();
      LxStateEngine.notifyDispose(this);
    }
  }
}
