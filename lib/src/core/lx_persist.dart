import 'dart:async';
import 'dart:convert';

import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_observer.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';

/// Signature for encoding a signal value into a JSON-compatible object.
typedef LxEncode<T> = Object? Function(T value);

/// Signature for decoding a stored JSON-compatible object back into `T`.
typedef LxDecode<T> = T Function(Object? raw);

/// Pluggable key/value storage backend used by [LxPersist].
///
/// The contract is deliberately tiny so any storage can be adapted in a few
/// lines: `shared_preferences`, `hive`, `sqflite`, a file, or an in-memory map
/// in tests. Implementations must be safe to call after the persist owner has
/// been disposed.
abstract interface class LxPersistStore {
  /// Reads the raw JSON string stored under [key], or `null` when absent.
  Future<String?> read(String key);

  /// Writes [value] (a JSON string) under [key].
  Future<void> write(String key, String value);

  /// Removes the entry stored under [key]. Optional for backends.
  Future<void> delete(String key);
}

/// In-memory [LxPersistStore] useful for tests, previews and ephemeral state.
class LxMemoryPersistStore implements LxPersistStore {
  /// Creates an empty store, optionally pre-seeded with [entries].
  LxMemoryPersistStore([Map<String, String>? entries])
    : _entries = <String, String>{...?entries};

  final Map<String, String> _entries;

  /// Snapshot of the stored entries (read-only copy).
  Map<String, String> get snapshot =>
      Map<String, String>.unmodifiable(_entries);

  @override
  Future<String?> read(String key) async => _entries[key];

  @override
  Future<void> write(String key, String value) async {
    _entries[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _entries.remove(key);
  }
}

/// Persists one or more reactive signals to an [LxPersistStore] with
/// debounced, serialized, fail-safe writes.
///
/// ```dart
/// final persist = LxPersist(store: SharedPrefsPersistStore(prefs))
///   ..bind('theme', themeMode, encode: (m) => m.name, decode: (raw) => ...)
///   ..bind('token', authToken);
/// await persist.restore();
/// ```
///
/// Guarantees:
/// - **Restore before attach:** [restore] reads every bound key and writes
///   the decoded value into its signal *without* triggering a save, so the
///   persisted value is not echoed back to storage.
/// - **Debounced writes:** rapid mutations are coalesced into one write per
///   [debounce] window; [flush] forces an immediate write.
/// - **Serialized per key:** at most one write per key is in flight; a newer
///   value supersedes an older pending one, so an older write can never
///   overwrite a newer one.
/// - **Failure isolation:** storage errors never escape into the reactive
///   pipeline. They are reported through [onError] and
///   [LxStateEngine.reportError].
/// - **Disposal:** [dispose] detaches all listeners and cancels pending
///   timers. An in-flight write still completes (it is fire-and-forget).
class LxPersist implements LxDisposable {
  /// Creates a persistence coordinator bound to [store].
  LxPersist({
    required this.store,
    this.debounce = const Duration(milliseconds: 300),
    this.namespace = 'logixa_state',
    this.onError,
  });

  /// Storage backend receiving all reads and writes.
  final LxPersistStore store;

  /// Window used to coalesce rapid signal mutations into one write.
  final Duration debounce;

  /// Prefix applied to every key: `<namespace>.<key>`.
  final String namespace;

  /// Called whenever a read, decode, or write fails. The failure is also
  /// reported to `LxStateEngine.reportError`.
  final void Function(String key, Object error, StackTrace stackTrace)? onError;

  final List<_LxPersistBinding<Object?>> _bindings =
      <_LxPersistBinding<Object?>>[];
  final Map<String, _LxPersistWriter> _writers = <String, _LxPersistWriter>{};
  bool _disposed = false;

  /// Whether [dispose] has been called.
  @override
  bool get isDisposed => _disposed;

  /// Keys currently bound to this coordinator, without the namespace prefix.
  Iterable<String> get keys => _bindings.map((b) => b.key);

  /// Binds [signal] to storage key [key] using [encode] / [decode].
  ///
  /// When [encode] and [decode] are omitted the value is stored with
  /// [jsonEncode] / [jsonDecode], which works for `null`, `bool`, `num`,
  /// `String`, `List` and `Map` values. Call [restore] after all bindings are
  /// registered to apply persisted values.
  void bind<T>(
    String key,
    LxWritable<T> signal, {
    LxEncode<T>? encode,
    LxDecode<T>? decode,
  }) {
    if (_disposed) {
      return;
    }
    Object? erasedEncode(Object? value) =>
        encode != null ? encode(value as T) : value;
    Object? erasedDecode(Object? raw) =>
        decode != null ? decode(raw) as Object? : raw;
    final binding = _LxPersistBinding<Object?>(
      key: key,
      signal: _ErasedWritable<T>(signal),
      encode: erasedEncode,
      decode: erasedDecode,
    );
    _bindings.add(binding);
    _writers.putIfAbsent(key, () => _LxPersistWriter(key));
    binding.attach(() => _scheduleSave(binding));
  }

