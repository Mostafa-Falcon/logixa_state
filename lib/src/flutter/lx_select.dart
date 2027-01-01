import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:logixa_state/core.dart';
import 'package:logixa_state/src/flutter/lx_scope.dart';

/// Dependency-tracking extension that lets a widget subscribe to a *slice* of
/// a store instead of rebuilding for every store change.
///
/// `context.select` is the ergonomic sibling of `LxWatch` for the common case
/// "I only care about one derived value":
///
/// ```dart
/// Text('Count: ${context.select<CounterStore, int>((s) => s.count.value)}')
/// ```
///
/// The selector runs inside a tracking scope, so every `LxReadable` it reads
/// becomes a dependency. The widget rebuilds only when the projected value
/// changes according to the optional `equals` comparator (defaults to `==`).
/// Dependencies are attached
/// to the calling element and removed automatically when it unmounts, so
/// there is nothing to dispose manually.
extension LxBuildContextSelect on BuildContext {
  /// Subscribes to the [LxReadable] values read by [selector] and rebuilds
  /// the calling widget only when the projected value [R] changes.
  ///
  /// [selector] must be side-effect free and fast: it runs on every dependency
  /// change and on every build of the calling widget.
  R select<T extends LxDisposable, R>(
    R Function(T store) selector, {
    bool Function(R previous, R next)? equals,
  }) {
    final element = this as Element;
    final store = LxScope.dependOn<T>(this);
    return _LxSelectBinding.instance.select<T, R>(
      element,
      store,
      selector,
      equals,
    );
  }
}

/// Per-[Element] subscription bookkeeping used by [LxBuildContextSelect].
///
/// State is attached to the element through an [Expando] and cleaned up
/// lazily once the element is no longer mounted. A framework `dispose` hook
/// cannot be registered from outside the element, and the expando makes the
/// subscription garbage-collectable together with the element itself.
class _LxSelectBinding {
  _LxSelectBinding._();

  static final _LxSelectBinding instance = _LxSelectBinding._();

  final Expando<_LxSelectSubscription> _subscriptions =
      Expando<_LxSelectSubscription>('logixa_state.select');

  R select<T extends LxDisposable, R>(
    Element element,
    T store,
    R Function(T store) selector,
    bool Function(R previous, R next)? equals,
  ) {
    var sub = _subscriptions[element];
    if (sub == null) {
      sub = _LxSelectSubscription(element, () {
        _subscriptions[element] = null;
      });
      _subscriptions[element] = sub;
    }
    return sub.read<T, R>(store, selector, equals);
  }
}

/// Tracks dependencies and the last projected value for one [Element].
class _LxSelectSubscription {
  _LxSelectSubscription(this._element, this._detachFromBinding);

  final Element _element;
  final void Function() _detachFromBinding;

  final Set<LxListenable> _dependencies = <LxListenable>{};
  Object? _lastValue;
  bool _hasValue = false;
  bool _rebuildScheduled = false;
  bool _detached = false;
  Object? Function()? _selector;
  bool Function(Object? previous, Object? next)? _equals;

  /// Runs [selector] inside a tracking scope, updates the dependency set and
  /// returns the projected value.
  R read<T extends LxDisposable, R>(
    T store,
    R Function(T store) selector,
    bool Function(R previous, R next)? equals,
  ) {
    _detachIfUnmounted();
    _selector = () => selector(store);
    _equals = equals == null
        ? null
        : (previous, next) => equals(previous as R, next as R);
    final nextDependencies = <LxListenable>{};
    final nextValue = LxDependencyTracker.track<R>(
      nextDependencies,
      () => selector(store),
    );
    _syncDependencies(nextDependencies);
    _lastValue = nextValue;
    _hasValue = true;
    return nextValue;
  }

  void _onDependencyChanged() {
    if (_detached || !_element.mounted || _rebuildScheduled) {
      return;
    }
    final selector = _selector;
    if (selector == null) {
      return;
    }
    // Re-evaluate the projection on a dependency change. The selector runs
    // inside a tracking scope so the dependency set stays in lockstep with
    // the latest branch, exactly like LxWatch does on build.
    final nextDependencies = <LxListenable>{};
    final nextValue = LxDependencyTracker.track<Object?>(
      nextDependencies,
      selector,
    );
    _syncDependencies(nextDependencies);
    final equals = _equals;
    final unchanged =
        _hasValue &&
        (equals != null
            ? equals(_lastValue, nextValue)
            : _lastValue == nextValue);
    if (!unchanged) {
      _lastValue = nextValue;
      _hasValue = true;
      _scheduleRebuild();
    }
  }

  /// Schedules a rebuild of the subscribing element.
  ///
  /// When the binding is inside a frame (build/layout) the rebuild is posted
  /// for the next frame through a post-frame callback. Outside of a frame
  /// (idle, event handlers, tests) `markNeedsBuild` is called directly so the
  /// element is dirty before the very next `pump()` — no frame is wasted.
  void _scheduleRebuild() {
    if (_rebuildScheduled || !_element.mounted) {
      return;
    }
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.idle) {
      _element.markNeedsBuild();
      return;
    }
    _rebuildScheduled = true;
    binding
      ..addPostFrameCallback((_) {
        _rebuildScheduled = false;
        if (_detached || !_element.mounted) {
          return;
        }
        _element.markNeedsBuild();
      })
      ..ensureVisualUpdate();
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

  void _detachIfUnmounted() {
    if (_detached || _element.mounted) {
      return;
    }
    _detach();
  }

  void _detach() {
    if (_detached) {
      return;
    }
    _detached = true;
    for (final dep in _dependencies) {
      dep.removeListener(_onDependencyChanged);
    }
    _dependencies.clear();
    _detachFromBinding();
  }
}
