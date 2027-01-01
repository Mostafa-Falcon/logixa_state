import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_observer.dart';
import 'package:logixa_state/src/core/lx_trace.dart';

part 'lx_reactive_batch.dart';

/// Signature for listeners notified when an [LxListenable] changes.
typedef LxVoidCallback = void Function();

/// Signature for comparing two values of type [T] to avoid redundant updates.
typedef LxEquality<T> = bool Function(T previous, T next);

/// Base contract for reactive objects that notify registered listeners.
abstract interface class LxListenable {
  /// Registers [listener] to be invoked when this object changes.
  void addListener(LxVoidCallback listener);

  /// Removes a previously registered [listener].
  void removeListener(LxVoidCallback listener);
}

/// Read-only view of a reactive value.
abstract interface class LxReadable<T> implements LxListenable {
  /// Returns the current value and subscribes any active [LxComputed] or
  /// `LxWatch` observer in the current tracking scope.
  T get value;

  /// Returns the current value without registering a reactive dependency.
  T peek();

  /// Optional human-readable identifier used in [LxStateObserver] events.
  String? get debugLabel;
}

/// Mutable view of a reactive value.
abstract interface class LxWritable<T> implements LxReadable<T> {
  /// Replaces the current value and notifies observers when changed.
  // ignore: avoid_setters_without_getters
  set value(T nextValue);

  /// Transforms the current value atomically using [updater].
  void update(T Function(T current) updater);
}

final List<Set<LxListenable>?> _trackingStack = <Set<LxListenable>?>[];
final List<Set<LxListenable>> _writeTrackingStack = <Set<LxListenable>>[];

/// Internal reactive dependency tracking helpers shared across core/Flutter.
abstract final class LxDependencyTracker {
  /// Runs [action] while collecting every [LxReadable] read via `.value` into
  /// [dependencies].
  static T track<T>(
    Set<LxListenable> dependencies,
    T Function() action,
  ) {
    _trackingStack.add(dependencies);
    try {
      return action();
    } finally {
      _trackingStack.removeLast();
    }
  }

  /// Runs [action] while collecting every `LxWritable` written inside it into
  /// [written]. Used by reactive effects to re-run even when the effect never
  /// reads the value it writes.
  static T trackWrites<T>(
    Set<LxListenable> written,
    T Function() action,
  ) {
    _writeTrackingStack.add(written);
    try {
      return action();
    } finally {
      _writeTrackingStack.removeLast();
    }
  }

  /// Registers [source] into the active tracking collector, if one exists.
  static void reportRead(LxListenable source) {
    if (_trackingStack.isEmpty) {
      return;
    }
    final active = _trackingStack.last;
    active?.add(source);
  }

  /// Registers [source] into the active write collector, if one exists.
  static void reportWrite(LxListenable source) {
    if (_writeTrackingStack.isEmpty) {
      return;
    }
    _writeTrackingStack.last.add(source);
  }
}

/// Runs [action] without subscribing any surrounding [LxComputed] or `LxWatch`
/// to `.value` reads executed inside [action].
T lxUntracked<T>(T Function() action) {
  _trackingStack.add(null);
  try {
    return action();
  } finally {
    _trackingStack.removeLast();
  }
}

bool _defaultEquals<T>(T previous, T next) => previous == next;

abstract interface class _LxDirtySource implements LxListenable {
  void addDirtyListener(LxVoidCallback listener);
  void removeDirtyListener(LxVoidCallback listener);
}

/// Atomic mutable reactive container with equality deduplication and batch
/// coalescing.
class LxSignal<T> implements LxWritable<T>, LxDisposable, _LxDirtySource {
  /// Creates a signal holding [initialValue].
  LxSignal(
    T initialValue, {
    this.debugLabel,
    LxEquality<T>? equals,
    LxDisposable? owner,
  }) : _value = initialValue,
       _equals = equals ?? _defaultEquals<T>,
       _owner = owner;

  T _value;
  final LxEquality<T> _equals;
  final LxDisposable? _owner;
  final Set<LxVoidCallback> _listeners = <LxVoidCallback>{};
  final Set<LxVoidCallback> _dirtyListeners = <LxVoidCallback>{};
  bool _disposed = false;

  @override
  final String? debugLabel;

  /// Whether [dispose] has been called on this signal.
  @override
  bool get isDisposed => _disposed;

  @override
  T get value {
    LxDependencyTracker.reportRead(this);
    return _value;
  }

  @override
  T peek() => _value;

  @override
  set value(T nextValue) {
    // Disposed signals are inert: a late write (for example an in-flight
    // async callback that settled after the owning scope unmounted) must
    // never mutate `_value`, notify observers or throw in release builds.
    if (_disposed) {
      return;
    }
    if (_equals(_value, nextValue)) {
      return;
    }
    LxDependencyTracker.reportWrite(this);
    final previous = _value;
    _value = nextValue;
    LxStateEngine.notifyChange(
      LxStateChange<T>(
        label: debugLabel ?? 'LxSignal',
        previousValue: previous,
        nextValue: nextValue,
        ownerType: _owner?.runtimeType ?? runtimeType,
        timestamp: DateTime.now().toUtc(),
      ),
    );
    lxTrace(
      'LxSignal.write',
      () {
        _markDerivedDirty();
        _scheduleNotify();
      },
      args: <String, Object?>{'label': debugLabel ?? 'LxSignal'},
    );
  }