  /// Removes the binding for [key] and cancels any pending write for it.
  void unbind(String key) {
    _bindings.removeWhere((binding) {
      if (binding.key != key) {
        return false;
      }
      binding.detach();
      return true;
    });
    _writers.remove(key)?.close();
  }

  /// Restores every bound key from storage.
  ///
  /// Missing keys are skipped. A value that fails to decode is reported
  /// through [onError] and the signal keeps its current value; other keys are
  /// still restored. Returns the number of values successfully applied.
  Future<int> restore() async {
    if (_disposed) {
      return 0;
    }
    var restored = 0;
    for (final binding in List<_LxPersistBinding<Object?>>.of(_bindings)) {
      final storageKey = _storageKey(binding.key);
      final String? raw;
      try {
        raw = await store.read(storageKey);
      } on Object catch (error, stackTrace) {
        _report(binding.key, error, stackTrace);
        continue;
      }
      if (raw == null || _disposed) {
        continue;
      }
      try {
        final decoded = binding.decode(jsonDecode(raw));
        // Apply without triggering a write-back loop.
        binding.suppressSave(() => binding.signal.value = decoded);
        restored++;
      } on Object catch (error, stackTrace) {
        _report(binding.key, error, stackTrace);
      }
    }
    return restored;
  }

  /// Writes every bound key immediately, bypassing the debounce window.
  ///
  /// The write is queued on the same per-key writer as debounced writes, so a
  /// flush can never overtake an in-flight write and the final stored value
  /// always reflects the latest signal value. Returns `true` when every write
  /// succeeded.
  Future<bool> flush() async {
    if (_disposed) {
      return true;
    }
    var ok = true;
    for (final binding in List<_LxPersistBinding<Object?>>.of(_bindings)) {
      final writer = _writers[binding.key];
      if (writer == null) {
        continue;
      }
      writer.cancel();
      final String payload;
      try {
        payload = jsonEncode(binding.encode(binding.signal.peek()));
      } on Object catch (error, stackTrace) {
        _report(binding.key, error, stackTrace);
        ok = false;
        continue;
      }
      final saved = await _writeNow(binding.key, payload);
      ok = ok && saved;
    }
    return ok;
  }

  /// Detaches all listeners, cancels pending timers, and drops the bindings.
  ///
  /// Call [flush] before [dispose] when a pending debounced write must not be
  /// lost.
  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final binding in _bindings) {
      binding.detach();
    }
    _bindings.clear();
    for (final writer in _writers.values) {
      writer.close();
    }
    _writers.clear();
  }

  void _scheduleSave(_LxPersistBinding<Object?> binding) {
    if (_disposed) {
      return;
    }
    final writer = _writers[binding.key];
    if (writer == null) {
      return;
    }
    // Encode eagerly so a broken encoder is reported on the mutation that
    // caused it, and so the debounce timer only carries a ready payload.
    final String payload;
    try {
      payload = jsonEncode(binding.encode(binding.signal.peek()));
    } on Object catch (error, stackTrace) {
      _report(binding.key, error, stackTrace);
      return;
    }
    writer.schedule(
      debounce,
      () => _writePayload(binding.key, payload),
    );
  }

  /// The raw write task handed to the writer queue.
  ///
  /// It performs only `store.write` — it must never await another enqueue on
  /// the same writer, because the pump that runs it is the only thing that
  /// could start that second task (a self-deadlock). Failures are reported
  /// here and turned into a `false` result so the queue keeps draining and
  /// no error escapes the fire-and-forget timer path.
  Future<bool> _writePayload(String key, String payload) async {
    try {
      await store.write(_storageKey(key), payload);
      return true;
    } on Object catch (error, stackTrace) {
      _report(key, error, stackTrace);
      return false;
    }
  }

  /// Queues one raw write on the per-key writer and awaits its outcome.
  Future<bool> _writeNow(String key, String payload) async {
    final writer = _writers[key];
    if (writer == null) {
      return false;
    }
    try {
      return await writer.enqueue<bool>(() => _writePayload(key, payload));
    } on Object catch (error, stackTrace) {
      // The writer was closed (disposed/unbound) before the task ran.
      _report(key, error, stackTrace);
      return false;
    }
  }

  String _storageKey(String key) => '$namespace.$key';

  void _report(String key, Object error, StackTrace stackTrace) {
    final handler = onError;
    if (handler != null) {
      try {
        handler(key, error, stackTrace);
      } on Object {
        // A faulty error handler must never break persistence.
      }
    }
    LxStateEngine.reportError('LxPersist($key)', error, stackTrace);
  }
}

