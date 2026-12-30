/// Typed application startup phases backed by [LxSignal] / [LxComputed].
///
/// The startup sequence is modelled explicitly instead of being tracked by
/// ad-hoc booleans:
///
/// * [LxInitTask] — one named async step (load settings, restore session...).
/// * [LxAppBootstrap] — runs tasks concurrently, enforces a per-task timeout,
///   rolls back completed tasks when a sibling fails, and exposes the result
///   through `LxReadable`s so a splash screen can show granular progress.
/// * [LxStartupState] — typed immutable snapshot consumed by boot widgets.
library;

import 'dart:async';

import 'package:logixa_state/src/core/lx_disposable.dart';
import 'package:logixa_state/src/core/lx_reactive.dart';
import 'package:meta/meta.dart';

/// Single named asynchronous step executed during application startup.
@immutable
class LxInitTask {
  /// Creates a startup step.
  ///
  /// [run] performs the work and returns a typed value stored on
  /// [LxTaskResult.value]. [rollback] is invoked only when the task had already
  /// completed and another task failed, in reverse declaration order. [timeout]
  /// overrides the bootstrap-level timeout when supplied.
  const LxInitTask({
    required this.name,
    required this.run,
    this.rollback,
    this.timeout,
  }) : assert(name != '', 'Task name must not be empty.');

  /// Unique task name used in progress, error and log messages.
  final String name;

  /// Work performed when the bootstrap starts.
  final Future<Object?> Function() run;

  /// Cleans up a completed task when a sibling task fails.
  final Future<void> Function()? rollback;

  /// Per-task timeout override; `null` falls back to
  /// [LxAppBootstrap.timeout].
  final Duration? timeout;
}

/// Outcome of one [LxInitTask] after the bootstrap settles.
@immutable
class LxTaskResult {
  /// Creates a settled result.
  const LxTaskResult({
    required this.task,
    required this.status,
    this.value,
    this.error,
    this.stackTrace,
    this.elapsed = Duration.zero,
  });

  /// Task that produced this result.
  final LxInitTask task;

  /// Final lifecycle status of the task.
  final LxTaskStatus status;

  /// Value returned by a successfully completed task.
  final Object? value;

  /// Error thrown by a failed task, if any.
  final Object? error;

  /// Stack trace captured with [error].
  final StackTrace? stackTrace;

  /// Wall-clock duration spent executing the task.
  final Duration elapsed;

  /// Whether the task completed successfully.
  bool get succeeded => status == LxTaskStatus.completed;

  @override
  String toString() => 'LxTaskResult(${task.name}, $status)';
}

/// Lifecycle status of one startup task.
enum LxTaskStatus {
  /// Not started yet.
  pending,

  /// Currently executing.
  running,

  /// Finished successfully.
  completed,

  /// Threw or timed out.
  failed,

  /// Completed earlier, then rolled back because a sibling failed.
  rolledBack,
}

/// Snapshot of one task, as published on [LxAppBootstrap.stateSignal].
@immutable
class LxTaskView {
  /// Creates a task view.
  const LxTaskView({required this.name, required this.status});

  /// Task name.
  final String name;

  /// Current status.
  final LxTaskStatus status;

  @override
  String toString() => 'LxTaskView($name, $status)';
}

/// Immutable snapshot of the whole startup sequence, emitted by
/// [LxAppBootstrap.stateSignal] and consumed by boot widgets.
@immutable
class LxStartupState {
  /// Creates a startup snapshot.
  const LxStartupState({
    required this.phase,
    required this.tasks,
    this.errorTaskName,
    this.error,
    this.stackTrace,
    this.elapsed = Duration.zero,
  });

  /// Initial snapshot before any task starts.
  static const LxStartupState idle = LxStartupState(
    phase: LxStartupPhase.idle,
    tasks: <LxTaskView>[],
  );

  /// Current overall phase.
  final LxStartupPhase phase;

  /// Per-task progress in declaration order.
  final List<LxTaskView> tasks;

  /// Name of the task that failed, if any.
  final String? errorTaskName;

  /// Error that failed the bootstrap, if any.
  final Object? error;

  /// Stack trace captured with [error].
  final StackTrace? stackTrace;

  /// Total wall-clock time spent bootstrapping.
  final Duration elapsed;

  /// Number of tasks that finished successfully.
  int get completedCount =>
      tasks.where((t) => t.status == LxTaskStatus.completed).length;

  /// Number of tasks in the sequence.
  int get totalCount => tasks.length;

