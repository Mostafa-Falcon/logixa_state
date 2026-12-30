import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:meta/meta.dart';

/// Structured record describing a state transition inside an `LxSignal` or
/// `LxComputed`.
@immutable
class LxStateChange<T> {
  /// Creates an [LxStateChange] transition descriptor.
  const LxStateChange({
    required this.label,
    required this.previousValue,
    required this.nextValue,
    required this.ownerType,
    required this.timestamp,
  });

  /// Debug label of the changed signal.
  final String label;

  /// Previous state value before mutation.
  final T previousValue;

  /// New state value after mutation.
  final T nextValue;

  /// Type of the owning store or signal.
  final Type ownerType;

  /// UTC timestamp of the mutation.
  final DateTime timestamp;

  /// Serializes this transition into a structured map compatible with
  /// `logixa_logger` context payloads.
  Map<String, Object?> toStructuredMap() => <String, Object?>{
    'label': label,
    'owner': ownerType.toString(),
    'previous': previousValue?.toString(),
    'next': nextValue?.toString(),
    'timestamp': timestamp.toIso8601String(),
  };
}

/// Global observer contract inspired by `BlocObserver` for centralized audit
/// logging, analytics, and error reporting.
abstract class LxStateObserver {
  /// Const constructor for subclasses.
  const LxStateObserver();

  /// Called when an [LxStore] initializes.
  void onCreate(LxDisposable store) {}

  /// Called whenever an observed signal or computed value changes.
  void onChange(LxStateChange<Object?> change) {}

  /// Called when a computed evaluator or async signal throws.
  void onError(
    LxDisposable? owner,
    Object error,
    StackTrace stackTrace, {
    String? label,
  }) {}

  /// Called when an [LxStore] is disposed.
  void onDispose(LxDisposable store) {}
}

/// Callback signature used by [LxCallbackStateObserver].
typedef LxStateAuditSink =
    void Function(
      String event,
      Map<String, Object?> context, {
      Object? error,
      StackTrace? stackTrace,
    });

/// Adapter that emits every [LxStateObserver] lifecycle event to a structured
/// logging sink such as `logixa_logger`.
class LxCallbackStateObserver extends LxStateObserver {
  /// Creates an observer forwarding state lifecycle records to [sink].
  const LxCallbackStateObserver(
    this.sink, {
    this.logChanges = true,
  });

  /// Destination callback invoked with structured event names and context maps.
  final LxStateAuditSink sink;

  /// Whether individual signal changes should be forwarded alongside lifecycle
  /// and error events.
  final bool logChanges;

  @override
  void onCreate(LxDisposable store) {
    sink(
      'state.create',
      <String, Object?>{'store': store.runtimeType.toString()},
    );
  }

  @override
  void onChange(LxStateChange<Object?> change) {
    if (!logChanges) {
      return;
    }
    sink('state.change', change.toStructuredMap());
  }

  @override
  void onError(
    LxDisposable? owner,
    Object error,
    StackTrace stackTrace, {
    String? label,
  }) {
    sink(
      'state.error',
      <String, Object?>{
        'owner': owner?.runtimeType.toString() ?? 'unscoped',
        'label': ?label,
      },
      error: error,
      stackTrace: stackTrace,
    );
  }

  @override
  void onDispose(LxDisposable store) {
    sink(
      'state.dispose',
      <String, Object?>{'store': store.runtimeType.toString()},
    );
  }
}

/// Global configuration point for `logixa_state` observability.
abstract final class LxStateEngine {
  /// Optional active [LxStateObserver] receiving all state lifecycle events.
  static LxStateObserver? observer;

  /// Called when the active [observer] throws.
  ///
  /// Observer failures are isolated from state updates: a bug in telemetry,
  /// logging or analytics must never stop a signal from notifying its
  /// listeners. The failure is reported here instead of propagating into the
  /// reactive pipeline.
  static void Function(
    String event,
    Object error,
    StackTrace stackTrace,
  )?
  onObserverError;

  /// Called when a reactive listener, batch callback, computed evaluator, or
  /// teardown callback throws.
  ///
  /// Listener failures are isolated: one faulty subscriber never prevents the
  /// remaining subscribers, batch callbacks, or disposal steps from running.
  /// The failure is reported here instead of propagating into the reactive
  /// pipeline.
  static void Function(
    String event,
    Object error,
    StackTrace stackTrace,
  )?
  onListenerError;

  /// Central error-reporting hook used by every isolation point.
  ///
  /// Forwarded to [onListenerError] when set, otherwise to [onObserverError]
  /// so existing telemetry configured for observer failures also captures
  /// listener failures. Never throws.
  static void reportError(String event, Object error, StackTrace stackTrace) {
    final listenerHook = onListenerError;
    if (listenerHook != null) {
      try {
        listenerHook(event, error, stackTrace);
      } on Object {
        // A faulty error hook must never break the isolation guarantee.
      }
      return;
    }
    final observerHook = onObserverError;
    if (observerHook != null) {
      try {
        observerHook(event, error, stackTrace);
      } on Object {
        // A faulty error hook must never break the isolation guarantee.
      }
    }
  }

  /// Runs [body] with observer isolation.
  ///
  /// Any error thrown by the observer is swallowed and forwarded to
  /// [reportError], so the state transition that triggered the notification
  /// always completes.
  static void _isolate(String event, void Function() body) {
    try {
      body();
    } on Object catch (error, stackTrace) {
      reportError(event, error, stackTrace);
    }
  }

  /// Emits [LxStateObserver.onCreate] safely without letting observer bugs
  /// break app flow.
  static void notifyCreate(LxDisposable store) {
    final current = observer;
    if (current == null) {
      return;
    }
    _isolate('create', () => current.onCreate(store));
  }

  /// Emits [LxStateObserver.onChange] safely.
  static void notifyChange(LxStateChange<Object?> change) {
    final current = observer;
    if (current == null) {
      return;
    }
    _isolate('change', () => current.onChange(change));
  }

  /// Emits [LxStateObserver.onError] safely.
  static void notifyError(
    LxDisposable? owner,
    Object error,
    StackTrace stackTrace, {
    String? label,
  }) {
    final current = observer;
    if (current == null) {
      return;
    }
    _isolate(
      'error',
      () => current.onError(owner, error, stackTrace, label: label),
    );
  }

  /// Emits [LxStateObserver.onDispose] safely.
  static void notifyDispose(LxDisposable store) {
    final current = observer;
    if (current == null) {
      return;
    }
    _isolate('dispose', () => current.onDispose(store));
  }
}