/// One signal <-> storage key binding.
class _LxPersistBinding<T> {
  _LxPersistBinding({
    required this.key,
    required this.signal,
    required this.encode,
    required this.decode,
  });

  final String key;
  final LxWritable<T> signal;
  final LxEncode<T> encode;
  final LxDecode<T> decode;
  LxVoidCallback? _listener;
  bool _suppress = false;

  void attach(LxVoidCallback onChanged) {
    void listener() {
      if (_suppress) {
        return;
      }
      onChanged();
    }

    _listener = listener;
    signal.addListener(listener);
  }

  void suppressSave(void Function() action) {
    _suppress = true;
    try {
      action();
    } finally {
      _suppress = false;
    }
  }

  void detach() {
    final listener = _listener;
    if (listener != null) {
      signal.removeListener(listener);
      _listener = null;
    }
  }
}

/// Debounce + serialization helper for one storage key.
///
/// A single pump drains a FIFO of pending writes one at a time, so at most
/// one write per key is ever in flight and the newest value is always written
/// last. Debouncing cancels the pending timer and replaces the queued action.
///
/// Invariant: queued actions must be self-contained. An action that awaits
/// another enqueue on the same writer would wait on a task that only the
/// pump (currently awaiting that action) can start.
class _LxPersistWriter {
  _LxPersistWriter(this.key);

  final String key;
  Timer? _timer;
  final List<_LxPersistTask<Object?>> _queue = <_LxPersistTask<Object?>>[];
  bool _pumping = false;
  bool _closed = false;

  /// Starts (or restarts) the debounce window. When it elapses [action] is
  /// enqueued on this writer's FIFO.
  ///
  /// [action] must be self-contained: it must not await another enqueue on
  /// this same writer (the pump is the only thing that could start it).
  void schedule(Duration window, Future<void> Function() action) {
    if (_closed) {
      return;
    }
    _timer?.cancel();
    _timer = Timer(window, () {
      _timer = null;
      if (_closed) {
        return;
      }
      unawaited(enqueue<void>(action));
    });
  }

  /// Enqueues [action]; returns a future that completes with its result or
  /// error. The queue itself never breaks: a failing action does not stop the
  /// following ones.
  Future<T> enqueue<T>(Future<T> Function() action) {
    if (_closed) {
      return Future<T>.error(StateError('Writer $key disposed'));
    }
    final task = _LxPersistTask<T>(action);
    _queue.add(task);
    if (!_pumping) {
      _pumping = true;
      unawaited(_pump());
    }
    return task.future;
  }

  Future<void> _pump() async {
    try {
      while (_queue.isNotEmpty) {
        final task = _queue.removeAt(0);
        await task.run();
      }
    } finally {
      _pumping = false;
    }
  }

  /// Cancels the pending debounce timer without closing the writer.
  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  /// Cancels the pending timer and rejects any future enqueued write.
  void close() {
    _closed = true;
    cancel();
  }
}

/// One unit of work in a [_LxPersistWriter] queue.
class _LxPersistTask<T> {
  _LxPersistTask(this._action);

  final Future<T> Function() _action;
  final Completer<T> _completer = Completer<T>();

  Future<T> get future => _completer.future;

  /// Runs the action and settles [future] with its result or error.
  Future<void> run() async {
    try {
      final result = await _action();
      if (!_completer.isCompleted) {
        _completer.complete(result);
      }
    } on Object catch (error, stackTrace) {
      if (!_completer.isCompleted) {
        _completer.completeError(error, stackTrace);
      }
    }
  }
}

/// Type-erases a typed [LxWritable] so bindings can be stored uniformly.
class _ErasedWritable<T> implements LxWritable<Object?> {
  _ErasedWritable(this._inner);

  final LxWritable<T> _inner;

  @override
  String? get debugLabel => _inner.debugLabel;

  @override
  Object? get value => _inner.value;

  @override
  Object? peek() => _inner.peek();

  @override
  set value(Object? nextValue) => _inner.value = nextValue as T;

  @override
  void update(Object? Function(Object? current) updater) {
    _inner.update((current) => updater(current) as T);
  }

  @override
  void addListener(LxVoidCallback listener) => _inner.addListener(listener);

  @override
  void removeListener(LxVoidCallback listener) =>
      _inner.removeListener(listener);
}