  @override
  void update(T Function(T current) updater) {
    value = updater(_value);
  }

  /// Mutates [_value] in place (useful for mutable collections) and forces
  /// listener notification.
  void notifyListeners() {
    if (_disposed) {
      return;
    }
    _markDerivedDirty();
    _scheduleNotify();
  }

  void _markDerivedDirty() {
    if (_dirtyListeners.isEmpty) {
      return;
    }
    for (final listener in List<LxVoidCallback>.of(_dirtyListeners)) {
      listener();
    }
  }

  @override
  void addDirtyListener(LxVoidCallback listener) {
    if (!_disposed) {
      _dirtyListeners.add(listener);
    }
  }

  @override
  void removeDirtyListener(LxVoidCallback listener) {
    _dirtyListeners.remove(listener);
  }

  void _scheduleNotify() {
    if (_listeners.isEmpty) {
      return;
    }
    if (_BatchController.isBatching) {
      _BatchController.enqueue(_emitNow);
      return;
    }
    _emitNow();
  }

  void _emitNow() {
    if (_disposed || _listeners.isEmpty) {
      return;
    }
    final snapshot = List<LxVoidCallback>.of(_listeners);
    for (final listener in snapshot) {
      if (!_disposed && _listeners.contains(listener)) {
        // Listener isolation: one faulty subscriber must not prevent the
        // remaining subscribers from receiving the notification.
        try {
          listener();
        } on Object catch (error, stackTrace) {
          LxStateEngine.reportError(
            'LxSignal.listener(${debugLabel ?? 'LxSignal'})',
            error,
            stackTrace,
          );
        }
      }
    }
  }

  @override
  void addListener(LxVoidCallback listener) {
    if (_disposed) {
      return;
    }
    _listeners.add(listener);
  }

  @override
  void removeListener(LxVoidCallback listener) {
    _listeners.remove(listener);
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _listeners.clear();
    _dirtyListeners.clear();
  }
}

/// Lazy, memoized derived reactive value that automatically tracks any
/// [LxReadable] accessed while evaluating its compute callback.
class LxComputed<T> implements LxReadable<T>, LxDisposable, _LxDirtySource {
  /// Creates a derived reactive value backed by [compute].
  LxComputed(
    T Function() compute, {
    this.debugLabel,
    LxEquality<T>? equals,
    LxDisposable? owner,
  }) : _compute = compute,
       _equals = equals ?? _defaultEquals<T>,
       _owner = owner;

  final T Function() _compute;
  final LxEquality<T> _equals;
  final LxDisposable? _owner;
  final Set<LxVoidCallback> _listeners = <LxVoidCallback>{};
  final Set<LxVoidCallback> _dirtyListeners = <LxVoidCallback>{};
  final Set<LxListenable> _dependencies = <LxListenable>{};

  late T _cachedValue;
  late T _lastNotifiedValue;
  bool _hasValue = false;
  bool _hasLastNotified = false;
  bool _dirty = true;
  bool _isComputing = false;
  bool _disposed = false;

  @override
  final String? debugLabel;

  /// Whether [dispose] has been called on this computed signal.
  @override
  bool get isDisposed => _disposed;

  @override
  T get value {
    LxDependencyTracker.reportRead(this);
    return peek();
  }

  @override
  T peek() {
    if (_dirty || !_hasValue) {
      _recompute();
    }
    return _cachedValue;
  }

  T _recompute() {
    if (_isComputing) {
      final name = debugLabel ?? 'LxComputed';
      throw StateError('Circular dependency detected in LxComputed($name).');
    }
    if (_disposed && _hasValue) {
      return _cachedValue;
    }
    return lxTrace(
      'LxComputed.recompute',
      _recomputeBody,
      args: <String, Object?>{'label': debugLabel ?? 'LxComputed'},
    );
  }

  T _recomputeBody() {
    _isComputing = true;
    final nextDependencies = <LxListenable>{};
    var succeeded = false;
    try {
      final nextValue = LxDependencyTracker.track(nextDependencies, _compute);
      // Sync dependencies only after a successful evaluation so a failed
      // branch never leaves the computed subscribed to stale dependencies.
      _syncDependencies(nextDependencies);
      final changed = !_hasValue || !_equals(_cachedValue, nextValue);
      if (changed && _hasValue) {
        LxStateEngine.notifyChange(
          LxStateChange<T>(
            label: debugLabel ?? 'LxComputed',
            previousValue: _cachedValue,
            nextValue: nextValue,
            ownerType: _owner?.runtimeType ?? runtimeType,
            timestamp: DateTime.now().toUtc(),
          ),
        );
      }
      _cachedValue = nextValue;
      _hasValue = true;
      _dirty = false;
      succeeded = true;
      return _cachedValue;
    } catch (error, stackTrace) {
      LxStateEngine.notifyError(
        _owner,
        error,
        stackTrace,
        label: debugLabel ?? 'LxComputed',
      );
      rethrow;
    } finally {
      _isComputing = false;
      // On failure the computed must not be left subscribed to dependencies
      // that may have been read before the throw. Detach them so a recovery
      // re-subscribes cleanly on the next read; a listener-driven change also
      // stays dirty until the failure is resolved.
      if (!succeeded) {
        _detachAllDependencies();
        _dirty = true;
      }
    }
  }

