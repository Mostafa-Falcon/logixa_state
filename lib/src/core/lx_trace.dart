import 'dart:developer' as developer;

/// Compile-time switch that enables Dart DevTools timeline tracepoints.
///
/// Timeline events are emitted through [developer.Timeline] and are only
/// recorded when a profiler (e.g. Dart DevTools) is attached. Keeping the
/// calls behind this flag means production builds pay nothing when the flag
/// is `false` (the default).
///
/// Pass `--dart-define=LX_TIMELINE=true` (or set this to `true` in a debug
/// entrypoint) to record tracepoints for every signal write, computed
/// recompute and bloc dispatch.
const bool kLxTimelineEnabled = bool.fromEnvironment('LX_TIMELINE');

/// Runs [body] inside a named Dart DevTools timeline span when
/// [kLxTimelineEnabled] is `true`.
///
/// The span is always finished in a `finally` block so an exception thrown
/// inside [body] can never leave an open timeline event behind.
T lxTrace<T>(String name, T Function() body, {Map<String, Object?>? args}) {
  if (!kLxTimelineEnabled) {
    return body();
  }
  developer.Timeline.startSync(
    name,
    arguments: args,
  );
  try {
    return body();
  } finally {
    developer.Timeline.finishSync();
  }
}
