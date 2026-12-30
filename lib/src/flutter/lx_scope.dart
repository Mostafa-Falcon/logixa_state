import 'dart:async';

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
  ///
  /// When [lazy] is true the store is built on the first descendant lookup
  /// instead of immediately during mount, matching provider-style usage
  /// without losing tree-scoped ownership.
  ///
  /// When [autoStart] is true (the default) a store created here is also
  /// started through [LxStore.start], so async `onStart` hooks run without a
  /// manual call. Start failures are reported through
  /// [LxStateEngine.observer] and kept on [LxStore.startError] rather than
  /// thrown into the widget tree, so one failed service never blanks the app.
  const LxScope({
    required T Function(BuildContext context) create,
    required this.child,
    bool lazy = false,
    bool autoStart = true,
    super.key,
  }) : _create = create,
       _value = null,
       _ownsLifecycle = true,
       _lazy = lazy,
       _autoStart = autoStart;

  /// Provides an externally managed [value] to descendants without disposing it
  /// when this widget unmounts.
  const LxScope.value({
    required T value,
    required this.child,
    super.key,
  }) : _create = null,
       _value = value,
       _ownsLifecycle = false,
       _lazy = false,
       _autoStart = false;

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
  final bool _lazy;
  final bool _autoStart;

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
  ///
  /// When the ancestor scope was created lazily, this triggers store creation
  /// and initialization on first lookup.
  static T? maybeOf<T extends LxDisposable>(BuildContext context) {
    final inherited = context
        .getInheritedWidgetOfExactType<_LxInheritedScope<T>>();
    if (inherited == null) {
      return null;
    }
    // Lazy scopes build the inherited widget with a null snapshot; create the
    // store on first lookup so `maybeOf`/`readLx` also trigger lazy creation.
    if (inherited.store == null) {
      inherited.state._ensureStore();
    }
    return inherited.state.store;
  }

  /// Looks up the nearest ancestor store of type [T] and registers [context] to
  /// rebuild if an `LxScope.value` swaps the instance itself.
  static T dependOn<T extends LxDisposable>(BuildContext context) {
    final inherited = context
        .dependOnInheritedWidgetOfExactType<_LxInheritedScope<T>>();
    if (inherited == null) {
      throw FlutterError('No LxScope<$T> found in widget ancestry.');
    }
    if (inherited.store == null) {
      inherited.state._ensureStore();
    }
    return inherited.state.store ??
        (throw FlutterError('LxScope<$T> failed to create its store.'));
  }

  @override
  Type get scopeType => T;

  @override
  Widget buildWithChild(Widget child) {
    if (_ownsLifecycle) {
      return LxScope<T>(
        key: key,
        create: _create!,
        lazy: _lazy,
        autoStart: _autoStart,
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
  /// Null until created; lazy scopes defer creation until first lookup.
  T? _store;
  bool _initialized = false;

  /// Whether the current [_store] was created and is owned by this scope.
  ///
  /// Kept separate from `widget._ownsLifecycle` so ownership is tracked per
  /// store instance: when the widget switches between `LxScope(create:)` and
  /// `LxScope.value` the previous store is disposed or released according to
  /// the mode it was acquired in, not the new widget's mode.
  bool _ownsStore = false;

  /// Current store snapshot exposed to inherited scope lookups.
  T? get store => _store;

  /// Creates and initializes the owned store (or adopts the external value).
  void _ensureStore() {
    if (_store != null) {
      return;
    }
    if (widget._ownsLifecycle) {
      final store = widget._create!(context);
      _store = store;
      _ownsStore = true;
      if (store is LxStore) {
        if (!store.isInitialized) {
          store.initialize();
        }
        if (widget._autoStart) {
          _startStore(store);
        }
      }
    } else {
      _store = widget._value;
      _ownsStore = false;
    }
  }

  /// Runs [LxStore.start] without letting a failed service tear down the
  /// widget subtree.
  void _startStore(LxStore store) {
    unawaited(
      store.start().catchError((Object error, StackTrace stackTrace) {
        // `start` already reported through LxStateEngine; swallow here so the
        // widget tree stays alive and `store.startError` is what UI reads.
        return;
      }),
    );
  }

  /// Releases the current store when it is no longer the one this scope should
  /// expose.
  ///
  /// Only a store this scope created is disposed; an externally provided
  /// `LxScope.value` is dropped without disposing because its owner is outside
  /// the widget tree.
  void _releaseStore() {
    final previous = _store;
    if (previous != null && _ownsStore && !previous.isDisposed) {
      previous.dispose();
    }
    _store = null;
    _ownsStore = false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) {
      return;
    }
    _initialized = true;
    if (!widget._lazy) {
      _ensureStore();
    }
  }

  @override
  void didUpdateWidget(covariant LxScope<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Same ownership mode: only an external value swap can change the store.
    if (!widget._ownsLifecycle && !oldWidget._ownsLifecycle) {
      if (!identical(widget._value, _store)) {
        _store = widget._value;
        _ownsStore = false;
      }
      return;
    }
    // Ownership mode changed (create <-> value). The old store must not leak
    // into the new mode: dispose it if we owned it, otherwise just release it,
    // then let the next lookup create or adopt the correct store.
    if (widget._ownsLifecycle != oldWidget._ownsLifecycle) {
      _releaseStore();
      if (!widget._lazy) {
        _ensureStore();
      }
      return;
    }
    // Both modes own a store: a new `create` callback means a new instance.
    if (widget._ownsLifecycle &&
        oldWidget._ownsLifecycle &&
        !identical(widget._create, oldWidget._create)) {
      _releaseStore();
      if (!widget._lazy) {
        _ensureStore();
      }
    }
  }

  @override
  void dispose() {
    // Dispose only the store this scope actually owns, regardless of what the
    // final widget configuration says.
    final store = _store;
    if (_ownsStore && store != null && !store.isDisposed) {
      store.dispose();
    }
    _store = null;
    _ownsStore = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _LxInheritedScope<T>(
    // Snapshot the store instance into the inherited widget so that
    // `updateShouldNotify` can compare the previous snapshot with the new
    // one. Comparing `state.store` on both sides would always be identical
    // because both widgets share the same State object.
    store: _store,
    state: this,
    child: widget.child,
  );
}

class _LxInheritedScope<T extends LxDisposable> extends InheritedWidget {
  const _LxInheritedScope({
    required this.state,
    required this.store,
    required super.child,
  });

  final _LxScopeState<T> state;

  /// Store instance exposed when this inherited widget was built.
  final T? store;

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