  void _markDirty() {
    if (_disposed || _dirty) {
      return;
    }
    _dirty = true;
    _markDerivedDirty();
  }

  void _markDerivedDirty() {
    if (_dirtyListeners.isEmpty) {
      return;
    }
    for (final listener in List<LxVoidCallback>.of(_dirtyListeners)) {
      listener();
    }
  }

  @override
  void addDirtyListener(LxVoidCallback listener) {
    if (!_disposed) {
      _dirtyListeners.add(listener);
    }
  }

  @override
  void removeDirtyListener(LxVoidCallback listener) {
    _dirtyListeners.remove(listener);
  }

  void _detachAllDependencies() {
    for (final dep in _dependencies) {
      dep.removeListener(_onDependencyChanged);
      if (dep is _LxDirtySource) {
        dep.removeDirtyListener(_markDirty);
      }
    }
    _dependencies.clear();
  }

  void _syncDependencies(Set<LxListenable> nextDependencies) {
    for (final dep in _dependencies) {
      if (!nextDependencies.contains(dep)) {
        dep.removeListener(_onDependencyChanged);
        if (dep is _LxDirtySource) {
          dep.removeDirtyListener(_markDirty);
        }
      }
    }
    for (final dep in nextDependencies) {
      if (!_dependencies.contains(dep)) {
        dep.addListener(_onDependencyChanged);
        if (dep is _LxDirtySource) {
          dep.addDirtyListener(_markDirty);
        }
      }
    }
    _dependencies
      ..clear()
      ..addAll(nextDependencies);
  }

  void _onDependencyChanged() {
    if (_disposed) {
      return;
    }
    _markDirty();
    if (_listeners.isEmpty) {
      _dirty = true;
      return;
    }

    // Recompute if dirty (or already eagerly pulled by a downstream diamond
    // reader during phase 1), and notify only if the observable value differs
    // from the last value delivered to downstream listeners.
    if (_dirty || !_hasValue) {
      try {
        _recompute();
      } on Object catch (error, stackTrace) {
        // A failed eager recomputation must not escape into the emitting
        // signal's listener loop. The computed stays dirty so the next read
        // retries, and downstream listeners are notified to surface the error.
        _dirty = true;
        LxStateEngine.notifyError(
          _owner,
          error,
          stackTrace,
          label: debugLabel ?? 'LxComputed',
        );
        _emitNow();
        return;
      }
    }
    if (!_hasLastNotified || !_equals(_lastNotifiedValue, _cachedValue)) {
      _lastNotifiedValue = _cachedValue;
      _hasLastNotified = true;
      if (_BatchController.isBatching) {
        _BatchController.enqueue(_emitNow);
      } else {
        _emitNow();
      }
    }
  }

  void _emitNow() {
    if (_disposed || _listeners.isEmpty) {
      return;
    }
    final snapshot = List<LxVoidCallback>.of(_listeners);
    for (final listener in snapshot) {
      if (!_disposed && _listeners.contains(listener)) {
        // Listener isolation: one faulty subscriber must not prevent the
        // remaining subscribers from receiving the notification.
        try {
          listener();
        } on Object catch (error, stackTrace) {
          LxStateEngine.reportError(
            'LxSignal.listener(${debugLabel ?? 'LxSignal'})',
            error,
            stackTrace,
          );
        }
      }
    }
  }

  @override
  void addListener(LxVoidCallback listener) {
    if (_disposed) {
      return;
    }
    if (_dirty || !_hasValue) {
      _recompute();
    }
    if (!_hasLastNotified && _hasValue) {
      _lastNotifiedValue = _cachedValue;
      _hasLastNotified = true;
    }
    _listeners.add(listener);
  }

  @override
  void removeListener(LxVoidCallback listener) {
    _listeners.remove(listener);
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _detachAllDependencies();
    _listeners.clear();
    _dirtyListeners.clear();
  }
}

/// Extension adding a one-line subscription handle to any reactive source.
extension LxReadableSub on LxListenable {
  /// Registers [listener] and returns a teardown handle that unregisters it.
  ///
  /// Handy in `initState` / `onInit` where the matching `removeListener` call
  /// lives far away:
  ///
  /// ```dart
  /// void initState() {
  ///   super.initState();
  ///   final stop = store.count.sub(() => setState(() {}));
  ///   _teardowns.add(stop);
  /// }
  /// ```
  LxTeardown sub(LxVoidCallback listener) {
    addListener(listener);
    return () => removeListener(listener);
  }
}
