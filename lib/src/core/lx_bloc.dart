import 'dart:async';
import 'dart:collection';

import 'package:logixa_state/src/core/lx_async.dart';
import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_observer.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';
import 'package:logixa_state/src/core/lx_trace.dart';
import 'package:meta/meta.dart';

/// Immutable description of a single synchronous state transition emitted by
/// an [LxBloc] pipeline.
@immutable
class LxTransition<State, Action> {
  /// Creates an [LxTransition] record linking [currentState] and [state].
  const LxTransition({
    required this.currentState,
    required this.action,
    required this.state,
  });

  /// State that was active before [action] was dispatched.
  final State currentState;

  /// Action that triggered the transition.
  final Action action;

  /// Resulting state produced by the reducer.
  final State state;

  @override
  String toString() =>
      'LxTransition(action: $action, current: $currentState, next: $state)';
}

/// Signature for a pure state reducer.
typedef LxReducer<State, Action> = State Function(State state, Action action);

/// Signature for the middleware hook executed around every dispatched action.
typedef LxMiddleware<State, Action> =
    State Function(State state, Action action, LxReducer<State, Action> next);

/// Signature for the optional post-transition sink.
typedef LxTransitionCallback<State, Action> =
    void Function(LxTransition<State, Action> transition);

/// Determines how an [LxBloc.dispatch] call runs.
enum LxDispatchMode {
  /// Executes the reducer immediately (BLoC-style synchronous dispatch).
  sync,

  /// Executes the reducer after the current microtask queue drains.
  microtask,

  /// Executes the reducer on the next event-loop turn.
  eventLoop,
}

/// Unidirectional, reducer-driven reactive store inspired by BLoC's
/// predictability, exposed with signals-based ergonomics and zero boilerplate.
class LxBloc<State, Action> implements LxDisposable {
  /// Creates a reducer-driven store seeded with [initialState].
  LxBloc({
    required State initialState,
    required LxReducer<State, Action> reducer,
    List<LxMiddleware<State, Action>> middleware = const [],
    LxTransitionCallback<State, Action>? onTransition,
    this.debugLabel,
    this.owner,
  }) : _reducer = reducer,
       _middleware = List<LxMiddleware<State, Action>>.of(middleware),
       _onTransition = onTransition,
       _state = LxSignal<State>(
         initialState,
         debugLabel: debugLabel ?? 'LxBloc',
         owner: owner,
       );

  final LxReducer<State, Action> _reducer;
  final List<LxMiddleware<State, Action>> _middleware;
  final LxTransitionCallback<State, Action>? _onTransition;
  final LxSignal<State> _state;
  final StreamController<LxTransition<State, Action>> _transitionController =
      StreamController<LxTransition<State, Action>>.broadcast(sync: true);

  /// Optional debug label used in [LxStateChange] audit records.
  final String? debugLabel;

  /// Optional owning [LxDisposable] forwarded to observer notifications.
  final LxDisposable? owner;

  bool _disposed = false;

  /// Pending dispatches queued while a transition is being emitted.
  ///
  /// A listener or `onTransition` hook may call [dispatch] again (for example
  /// a middleware that reacts to a login action by dispatching a fetch). The
  /// reentrant call is queued instead of recursing so every transition is
  /// emitted in FIFO order and each `currentState` is the state the previous
  /// transition actually committed. Callers of the outer dispatch still receive
  /// the state produced by their own action, not the queued one.
  final ListQueue<Action> _pendingActions = ListQueue<Action>();
  bool _isDispatching = false;

  /// Broadcast stream of all transitions produced by [dispatch].
  Stream<LxTransition<State, Action>> get stream =>
      _transitionController.stream;

  /// Whether [dispose] has been called.
  @override
  bool get isDisposed => _disposed;

  /// Current state snapshot (not tracked by reactive readers).
  ///
  /// Uses `peek()` instead of `.value` so callers reading the snapshot never
  /// register a dependency on the state signal.
  State get value => _state.peek();

  /// Readable reactive view of the current state.
  LxReadable<State> get state => _state;

  /// Reads the current state reactively from widgets and computed signals.
  State read() => _state.value;

  /// Registers a middleware executed before the reducer; returns a disposer
  /// that unregisters it again.
  void Function() addMiddleware(LxMiddleware<State, Action> middleware) {
    _middleware.add(middleware);
    return () => _middleware.remove(middleware);
  }

