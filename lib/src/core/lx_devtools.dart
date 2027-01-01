import 'dart:collection';
import 'dart:convert';

import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_observer.dart';

/// Kind of event captured by [LxDevTools].
enum LxDevToolsEventKind {
  /// A store was created (`LxStateObserver.onCreate`).
  create,

  /// A signal or computed changed value.
  change,

  /// A reactive error was reported.
  error,

  /// A store was disposed.
  dispose,
}

/// One captured devtools event.
class LxDevToolsEvent {
  /// Creates an event record.
  const LxDevToolsEvent({
    required this.kind,
    required this.sequence,
    required this.timestamp,
    this.label,
    this.ownerType,
    this.previousValue,
    this.nextValue,
    this.error,
  });

  /// Category of this event.
  final LxDevToolsEventKind kind;

  /// Monotonic capture index, starting at 0.
  final int sequence;

  /// Wall-clock time the event was captured.
  final DateTime timestamp;

  /// Debug label of the signal/store involved, when known.
  final String? label;

  /// Runtime type of the owner (signal, store, or observer event source).
  final Type? ownerType;

  /// Previous value for [LxDevToolsEventKind.change] events.
  final Object? previousValue;

  /// Next value for [LxDevToolsEventKind.change] events.
  final Object? nextValue;

  /// Error object for [LxDevToolsEventKind.error] events.
  final Object? error;

  /// Serializes this event into a JSON-compatible map (safe for
  /// `logixa_logger` context payloads).
  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'sequence': sequence,
    'timestamp': timestamp.toIso8601String(),
    if (label != null) 'label': label,
    if (ownerType != null) 'owner': ownerType.toString(),
    if (previousValue != null) 'previous': '$previousValue',
    if (nextValue != null) 'next': '$nextValue',
    if (error != null) 'error': '$error',
  };

  @override
  String toString() =>
      'LxDevToolsEvent(${kind.name}#$sequence'
      '${label == null ? '' : ' $label'}'
      '${nextValue == null ? '' : ' -> $nextValue'})';
}

/// Development-time observer that records reactive activity into a bounded
/// ring buffer for inspection in tests, a debug screen, or structured logs.
///
/// Install it with [install], which chains to any previously installed
/// observer so existing telemetry keeps working. Events are capped at
/// [capacity] (oldest dropped first) to bound memory in long-running apps.
///
/// ```dart
/// final devtools = LxDevTools(capacity: 200)..install();
/// counter.value = 1;
/// expect(devtools.events.single.kind, LxDevToolsEventKind.change);
/// devtools.uninstall();
/// ```
class LxDevTools implements LxDisposable {
  /// Creates a recorder holding at most [capacity] most-recent events.
  LxDevTools({this.capacity = 500}) : assert(capacity > 0, 'capacity > 0');

  /// Maximum number of events retained. Older events are evicted first.
  final int capacity;

  final ListQueue<LxDevToolsEvent> _events = ListQueue<LxDevToolsEvent>();
  LxStateObserver? _previous;
  bool _installed = false;
  bool _disposed = false;
  int _sequence = 0;

  /// Whether this recorder is currently installed as [LxStateEngine.observer].
  bool get isInstalled => _installed;

  /// Whether [dispose] has been called.
  @override
  bool get isDisposed => _disposed;

  /// Captured events, oldest first (unmodifiable view).
  List<LxDevToolsEvent> get events =>
      List<LxDevToolsEvent>.unmodifiable(_events);

  /// Number of captured events.
  int get length => _events.length;

  /// Whether no event has been captured.
  bool get isEmpty => _events.isEmpty;

  /// Returns captured events of [kind], oldest first.
  List<LxDevToolsEvent> eventsOf(LxDevToolsEventKind kind) =>
      List<LxDevToolsEvent>.unmodifiable(
        _events.where((event) => event.kind == kind),
      );

  /// Installs this recorder as [LxStateEngine.observer], chaining to the
  /// observer that was installed before it. Idempotent.
  void install() {
    if (_installed || _disposed) {
      return;
    }
    _previous = LxStateEngine.observer;
    LxStateEngine.observer = _LxDevToolsObserver(this);
    _installed = true;
  }

  /// Restores the observer that was active before [install]. Idempotent.
  void uninstall() {
    if (!_installed) {
      return;
    }
    // Only restore when nobody replaced us in the meantime.
    if (LxStateEngine.observer is _LxDevToolsObserver &&
        (LxStateEngine.observer! as _LxDevToolsObserver)._owner == this) {
      LxStateEngine.observer = _previous;
    }
    _previous = null;
    _installed = false;
  }

  /// Drops every captured event without uninstalling.
  void clear() => _events.clear();

  /// Exports captured events as a pretty-printed JSON array.
  String exportJson({bool pretty = false}) {
    final payload = _events.map((event) => event.toJson()).toList();
    return pretty
        ? const JsonEncoder.withIndent('  ').convert(payload)
        : jsonEncode(payload);
  }

  /// Uninstalls and stops recording. Idempotent.
  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    uninstall();
    _disposed = true;
    _events.clear();
  }

  void _record(LxDevToolsEvent event) {
    if (_disposed) {
      return;
    }
    _events.addLast(event);
    while (_events.length > capacity) {
      _events.removeFirst();
    }
  }

  LxDevToolsEvent _next({
    required LxDevToolsEventKind kind,
    String? label,
    Type? ownerType,
    Object? previousValue,
    Object? nextValue,
    Object? error,
  }) => LxDevToolsEvent(
    kind: kind,
    sequence: _sequence++,
    timestamp: DateTime.now().toUtc(),
    label: label,
    ownerType: ownerType,
    previousValue: previousValue,
    nextValue: nextValue,
    error: error,
  );
}

/// Observer bridge that funnels lifecycle callbacks into one [LxDevTools].
class _LxDevToolsObserver extends LxStateObserver {
  const _LxDevToolsObserver(this._owner);

  final LxDevTools _owner;

  @override
  void onCreate(LxDisposable store) {
    _owner._record(
      _owner._next(
        kind: LxDevToolsEventKind.create,
        ownerType: store.runtimeType,
      ),
    );
    _owner._previous?.onCreate(store);
  }

  @override
  void onChange(LxStateChange<Object?> change) {
    _owner._record(
      _owner._next(
        kind: LxDevToolsEventKind.change,
        label: change.label,
        ownerType: change.ownerType,
        previousValue: change.previousValue,
        nextValue: change.nextValue,
      ),
    );
    _owner._previous?.onChange(change);
  }

  @override
  void onError(
    LxDisposable? owner,
    Object error,
    StackTrace stackTrace, {
    String? label,
  }) {
    _owner._record(
      _owner._next(
        kind: LxDevToolsEventKind.error,
        label: label,
        ownerType: owner?.runtimeType,
        error: error,
      ),
    );
    _owner._previous?.onError(owner, error, stackTrace, label: label);
  }

  @override
  void onDispose(LxDisposable store) {
    _owner._record(
      _owner._next(
        kind: LxDevToolsEventKind.dispose,
        ownerType: store.runtimeType,
      ),
    );
    _owner._previous?.onDispose(store);
  }
}
