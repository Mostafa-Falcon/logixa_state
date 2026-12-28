import 'package:flutter/widgets.dart';

import 'package:logixa_state/core.dart';

/// Base abstraction allowing heterogeneous [LxScope] instances inside
/// [LxMultiScope] while preserving full static type safety.
abstract interface class LxScopeEntry {
  /// Store type wrapped by this scope entry.
  Type get scopeType;

  /// Wraps [child] with this scope widget.
  Widget buildWithChild(Widget child);
}

/// Binds an [LxDisposable] store lifecycle to a Flutter widget subtree.
///
/// Unlike global mutable service locators (`Get.put`), an [LxScope] creates its
/// store strictly for the subtree under it and automatically disposes it when
/// removed from the widget tree.
class LxScope<T extends LxDisposable> extends StatefulWidget
    implements LxScopeEntry {
  /// Creates and owns a store built by [create], calling [LxStore.initialize]
  /// when mounted and [LxDisposable.dispose] when unmounted.
  const LxScope({
    required T Function(BuildContext context) create,
    required this.child,
    super.key,
  }) : _create = create,
       _value = null,
       _ownsLifecycle = true;

  /// Provides an externally managed [value] to descendants without disposing it
  /// when this widget unmounts.
  const LxScope.value({
    required T value,
    required this.child,
    super.key,
  }) : _create = null,
       _value = value,
       _ownsLifecycle = false;

  /// Creates a reusable [LxScopeEntry] factory for [LxMultiScope].
  static LxScopeEntry create<T extends LxDisposable>(
    T Function(BuildContext context) builder,
  ) => _LxScopeFactoryEntry<T>(builder);

  /// Creates a reusable [LxScopeEntry] wrapping an external [value] for
  /// [LxMultiScope].
  static LxScopeEntry valueEntry<T extends LxDisposable>(T value) =>
      _LxScopeValueEntry<T>(value);

  final T Function(BuildContext context)? _create;
  final T? _value;
  final bool _ownsLifecycle;

  /// Subtree that can access the provided store via [of], [maybeOf], or
  /// `context.readLx<T>()`.
  final Widget child;

  /// Returns the nearest ancestor store of type [T] without subscribing
  /// [context] to inherited store identity swaps (use `LxWatch` or `LxSelector`
  /// for reactive UI updates).
  static T of<T extends LxDisposable>(BuildContext context) {
    final store = maybeOf<T>(context);
    if (store == null) {
      throw FlutterError.fromParts(<DiagnosticsNode>[
        ErrorSummary('No LxScope<$T> found in widget ancestry.'),
        ErrorDescription(
          'Ensure an LxScope<$T> or LxMultiScope wraps the calling widget.',
        ),
      ]);
    }
    return store;
  }

  /// Returns the nearest ancestor store of type [T], or `null` if absent.
  static T? maybeOf<T extends LxDisposable>(BuildContext context) {
    final inherited = context
        .getInheritedWidgetOfExactType<_LxInheritedScope<T>>();
    return inherited?.store;
  }

  /// Looks up the nearest ancestor store of type [T] and registers [context] to
  /// rebuild if an `LxScope.value` swaps the instance itself.
  static T dependOn<T extends LxDisposable>(BuildContext context) {
    final inherited = context
        .dependOnInheritedWidgetOfExactType<_LxInheritedScope<T>>();
    if (inherited == null) {
      throw FlutterError('No LxScope<$T> found in widget ancestry.');
    }
    return inherited.store;
  }

  @override
  Type get scopeType => T;

  @override
  Widget buildWithChild(Widget child) {
    if (_ownsLifecycle) {
      return LxScope<T>(
        key: key,
        create: _create!,
        child: child,
      );
    }
    return LxScope<T>.value(
      key: key,
      value: _value!,
      child: child,
    );
  }

  @override
  State<LxScope<T>> createState() => _LxScopeState<T>();
}

class _LxScopeState<T extends LxDisposable> extends State<LxScope<T>> {
  late T _store;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) {
      return;
    }
    _initialized = true;
    if (widget._ownsLifecycle) {
      _store = widget._create!(context);
      final store = _store;
      if (store is LxStore && !store.isInitialized) {
        store.initialize();
      }
    } else {
      _store = widget._value!;
    }
  }

  @override
  void didUpdateWidget(covariant LxScope<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget._ownsLifecycle &&
        !oldWidget._ownsLifecycle &&
        !identical(widget._value, _store)) {
      _store = widget._value!;
    }
  }

  @override
  void dispose() {
    if (widget._ownsLifecycle && !_store.isDisposed) {
      _store.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _LxInheritedScope<T>(
    store: _store,
    child: widget.child,
  );
}

class _LxInheritedScope<T extends LxDisposable> extends InheritedWidget {
  const _LxInheritedScope({
    required this.store,
    required super.child,
  });

  final T store;

  @override
  bool updateShouldNotify(covariant _LxInheritedScope<T> oldWidget) =>
      !identical(oldWidget.store, store);
}

class _LxScopeFactoryEntry<T extends LxDisposable> implements LxScopeEntry {
  const _LxScopeFactoryEntry(this.builder);
  final T Function(BuildContext context) builder;

  @override
  Type get scopeType => T;

  @override
  Widget buildWithChild(Widget child) => LxScope<T>(
    create: builder,
    child: child,
  );
}

class _LxScopeValueEntry<T extends LxDisposable> implements LxScopeEntry {
  const _LxScopeValueEntry(this.value);
  final T value;

  @override
  Type get scopeType => T;

  @override
  Widget buildWithChild(Widget child) => LxScope<T>.value(
    value: value,
    child: child,
  );
}

/// Composes multiple [LxScopeEntry] instances without deeply nested widget
/// trees.
class LxMultiScope extends StatelessWidget {
  /// Creates an [LxMultiScope] wrapping [child] in every entry from [scopes].
  const LxMultiScope({
    required this.scopes,
    required this.child,
    super.key,
  });

  /// Scopes applied from top (outermost) to bottom (innermost).
  final List<LxScopeEntry> scopes;

  /// Descendant subtree that can read all provided stores.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    var current = child;
    for (final entry in scopes.reversed) {
      current = entry.buildWithChild(current);
    }
    return current;
  }
}

/// Convenience extensions on [BuildContext] for ergonomic store lookups.
extension LxBuildContextX on BuildContext {
  /// Reads the nearest ancestor store of type [T] without creating a rebuild
  /// dependency on the enclosing `LxScope`.
  T readLx<T extends LxDisposable>() => LxScope.of<T>(this);

  /// Reads the nearest ancestor store of type [T], or `null` if none exists.
  T? maybeReadLx<T extends LxDisposable>() => LxScope.maybeOf<T>(this);
}