  /// Whether every task completed successfully.
  bool get isReady => phase == LxStartupPhase.ready;

  /// Whether at least one task failed.
  bool get hasFailed => phase == LxStartupPhase.failed;

  /// Progress in `0.0..1.0`, safe for a linear progress indicator.
  double get progress {
    if (tasks.isEmpty) return phase == LxStartupPhase.ready ? 1 : 0;
    return completedCount / tasks.length;
  }

  @override
  String toString() => 'LxStartupState($phase, $completedCount/$totalCount)';
}

/// Overall startup sequence phase.
enum LxStartupPhase {
  /// Bootstrap has not been started.
  idle,

  /// At least one task is still running.
  running,

  /// Every task completed.
  ready,

  /// At least one task failed; completed siblings were rolled back.
  failed,
}

/// Runs [LxInitTask]s concurrently and exposes the result as reactive state.
///
/// ```dart
/// final bootstrap = LxAppBootstrap();
/// bootstrap.addAll([
///   LxInitTask(name: 'settings', run: () => settings.load()),
///   LxInitTask(name: 'session', run: () => auth.restoreSession()),
/// ]);
/// await bootstrap.ready();
/// ```
class LxAppBootstrap extends LxStore {
  /// Creates a bootstrap with an optional [timeout] applied to every task
  /// that does not declare its own.
  LxAppBootstrap({this.timeout}) {
    _state = signal<LxStartupState>(
      LxStartupState.idle,
      debugLabel: 'LxAppBootstrap.state',
    );
  }

  /// Default per-task timeout; `null` waits indefinitely.
  final Duration? timeout;

  final List<LxInitTask> _tasks = <LxInitTask>[];
  late final LxSignal<LxStartupState> _state;
  Future<bool>? _inFlight;
  bool _inRun = false;
  final List<LxTaskResult> _lastResults = <LxTaskResult>[];

  /// Reactive startup snapshot for `LxWatch` / `LxComputed` consumers.
  LxSignal<LxStartupState> get stateSignal => _state;

  /// Current startup snapshot (reactive read).
  LxStartupState get state => _state.value;

  /// Tasks registered so far, in declaration order.
  List<LxInitTask> get tasks => List<LxInitTask>.unmodifiable(_tasks);

  /// Results of the most recent run (empty before the first run).
  List<LxTaskResult> get results =>
      List<LxTaskResult>.unmodifiable(_lastResults);

  /// Registers an additional task. Tasks added after [ready] started are
  /// ignored and return `false` so a running bootstrap stays deterministic.
  bool add(LxInitTask task) {
    if (_inRun || isDisposed) return false;
    if (_tasks.any((t) => t.name == task.name)) {
      throw ArgumentError.value(
        task.name,
        'task.name',
        'Duplicate bootstrap task name.',
      );
    }
    _tasks.add(task);
    return true;
  }

  /// Registers several tasks at once.
  void addAll(Iterable<LxInitTask> tasks) {
    tasks.forEach(add);
  }

  /// Registers a store's [LxStore.start] as a named startup task.
  ///
  /// ```dart
  /// bootstrap.addAll([
  ///   LxAppBootstrap.taskOf('database', localDb),
  ///   LxAppBootstrap.taskOf('sync', syncService),
  /// ]);
  /// ```
  ///
  /// [taskOf] is the factory form; the returned [LxInitTask] carries the
  /// store as its value so [results] can recover it.
  void addStore(
    String name,
    LxStore store, {
    Duration? timeout,
    Future<void> Function()? rollback,
  }) {
    add(
      LxInitTask(
        name: name,
        run: () async {
          await store.start();
          return store;
        },
        rollback: rollback,
        timeout: timeout,
      ),
    );
  }

  /// Builds a named startup task that runs [store].start() and resolves to
  /// [store].
  static LxInitTask taskOf(
    String name,
    LxStore store, {
    Duration? timeout,
    Future<void> Function()? rollback,
  }) => LxInitTask(
    name: name,
    run: () async {
      await store.start();
      return store;
    },
    rollback: rollback,
    timeout: timeout,
  );

  /// Executes every registered task concurrently and resolves with whether the
  /// bootstrap is ready.
  ///
  /// Calling [ready] again while a run is in flight joins that same run;
  /// after a failed run the tasks that failed are retried. A disposed
  /// bootstrap resolves with `false` without touching state.
  Future<bool> ready() {
    if (isDisposed) return Future<bool>.value(false);
    final pending = _inFlight;
    if (pending != null) return pending;
    _inRun = true;
    final run = _run().whenComplete(() => _inRun = false);
    _inFlight = run;
    return run.whenComplete(() {
      if (identical(_inFlight, run)) _inFlight = null;
    });
  }

