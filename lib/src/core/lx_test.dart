import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_observer.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';

/// Captured notification record produced by [LxTest.record].
class LxNotification<T> {
  /// Creates a notification record for [source].
  const LxNotification(this.source, this.value, this.index);

  /// Reactive source that notified.
  final LxReadable<T> source;

  /// Value observed when the listener fired (`peek()`).
  final T value;

  /// Zero-based position of this notification in the recorded sequence.
  final int index;

  @override
  String toString() => 'LxNotification(#$index: $value)';
}

/// Recording handle returned by [LxTest.record].
class LxRecorder<T> implements LxDisposable {
  /// Creates a recorder attached to [source].
  LxRecorder(this.source) {
    source.addListener(_onNotify);
  }

  /// Reactive source being observed.
  final LxReadable<T> source;

  final List<LxNotification<T>> _notifications = <LxNotification<T>>[];
  bool _disposed = false;

  void _onNotify() {
    if (_disposed) {
      return;
    }
    _notifications.add(
      LxNotification<T>(source, source.peek(), _notifications.length),
    );
  }

  /// Whether [dispose] has been called.
  @override
  bool get isDisposed => _disposed;

  /// Every notification captured so far, in order.
  List<LxNotification<T>> get notifications =>
      List<LxNotification<T>>.unmodifiable(_notifications);

  /// Values observed at each notification, in order.
  List<T> get values =>
      List<T>.unmodifiable(_notifications.map((n) => n.value));

  /// Number of notifications captured so far.
  int get count => _notifications.length;

  /// Whether no notification was captured.
  bool get isEmpty => _notifications.isEmpty;

  /// Whether at least one notification was captured.
  bool get isNotEmpty => _notifications.isNotEmpty;

  /// Clears the captured notifications without detaching the listener.
  void clear() => _notifications.clear();

  /// Detaches from [source]. Idempotent.
  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    source.removeListener(_onNotify);
  }
}

/// Testing utilities for `logixa_state` — pure Dart, no test-runner package
/// dependency.
///
/// These helpers make it easy to assert reactive behaviour in any test
/// runner (package:test, package:flutter_test, or a custom harness):
///
/// ```dart
/// final counter = LxSignal<int>(0);
/// final log = LxTest.record(counter);
/// counter.value = 1;
/// expect(log.values, [1]);
/// log.dispose();
/// ```
abstract final class LxTest {
  /// Records every notification emitted by [source] until the returned
  /// recorder is disposed.
  static LxRecorder<T> record<T>(LxReadable<T> source) => LxRecorder<T>(source);

  /// Runs [action] and returns every `LxStateChange` reported to
  /// [LxStateEngine.observer] during it.
  ///
  /// The previously installed observer is restored before returning, even if
  /// [action] throws.
  static List<LxStateChange<Object?>> captureChanges(void Function() action) {
    final previous = LxStateEngine.observer;
    final changes = <LxStateChange<Object?>>[];
    LxStateEngine.observer = _LxCaptureObserver(changes, previous);
    try {
      action();
    } finally {
      LxStateEngine.observer = previous;
    }
    return changes;
  }

  /// Returns the values emitted by [source] while [action] runs.
  static List<T> valuesDuring<T>(LxReadable<T> source, void Function() action) {
    final recorder = record<T>(source);
    try {
      action();
      return recorder.values;
    } finally {
      recorder.dispose();
    }
  }

  /// Disposes every item in [disposables] in reverse order, ignoring items
  /// that are already disposed.
  static void disposeAll(Iterable<LxDisposable> disposables) {
    final list = List<LxDisposable>.of(disposables);
    for (final disposable in list.reversed) {
      if (!disposable.isDisposed) {
        disposable.dispose();
      }
    }
  }
}

class _LxCaptureObserver extends LxStateObserver {
  const _LxCaptureObserver(this.changes, this.previous);

  final List<LxStateChange<Object?>> changes;
  final LxStateObserver? previous;

  @override
  void onCreate(LxDisposable store) => previous?.onCreate(store);

  @override
  void onChange(LxStateChange<Object?> change) {
    changes.add(change);
    previous?.onChange(change);
  }

  @override
  void onError(
    LxDisposable? owner,
    Object error,
    StackTrace stackTrace, {
    String? label,
  }) => previous?.onError(owner, error, stackTrace, label: label);

  @override
  void onDispose(LxDisposable store) => previous?.onDispose(store);
}
