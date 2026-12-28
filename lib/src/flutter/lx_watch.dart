import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:logixa_state/core.dart';
import 'package:logixa_state/src/flutter/lx_scope.dart';

/// Fine-grained reactive builder that automatically tracks any `LxReadable`
/// read via `.value` during [builder] and rebuilds *only* this widget when any
/// tracked source changes.
///
/// Offers GetX `Obx` ergonomics without global controllers, and automatically
/// unsubscribes removed dependencies across conditional branches.
class LxWatch extends StatefulWidget {
  /// Creates a reactive widget driven by signals read inside [builder].
  const LxWatch(
    this.builder, {
    super.key,
  });

  /// Builder evaluated inside a reactive tracking scope.
  final Widget Function(BuildContext context) builder;

  @override
  State<LxWatch> createState() => _LxWatchState();
}

class _LxWatchState extends State<LxWatch> {
  final Set<LxListenable> _dependencies = <LxListenable>{};
  bool _rebuildScheduled = false;

  /// Coalesces listener notifications into a single rebuild. When a signal is
  /// updated during the build/layout phase we defer with a post-frame callback
  /// so `setState` never runs mid-frame.
  void _onDependencyChanged() {
    if (!mounted || _rebuildScheduled) {
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      _rebuildScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _rebuildScheduled = false;
        if (mounted) {
          setState(() {});
        }
      });
      return;
    }
    setState(() {});
  }

  /// Keeps listener subscriptions in lockstep with the dependencies read by the
  /// latest build, dropping stale branches and subscribing to new ones.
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

  @override
  void dispose() {
    for (final dep in _dependencies) {
      dep.removeListener(_onDependencyChanged);
    }
    _dependencies.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nextDependencies = <LxListenable>{};
    final built = LxDependencyTracker.track<Widget>(
      nextDependencies,
      () => widget.builder(context),
    );
    _syncDependencies(nextDependencies);
    return built;
  }
}

/// Explicit BLoC-style selector widget backed by `LxScope<T>` and reactive
/// tracking inside [selector].
///
/// Rebuilds [builder] only when the selected value `R` changes according to
/// [equals] (defaults to `==`), passing an optional cached [child] subtree.
class LxSelector<T extends LxDisposable, R> extends StatefulWidget {
  /// Creates an [LxSelector] observing a derived slice of store [T].
  const LxSelector({
    required this.selector,
    required this.builder,
    this.equals,
    this.child,
    super.key,
  });

  /// Projects a slice of type [R] from the nearest ancestor store [T].
  final R Function(T store) selector;

  /// Builds the widget for the current selected slice [R].
  final Widget Function(BuildContext context, R value, Widget? child) builder;

  /// Optional custom equality comparator for [R].
  final bool Function(R previous, R next)? equals;

  /// Optional static subtree passed unchanged into [builder].
  final Widget? child;

  @override
  State<LxSelector<T, R>> createState() => _LxSelectorState<T, R>();
}

