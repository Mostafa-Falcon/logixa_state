part of 'lx_reactive.dart';

/// Groups multiple reactive updates into a single atomic notification pass.
abstract final class LxBatch {
  /// Executes [action] and flushes listener notifications once the outermost
  /// batch finishes.
  static T run<T>(T Function() action) => _BatchController.run(action);
}

abstract final class _BatchController {
  static int _depth = 0;
  static final Set<LxVoidCallback> _pendingNotifications = <LxVoidCallback>{};

  static bool get isBatching => _depth > 0;

  static void enqueue(LxVoidCallback callback) {
    _pendingNotifications.add(callback);
  }

  static T run<T>(T Function() action) {
    _depth++;
    try {
      return action();
    } finally {
      _depth--;
      if (_depth == 0) {
        _flush();
      }
    }
  }

  static void _flush() {
    while (_pendingNotifications.isNotEmpty) {
      final callbacks = List<LxVoidCallback>.of(_pendingNotifications);
      _pendingNotifications.clear();
      for (final callback in callbacks) {
        callback();
      }
    }
  }
}
