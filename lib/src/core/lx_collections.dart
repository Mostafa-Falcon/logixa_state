import 'package:logixa_state/src/core/lx_bloc.dart';
import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';
import 'package:meta/meta.dart';

/// Positional, index-driven list state container with immutable snapshots.
///
/// Every mutation publishes a fresh unmodifiable list so equality-free
/// observers (e.g. `LxWatch`) rebuild at most once per mutation.
class LxItems<Item> implements LxDisposable {
  /// Creates a list store seeded with [initialItems].
  LxItems({
    List<Item>? initialItems,
    this.debugLabel,
  }) : _signal = LxSignal<List<Item>>(
         List<Item>.unmodifiable(initialItems ?? const []),
         debugLabel: debugLabel ?? 'LxItems',
       );

  final LxSignal<List<Item>> _signal;

  /// Optional debug label used in observer records.
  final String? debugLabel;

  /// Whether [dispose] was called.
  @override
  bool get isDisposed => _signal.isDisposed;

  /// Reactive unmodifiable snapshot of current items.
  LxReadable<List<Item>> get items => _signal;

  /// Current item count.
  int get length => _signal.peek().length;

  /// Whether the list is empty.
  bool get isEmpty => _signal.peek().isEmpty;

  /// Whether the list has entries.
  bool get isNotEmpty => _signal.peek().isNotEmpty;

  /// Returns the item at [index].
  Item operator [](int index) => _signal.peek()[index];

  /// Replaces all items with an unmodifiable copy of [next].
  void replaceAll(Iterable<Item> next) {
    _signal.value = List<Item>.unmodifiable(next);
  }

  /// Appends [item] and emits a new snapshot.
  void add(Item item) {
    _signal.value = List<Item>.unmodifiable(<Item>[..._signal.peek(), item]);
  }

  /// Inserts [item] at [index], clamped to the valid range.
  void insert(int index, Item item) {
    final current = List<Item>.of(_signal.peek());
    current.insert(index.clamp(0, current.length), item);
    _signal.value = List<Item>.unmodifiable(current);
  }

  /// Removes the first occurrence of [item]; returns whether it existed.
  bool remove(Item item) {
    final current = List<Item>.of(_signal.peek());
    final removed = current.remove(item);
    if (removed) {
      _signal.value = List<Item>.unmodifiable(current);
    }
    return removed;
  }

  /// Removes the item at [index] when in range.
  void removeAt(int index) {
    final current = List<Item>.of(_signal.peek());
    if (index < 0 || index >= current.length) {
      return;
    }
    current.removeAt(index);
    _signal.value = List<Item>.unmodifiable(current);
  }

  /// Replaces the item at [index] when in range.
  void updateAt(int index, Item item) {
    final current = List<Item>.of(_signal.peek());
    if (index < 0 || index >= current.length) {
      return;
    }
    current[index] = item;
    _signal.value = List<Item>.unmodifiable(current);
  }

  /// Removes all items.
  void clear() {
    if (_signal.peek().isEmpty) {
      return;
    }
    _signal.value = <Item>[];
  }

  @override
  void dispose() => _signal.dispose();
}

/// Immutable typed undo/redo history controller driving an internal [LxBloc].
class LxHistory<State> implements LxDisposable {
  /// Creates a history store seeded with [initialState].
  factory LxHistory({
    required State initialState,
    int maxHistory = 100,
    String? debugLabel,
  }) {
    final history = LxHistory<State>._(maxHistory, debugLabel);
    history._bloc = LxBloc<State, LxHistoryAction<State>>(
      initialState: initialState,
      debugLabel: debugLabel ?? 'LxHistory',
      onTransition: history._recordTransition,
      reducer: (state, action) => switch (action) {
        LxHistoryCommit<State>(:final next) => next,
        LxHistoryUndo<State>(:final previous) => previous,
        LxHistoryRedo<State>(:final next) => next,
      },
    );
    return history;
  }

  LxHistory._(this.maxHistory, this.debugLabel)
    : assert(maxHistory > 0, 'maxHistory must be positive');

  late final LxBloc<State, LxHistoryAction<State>> _bloc;
  final List<_HistoryEntry<State>> _undoStack = <_HistoryEntry<State>>[];
  final List<_HistoryEntry<State>> _redoStack = <_HistoryEntry<State>>[];
  final List<LxTransition<State, LxHistoryAction<State>>> _transitions =
      <LxTransition<State, LxHistoryAction<State>>>[];

