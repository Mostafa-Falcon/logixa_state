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

  bool _valuesEqual(R previous, R next) {
    final customEquals = widget.equals;
    if (customEquals != null) {
      return customEquals(previous, next);
    }
    return previous == next;
  }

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