class _LxSelectorState<T extends LxDisposable, R>
    extends State<LxSelector<T, R>> {
  final Set<LxListenable> _dependencies = <LxListenable>{};
  late R _selectedValue;
  bool _hasSelected = false;

  /// Compares the previous selected value with the next candidate, using the
  /// optional custom [LxSelector.equals] comparator when provided.
  bool _valuesEqual(R previous, R next) {
    final customEquals = widget.equals;
    if (customEquals != null) {
      return customEquals(previous, next);
    }
    return previous == next;
  }

  /// Recomputes the selected slice after a tracked dependency changed and
  /// rebuilds only when the projected value actually differs.
  void _onDependencyChanged() {
    if (!mounted) {
      return;
    }
    final store = LxScope.maybeOf<T>(context);
    if (store == null) {
      return;
    }
    final nextDeps = <LxListenable>{};
    final nextValue = LxDependencyTracker.track<R>(
      nextDeps,
      () => widget.selector(store),
    );
    _syncDependencies(nextDeps);
    if (!_hasSelected || !_valuesEqual(_selectedValue, nextValue)) {
      _selectedValue = nextValue;
      _hasSelected = true;
      setState(() {});
    }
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

  @override
  void dispose() {
    for (final dep in _dependencies) {
      dep.removeListener(_onDependencyChanged);
    }
    _dependencies.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = LxScope.dependOn<T>(context);
    final nextDeps = <LxListenable>{};
    _selectedValue = LxDependencyTracker.track<R>(
      nextDeps,
      () => widget.selector(store),
    );
    _hasSelected = true;
    _syncDependencies(nextDeps);
    return widget.builder(context, _selectedValue, widget.child);
  }
}

/// Declarative rendering of an [LxAsyncSignal] through loading, error, and
/// data builders — equivalent to GetX `Obx` + manual `isLoading` flags but
/// type-safe and stale-request aware.
class LxAsyncBuilder<T> extends StatefulWidget {
  /// Creates a builder bound to [asyncSignal].
  const LxAsyncBuilder({
    required this.asyncSignal,
    required this.builder,
    super.key,
  });

  /// Async signal observed by this widget.
  final LxAsyncSignal<T> asyncSignal;

  /// Builder invoked for every state snapshot.
  final Widget Function(BuildContext context, LxAsyncState<T> state) builder;

  @override
  State<LxAsyncBuilder<T>> createState() => _LxAsyncBuilderState<T>();
}

class _LxAsyncBuilderState<T> extends State<LxAsyncBuilder<T>> {
  bool _scheduled = false;

  /// Coalesces async state notifications into one rebuild, deferring past the
  /// build phase when the signal notifies mid-frame.
  void _onChanged() {
    if (!mounted || _scheduled) {
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      _scheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (mounted) {
          setState(() {});
        }
      });
      return;
    }
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.asyncSignal.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant LxAsyncBuilder<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.asyncSignal, widget.asyncSignal)) {
      oldWidget.asyncSignal.removeListener(_onChanged);
      widget.asyncSignal.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    widget.asyncSignal.removeListener(_onChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, widget.asyncSignal.value);
}

/// Declarative consumer that rebuilds on a provided store and lets the
/// builder read signals directly. Lookup happens inside [LxWatch] so swapping a
/// provided store instance also triggers a rebuild.
class LxConsumer<T extends LxDisposable> extends StatelessWidget {
  /// Creates a consumer that looks up an ancestor store of type [T].
  const LxConsumer({
    required this.builder,
    this.child,
    super.key,
  });

  /// Builds content from the resolved store.
  final Widget Function(BuildContext context, T store, Widget? child) builder;

  /// Optional static child forwarded to [builder].
  final Widget? child;

  @override
  Widget build(BuildContext context) => LxWatch(
    (_) => builder(context, LxScope.of<T>(context), child),
  );
}

/// Listens to [listenable] and invokes [listener] on every change without
/// rebuilding [child] — ideal for showing snackbars, navigation, or analytics
/// in response to state transitions.
class LxListener extends StatefulWidget {
  /// Creates a listener observing [listenable].
  const LxListener({
    required this.listenable,
    required this.listener,
    required this.child,
    super.key,
  });

  /// Reactive source being observed.
  final LxListenable listenable;

  /// Callback invoked whenever the listenable changes.
  final void Function() listener;

  /// Child rendered unchanged.
  final Widget child;

  @override
  State<LxListener> createState() => _LxListenerState();
}

class _LxListenerState extends State<LxListener> {
  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_handle);
  }

  @override
  void didUpdateWidget(covariant LxListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.listenable, widget.listenable)) {
      oldWidget.listenable.removeListener(_handle);
      widget.listenable.addListener(_handle);
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_handle);
    super.dispose();
  }

  /// Forwards the latest signal change to the declarative listener callback
  /// without scheduling any widget rebuild.
  void _handle() => widget.listener();

  @override
  Widget build(BuildContext context) => widget.child;
}