  /// Dispatches [action] synchronously through middleware and the reducer.
  ///
  /// Emits a new [LxTransition] on [stream], updates [state] when the reducer
  /// produced a distinct value, and returns the resulting state.
  State dispatch(Action action) {
    if (_disposed) {
      throw StateError('Cannot dispatch to a disposed LxBloc($debugLabel).');
    }
    return lxTrace(
      'LxBloc.dispatch',
      () => _dispatchBody(action),
      args: <String, Object?>{
        'bloc': debugLabel ?? 'LxBloc',
        'action': action.runtimeType.toString(),
      },
    );
  }

  State _dispatchBody(Action action) {
    // Reentrant dispatch: a middleware, `onTransition` hook or synchronous
    // stream listener called `dispatch` while this transition is still being
    // emitted. Queue it and let the outer loop drain it in FIFO order, so
    // `currentState` of every transition is the state actually committed by
    // the previous one. The queued action's result is not returned to the
    // reentrant caller (its caller is a listener, not the original caller).
    if (_isDispatching) {
      _pendingActions.addLast(action);
      return _state.peek();
    }
    _isDispatching = true;
    try {
      final result = _reduceAndEmit(action);
      // Drain nested dispatches after the outer transition has been emitted.
      // Each queued action re-enters `_reduceAndEmit` and may queue more.
      while (_pendingActions.isNotEmpty && !_disposed) {
        _reduceAndEmit(_pendingActions.removeFirst());
      }
      return result;
    } finally {
      _isDispatching = false;
      if (_disposed) {
        _pendingActions.clear();
      }
    }
  }

  State _reduceAndEmit(Action action) {
    final current = _state.peek();
    final next = _reduceWithMiddleware(_middleware)(current, action);
    final transition = LxTransition<State, Action>(
      currentState: current,
      action: action,
      state: next,
    );
    // Commit the state **before** invoking either `_onTransition` or the
    // synchronous broadcast stream, so every observer reading `bloc.value` or
    // `bloc.read()` observes `next`, not the previous state. Errors thrown by
    // `_onTransition` are isolated to `LxStateEngine.reportError` so they
    // never abort the dispatch or drop stream notifications.
    _state.value = next;
    final transitionCallback = _onTransition;
    if (transitionCallback != null) {
      try {
        transitionCallback(transition);
      } on Object catch (error, stackTrace) {
        LxStateEngine.reportError(
          'LxBloc.onTransition(${debugLabel ?? 'LxBloc'})',
          error,
          stackTrace,
        );
      }
    }
    if (!_transitionController.isClosed) {
      _transitionController.add(transition);
    }
    return next;
  }

  /// Dispatches [action] respecting [mode]; async modes return immediately.
  void dispatchDeferred(
    Action action, {
    LxDispatchMode mode = LxDispatchMode.microtask,
  }) {
    switch (mode) {
      case LxDispatchMode.sync:
        dispatch(action);
      case LxDispatchMode.microtask:
        scheduleMicrotask(() {
          if (!_disposed) {
            dispatch(action);
          }
        });
      case LxDispatchMode.eventLoop:
        scheduleMicrotask(() {
          Timer.run(() {
            if (!_disposed) {
              dispatch(action);
            }
          });
        });
    }
  }

  /// Dispatches [action] and reports errors through [LxStateEngine.observer]
  /// instead of rethrowing them to the caller.
  State? tryDispatch(Action action) {
    try {
      return dispatch(action);
    } on Object catch (error, stackTrace) {
      LxStateEngine.notifyError(
        owner,
        error,
        stackTrace,
        label: debugLabel ?? 'LxBloc',
      );
      return null;
    }
  }

  LxReducer<State, Action> _reduceWithMiddleware(
    List<LxMiddleware<State, Action>> middleware,
  ) {
    // Fold middleware from the last registered inward so the first entry in
    // the list runs outermost around the base reducer.
    var next = _reducer;
    for (final entry in middleware.reversed) {
      final downstream = next;
      next = (state, action) => entry(state, action, downstream);
    }
    return next;
  }

  /// Releases the state signal and closes the transition stream.
  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _state.dispose();
    unawaited(_transitionController.close());
  }
}