  void _recordTransition(
    LxTransition<State, LxHistoryAction<State>> transition,
  ) {
    _transitions.add(transition);
    if (_transitions.length > maxHistory) {
      _transitions.removeAt(0);
    }
  }

  /// Maximum number of undo steps retained.
  final int maxHistory;

  /// Optional debug label.
  final String? debugLabel;

  /// Whether the underlying reducer was disposed.
  @override
  bool get isDisposed => _bloc.isDisposed;

  /// Reactive current state.
  LxReadable<State> get state => _bloc.state;

  /// Current state snapshot.
  State get value => _bloc.value;

  /// Whether an undo step is available.
  bool get canUndo => _undoStack.isNotEmpty;

  /// Whether a redo step is available.
  bool get canRedo => _redoStack.isNotEmpty;

  /// Number of retained undo steps.
  int get undoDepth => _undoStack.length;

  /// Number of retained redo steps.
  int get redoDepth => _redoStack.length;

  /// Number of transitions retained in the bounded history log.
  int get transitionCount => _transitions.length;

  /// Immutable view of recent transitions emitted by the reducer (oldest
  /// first). Capped by [maxHistory] to bound memory usage.
  List<LxTransition<State, LxHistoryAction<State>>> get transitions =>
      List<LxTransition<State, LxHistoryAction<State>>>.unmodifiable(
        _transitions,
      );

  /// Commits [next] as a new state, pushing the previous state onto the undo
  /// stack and clearing the redo stack. Committing the current state is a
  /// no-op so undo depth is never grown by redundant writes.
  void commit(State next) {
    if (_bloc.isDisposed) {
      return;
    }
    final previous = _bloc.value;
    if (previous == next) {
      return;
    }
    _undoStack.add(_HistoryEntry<State>(previous: previous, next: next));
    if (_undoStack.length > maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    _bloc.dispatch(LxHistoryCommit<State>(previous: previous, next: next));
  }

  /// Reverts the most recent commit.
  bool undo() {
    if (_undoStack.isEmpty || _bloc.isDisposed) {
      return false;
    }
    final entry = _undoStack.removeLast();
    _redoStack.add(entry);
    _bloc.dispatch(LxHistoryUndo<State>(entry.previous));
    return true;
  }

  /// Re-applies the most recently undone commit.
  bool redo() {
    if (_redoStack.isEmpty || _bloc.isDisposed) {
      return false;
    }
    final entry = _redoStack.removeLast();
    _undoStack.add(entry);
    _bloc.dispatch(LxHistoryRedo<State>(entry.next));
    return true;
  }

  /// Clears all undo/redo history without touching the current state.
  void clearHistory() {
    _undoStack.clear();
    _redoStack.clear();
  }

  /// Releases the reducer, the retained history entries and the transition
  /// log so a disposed history cannot pin state snapshots in memory.
  @override
  void dispose() {
    _undoStack.clear();
    _redoStack.clear();
    _transitions.clear();
    _bloc.dispose();
  }
}

/// Internal immutable commit entry tracked on undo/redo stacks.
@immutable
class _HistoryEntry<State> {
  const _HistoryEntry({required this.previous, required this.next});

  final State previous;
  final State next;
}

/// Sealed action hierarchy accepted by [LxHistory] internal reducer.
@immutable
sealed class LxHistoryAction<State> {
  /// Const constructor for subclasses.
  const LxHistoryAction();
}

/// Action recording a new committed state.
final class LxHistoryCommit<State> extends LxHistoryAction<State> {
  /// Creates a commit action.
  const LxHistoryCommit({required this.previous, required this.next});

  /// State before the commit.
  final State previous;

  /// State after the commit.
  final State next;
}

/// Action reverting to the previous state.
final class LxHistoryUndo<State> extends LxHistoryAction<State> {
  /// Creates an undo action.
  const LxHistoryUndo(this.previous);

  /// State to restore.
  final State previous;
}

/// Action re-applying an undone commit.
final class LxHistoryRedo<State> extends LxHistoryAction<State> {
  /// Creates a redo action.
  const LxHistoryRedo(this.next);

  /// State to re-apply.
  final State next;
}