  Future<bool> _run() async {
    final stopwatch = Stopwatch()..start();
    final view = <LxTaskView>[
      for (final task in _tasks)
        LxTaskView(name: task.name, status: LxTaskStatus.pending),
    ];
    _publish(
      LxStartupState(
        phase: _tasks.isEmpty ? LxStartupPhase.ready : LxStartupPhase.running,
        tasks: view,
      ),
    );

    // Empty bootstrap is immediately ready.
    if (_tasks.isEmpty) {
      _lastResults.clear();
      return true;
    }

    // Run every task concurrently; each future resolves to a result rather
    // than throwing so one failure cannot cancel its siblings mid-flight.
    final futures = <Future<LxTaskResult>>[
      for (var i = 0; i < _tasks.length; i++)
        _execute(_tasks[i], i, view, stopwatch),
    ];
    final results = await Future.wait(futures);

    // Guard against late completion after dispose.
    if (isDisposed) return false;

    final failed = results.where((r) => !r.succeeded).toList();
    if (failed.isEmpty) {
      _lastResults
        ..clear()
        ..addAll(results);
      _publish(
        LxStartupState(
          phase: LxStartupPhase.ready,
          tasks: view,
          elapsed: stopwatch.elapsed,
        ),
      );
      return true;
    }

    // Roll back completed siblings in reverse declaration order so resources
    // opened earlier (database, session, listeners) are released last.
    final rolledBackNames = <String>{};
    for (final result in results.reversed) {
      final rollback = result.task.rollback;
      if (result.succeeded && rollback != null) {
        try {
          await rollback();
          rolledBackNames.add(result.task.name);
        } on Object {
          // A rollback failure must not hide the original task error; the
          // task simply stays marked as completed in the final snapshot.
        }
      }
    }
    for (var i = 0; i < view.length; i++) {
      if (rolledBackNames.contains(view[i].name)) {
        view[i] = LxTaskView(
          name: view[i].name,
          status: LxTaskStatus.rolledBack,
        );
      }
    }

    _lastResults
      ..clear()
      ..addAll(results);
    final firstFailure = failed.first;
    _publish(
      LxStartupState(
        phase: LxStartupPhase.failed,
        tasks: view,
        errorTaskName: firstFailure.task.name,
        error: firstFailure.error,
        stackTrace: firstFailure.stackTrace,
        elapsed: stopwatch.elapsed,
      ),
    );
    return false;
  }

  Future<LxTaskResult> _execute(
    LxInitTask task,
    int index,
    List<LxTaskView> view,
    Stopwatch stopwatch,
  ) async {
    final taskStopwatch = Stopwatch()..start();
    _updateTask(view, index, LxTaskStatus.running);
    try {
      final limit = task.timeout ?? timeout;
      final value = limit == null
          ? await task.run()
          : await task.run().timeout(limit);
      taskStopwatch.stop();
      _updateTask(view, index, LxTaskStatus.completed);
      return LxTaskResult(
        task: task,
        status: LxTaskStatus.completed,
        value: value,
        elapsed: taskStopwatch.elapsed,
      );
    } on Object catch (error, stackTrace) {
      taskStopwatch.stop();
      _updateTask(view, index, LxTaskStatus.failed);
      return LxTaskResult(
        task: task,
        status: LxTaskStatus.failed,
        error: error,
        stackTrace: stackTrace,
        elapsed: taskStopwatch.elapsed,
      );
    }
  }

  /// Replaces one task entry inside the in-flight snapshot and republishes so
  /// progress bars can react immediately.
  void _updateTask(List<LxTaskView> view, int index, LxTaskStatus status) {
    if (isDisposed) return;
    view[index] = LxTaskView(name: view[index].name, status: status);
    _publish(
      LxStartupState(
        phase: LxStartupPhase.running,
        tasks: List<LxTaskView>.of(view),
      ),
    );
  }

  /// Publishes [next] unless the bootstrap has been disposed.
  void _publish(LxStartupState next) {
    if (isDisposed) return;
    _state.value = next;
  }

  @override
  void onDispose() {
    _inFlight = null;
    _inRun = false;
    _tasks.clear();
    _lastResults.clear();
  }
}