/// Mixin adding BLoC-style reducers and actions to an [LxStore].
///
/// Subclasses provide [initialState] and [reduce]; [middlewares] and
/// [didTransition] are optional hooks. The underlying `LxBloc` is created on
/// first access and disposed with the owning store, so no manual lifecycle
/// wiring is required.
mixin LxBlocMixin<State, Action> on LxStore {
  LxBloc<State, Action>? _bloc;

  /// Initial state used when [bloc] lazily creates its [LxBloc].
  @protected
  State initialState();

  /// Pure reducer transforming [state] in response to [action].
  @protected
  State reduce(State state, Action action);

  /// Optional middleware list executed around [reduce].
  @protected
  List<LxMiddleware<State, Action>> get middlewares => const [];

  /// Optional hook called for every emitted transition.
  @protected
  void didTransition(LxTransition<State, Action> transition) {}

  /// Lazily created reducer-driven store bound to this store's lifecycle.
  @protected
  LxBloc<State, Action> get bloc => _bloc ??= autoDispose(
    LxBloc<State, Action>(
      initialState: initialState(),
      reducer: reduce,
      middleware: middlewares,
      onTransition: didTransition,
      debugLabel: runtimeType.toString(),
      owner: this,
    ),
  );

  /// Reactive read-only handle to the current state of [bloc].
  LxReadable<State> get state => bloc.state;

  /// Current state snapshot without reactive tracking.
  State get value => bloc.value;

  /// Dispatches [action] through the [bloc] reducer pipeline.
  State dispatch(Action action) => bloc.dispatch(action);

  /// Stream of state transitions emitted by [bloc].
  Stream<LxTransition<State, Action>> get transitions => bloc.stream;
}

/// Convenience host mixin adding built-in loading/data/error getters to an
/// [LxStore] backed by an [LxAsyncSignal].
mixin LxAsyncStoreMixin<T> on LxStore {
  /// The async signal managed by this store.
  @protected
  LxAsyncSignal<T> get asyncStateProvider;

  /// Reactive handle tracking the current async lifecycle.
  LxAsyncSignal<T> get asyncState => asyncStateProvider;

  /// Whether the resource is currently loading.
  bool get isLoading => asyncStateProvider.peek().isLoading;

  /// Whether the resource resolved successfully.
  bool get hasData => asyncStateProvider.peek().hasData;

  /// Whether the resource is in an error state.
  bool get hasError => asyncStateProvider.peek().hasError;

  /// Latest data value, if present.
  T? get data => asyncStateProvider.peek().valueOrNull;

  /// Latest error, if any.
  Object? get error => switch (asyncStateProvider.peek()) {
    LxAsyncError<T>(:final error) => error,
    _ => null,
  };
}

/// Reactive family of parameterized signals created on demand.
///
/// Mirrors Riverpod families / GetX tags: request a signal per key with
/// `family[key]`, and dispose the family once all keys are no longer needed.
class LxSignalFamily<K, T> implements LxDisposable {
  /// Creates a family using [factory] to build a signal per requested key.
  LxSignalFamily(this.factory, {this.debugLabel});

  /// Factory invoked the first time a key is requested.
  final LxSignal<T> Function(K key) factory;

  /// Optional debug label forwarded to logging and observer records.
  final String? debugLabel;

  final Map<K, LxSignal<T>> _signals = <K, LxSignal<T>>{};
  bool _disposed = false;

  /// Whether [dispose] was called.
  @override
  bool get isDisposed => _disposed;

  /// Number of live signals owned by this family.
  int get length => _signals.length;

  /// Returns the signal associated with [key], creating it if needed.
  LxSignal<T> operator [](K key) {
    if (_disposed) {
      throw StateError('Cannot access a disposed LxSignalFamily($debugLabel).');
    }
    return _signals.putIfAbsent(key, () => factory(key));
  }

  /// Returns the signal for [key] if it has already been created.
  LxSignal<T>? peek(K key) => _signals[key];

  /// Whether a signal exists for [key].
  bool contains(K key) => _signals.containsKey(key);

  /// Disposes and removes the signal associated with [key].
  void remove(K key) {
    _signals.remove(key)?.dispose();
  }

  /// Disposes every signal and clears the family.
  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final signal in _signals.values) {
      signal.dispose();
    }
    _signals.clear();
  }
}
