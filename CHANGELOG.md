# Changelog

## 1.5.1

- **Pub.dev static analysis back to 160/160 after 1.5.0.** The 1.5.0 archive was
  cut from a Windows working tree whose files still had CRLF line endings for
  part of `lib/`, so the formatter on pub.dev flagged three files
  (`lx_devtools.dart`, `lx_test.dart`, `lx_select.dart`) and deducted 10
  points. All sources are normalized to LF (matching `.gitattributes`) and
  formatted with the canonical output, and `tool/benchmark.dart` is formatted
  too so a full-tree `dart format .` check is clean.

## 1.5.0

- **Fine-grained rebuilds (`context.select`).** `BuildContext.select<T, R>`
  subscribes a widget to a single projection of a store, so a rebuild only
  happens when that slice actually changes — unrelated signals no longer
  rebuild the whole screen. Custom `equals` is supported for value-object
  projections.
- **Effects (`LxEffect`).** `LxEffect.watch` / `LxEffect.watchScheduled` run a
  side effect immediately, track the signals it reads (including conditional
  branches), and re-run it coalesced on change; `stop()` is idempotent.
- **Persistence (`LxPersist` + `LxPersistStore` + `LxMemoryPersistStore`).**
  Bind signals to any key/value backend with debounced, per-key serialized,
  failure-isolated writes. `restore()` applies stored values without echoing
  them back to storage, corrupted values are reported and skipped, and `flush()`
  bypasses the debounce window.
- **Testing helpers (`LxTest` + `LxRecorder` + `LxNotification`).**
  `record`, `captureChanges`, `valuesDuring` and `disposeAll` for asserting
  reactive behaviour in any test runner.
- **DevTools (`LxDevTools`).** A dev-only observer that chains to the previous
  observer, records create/change/error/dispose events into a bounded ring
  buffer, and exports them as JSON for logs or a debug screen.
- **Disposed-signal guard.** Writing to a disposed `LxSignal` is now inert in
  both debug and release builds instead of throwing or leaking.
- Expanded `tool/benchmark.dart` (signal writes, batch coalescing, computed
  chains, fanout, projection).

## 1.4.0

- **App shell (`LxMaterialApp`).** One widget replaces the hand-written
  `GetMaterialApp` boilerplate: title, light/dark themes, `themeMode` from an
  `LxThemeBinding`, reactive `locale` + text direction from `LxI18n`, the SDK
  `GlobalMaterial/Widgets/CupertinoLocalizations.delegate` set (kept
  deliberately so `ar-EG` keeps working on Flutter 3.50+ while the UI still
  builds from `package:flutter/material.dart`), and a `builder` hook for a
  breakpoints wrapper. Adds `flutter_localizations` (SDK) as a dependency.
- **Startup bootstrap (`LxAppBootstrap`).** `LxInitTask`s run concurrently with
  a per-task `timeout`, completed siblings roll back in reverse order when one
  task fails, `ready()` is idempotent and joins in-flight runs, and a live
  `LxStartupState` (phase, per-task progress, error, elapsed) is published on
  `stateSignal` for splash screens.
- **Responsive breakpoints (`LxBreakpoint`, `LxBreakpoints`,
  `LxBreakpointScope`).** The `MOBILE` / `TABLET` / `DESKTOP` / `WIDE`
  ranges of `responsive_framework` with half-open contiguous bands, scoped
  through the widget tree so screens can drop that dependency.
- **`LxThemeBinding`.** Callback projection from any theme controller to
  `ThemeMode` without coupling `logixa_state` to the design system.
- **`LxI18n` helpers.** `trySetLocale` (non-throwing), `localeCode`, `isRtl`
  and `resolveSystemLocale` (device hints -> supported locale, `en` fallback).
- All new Dart (`src/core`, `src/i18n`) stays Flutter-free; tests: 18 new
  cases in `test/app_shell_test.dart`.

## 1.3.2

- **Diamond dependency glitch eliminated.** A derived value with two paths to
  the same source (`a -> b`, `a -> c`, `(b, c) -> d`) previously recomputed
  and notified with a torn, intermediate pair (for example `[23, 50]`) because
  each branch eagerly pushed its own notification before the other had run.
  `LxSignal`/`LxComputed` now mark the whole downstream subgraph dirty before
  any listener runs, so a downstream read always recomputes once against
  consistent upstream values and notifies only when the delivered value
  actually changes (`_lastNotifiedValue`).
- **Lifecycle and leak coverage.** `test/competitive_lifecycle_test.dart`
  adds 200 mount/unmount cycles, pending async disposal, a batched diamond
  case and a 2,000-signal fan-out.
- **Flutter-free core unchanged.** `dart analyze --fatal-infos` clean; the
  suite is 106/106 passing.

## 1.3.1

- **`LxQuery` shares one request between concurrent `ensureLoaded` callers.**
  `refresh()` now registers the shared future before it returns, so a second
  caller that arrives while the first request is still pending joins the same
  future instead of starting a second fetch. The loader is called once per
  in-flight request; a successful query stays cached, and a failed query
  (no data yet) is retried by the next `ensureLoaded`.
- Added 2 tests in `test/bloc_and_collections_test.dart` for the shared
  concurrent request and the retry-after-failure path.
- Total suite: 94/94 passing, `dart analyze --fatal-infos` clean.

## 1.3.0

- **Typed command results (`CommandResult<T>`, P2-7).** `LxCommand.run()` and
  `LxCommandVoid.run()` now return `Future<CommandResult<T>>` instead of
  `Future<T?>`, so a caller can tell a real success apart from a failure, a
  rejected concurrent run, a superseded run, or a disposed command:
  - `LxCommandResultSuccess<T>(value)`
  - `LxCommandResultFailure<T>(error, stackTrace)`
  - `LxCommandResultCancelled<T>(reason)` where `reason` is
    `LxCommandCancellationReason.disposed | alreadyRunning | superseded`.
  `run()` still never throws; `result.isSuccess`, `valueOrNull`,
  `errorOrNull` and exhaustive `switch` over the sealed type are available.
- **Flutter-free core enforced (P2-6).** `core.dart` no longer over-claims:
  its docs state precisely that the `src/core` and `src/i18n` trees import
  only `dart:*` and `package:meta`, and a new `test/core_purity_test.dart`
  walks the source tree and fails if any `package:flutter` import appears
  there or if `core.dart` reaches into `src/flutter`. README wording updated
  to match (`Flutter-free core` instead of an unqualified "Pure Dart" claim).
- **README version and command docs updated** (`^1.3.0`, `CommandResult`
  example).
- Total suite: 92/92 passing, `flutter analyze --fatal-infos` clean.

## 1.2.2

- **Fixed the `pubspec.yaml` description length.** The 1.2.1 description was
  202 characters, which failed pub.dev's "Provide a valid pubspec.yaml" check
  and cost 10 pub points (150/160 instead of 160/160). It is now 171
  characters, inside the 60–180 range search engines display. No code changes.

## 1.2.1

- **Fixed `LxQuery.ensureLoaded()` never fetching.** `LxAsyncSignal` starts in
  the `LxAsyncLoading` state, so `ensureLoaded()` saw `isLoading == true` and
  returned early without ever invoking the loader. The query now tracks
  in-flight requests explicitly, so the documented idempotent first load
  (safe in `initState` / `build`) actually runs, and concurrent calls share a
  single request instead of racing.
- **Fixed `LxCommand.value` not being reactive.** The getter used `peek()`,
  which never registers a dependency, so the documented
  `LxWatch((_) => switch (command.value) { ... })` pattern never rebuilt on
  lifecycle transitions. `value` is now a reactive read and a new `peek()`
  accessor is available for deliberate non-reactive snapshots.
- **Removed the accidental `material_ui` runtime dependency.** It was an
  unrelated pub.dev package pulled in by a wrong auto-import in two test
  files; both now import `package:flutter/material.dart`. The package keeps
  its zero-unnecessary-dependency guarantee.
- **README correctness pass.** Fixed the `LxWatch.builder` call that does not
  exist, the `const Directionality` wrapper around a non-const argument map,
  the duplicated `states` in the comparison table, the broken
  `store`/`dispatch(action)` sentence, and the `\$error` escape that printed
  the literal `$error` string. Added an `Installation` section and the
  standard Logixa badge header, ecosystem table, License and Credits footer.
- **Added `test/readme_examples_test.dart`.** Every Dart snippet in the
  README is now compiled and executed by the test suite, so the
  documentation cannot drift from the public API again.
- **Added `example/main.dart`.** A runnable standalone example covering
  `LxStore` + `LxComputed`, `LxDependencyTracker`, and `LxBloc` middleware —
  this also restores the 10 pub.dev points for a package example.
- **Observer failures are now isolated from state updates.**
  `LxStateEngine.notifyCreate/notifyChange/notifyError/notifyDispose` route
  through a guarded helper, so a throwing `LxStateObserver` (telemetry, logging,
  analytics) can no longer abort a signal write before its listeners are
  notified. The failure is surfaced through the new
  `LxStateEngine.onObserverError` hook instead.
- **Fixed `LxScope` ownership transitions.** Switching a scope between
  `LxScope(create:)` and `LxScope.value` (or swapping the `create` callback)
  previously left a stale store in place and could dispose an externally owned
  store on unmount. The state now tracks per-instance ownership, disposes only
  stores it created, and releases/recreates on mode changes.
- **`LxTranslations` is truly immutable.** The constructor is no longer `const`
  and deep-copies both map levels into unmodifiable views, so mutating the
  caller's map after construction cannot change the catalogue.
- **Correct CLDR plural categories.** `one`/`few`/`many`/`other` now follow the
  CLDR rules for `ru`, `uk`, `bg`, `sr`, `hr`, `pl`, `cs`, `sk` and `he`
  (previously all of them collapsed to `other`), and fractional values such as
  `1.5` are no longer treated as `1`.
- **Exact plural branches use the raw number.** `{n, plural, =1{...}}` no
  longer captures `1.5` through `number.toInt()`; `=1.5` now matches 1.5.
- **`LxBloc` commits state before broadcasting.** A synchronous `bloc.stream`
  listener reading `bloc.value` / `bloc.read()` now observes the new state
  instead of the previous one.
- **`LxTranslations.translate` reports missing keys.** The documented
  `onMissingKey` hook is now actually invoked when a key misses every
  catalogue.
- Total suite: 82/82 passing, `dart analyze` clean.


## 1.2.0

- **Built-in localization (`i18n`)**: `LxLocale` (BCP-47 parsing/normalisation),
  `LxTranslations` (immutable catalogue with `merge`, ICUp-style `{name}`
  placeholders, `plural` and `select` blocks, CLDR plural categories including
  full Arabic `zero`/`one`/`two`/`few`/`many`/`other`, function translations)
  and `LxI18n` (reactive locale signal, `setLocale`, `setTranslations`,
  fallback locale, `onMissingKey` hook).
- **Flutter i18n widgets**: `LxI18nScope` (InheritedWidget + `maybeOf`),
  `LxTranslate` builder, `LxText`, and `context.tr(...)`. All rebuild
  automatically when the locale or the catalogue changes.
- **Reactive commands**: `LxCommand<T, A>` (typed args) and `LxCommandVoid<T>`
  with sealed `LxCommandState` (`Idle`/`Running`/`Success`/`Failure`),
  generation-based stale-result cancellation, concurrent-run restriction,
  `cancel()` / `reset()` / `dispose()`, and observer reporting of failures.
- 21 new tests covering locale parsing, plural/select formatting, fallback and
  missing keys, command lifecycle, cancellation, disposal and locale-driven
  widget rebuilds. Total suite: 54/54 passing, `dart analyze` clean.

## 1.1.0

- **Reducer-driven state (`LxBloc`)**: `LxBloc<State, Action>` with pure reducers, composable `LxMiddleware` chain, transition stream, `LxDispatchMode` (`sync`/`microtask`/`eventLoop`), `tryDispatch`, and `addMiddleware` at runtime.
- **`LxBlocMixin<State, Action>`** to add reducer/action semantics to any `LxStore` with lazy, auto-disposed wiring; **`LxAsyncStoreMixin<T>`** for loading/data/error getters over an `LxAsyncSignal`.
- **`LxItems<Item>`**: index-driven immutable list store (`add`, `insert`, `remove`, `removeAt`, `updateAt`, `replaceAll`, `clear`).
- **`LxHistory<State>`**: typed, bounded undo/redo controller backed by an internal `LxBloc` with transition log.
- **`LxSignalFamily<K, T>`**: lazy parameterized signals with per-key disposal.
- **`LxQuery<T>`** + **`LxKey`**: declarative async query primitive (`refresh`, `ensureLoaded`) with stale-request cancellation and structural key equality.
- **Flutter**: `LxProvider` (lazy + `.value`), `LxAsyncBuilder<T>`, `LxConsumer<T>`, `LxListener`, lazy `LxScope(lazy: true)`. `LxConsumer` now resolves the store inside `LxWatch` so swapping a provided instance also rebuilds.
- 22 new tests covering reducers, middleware order and gating, deferred dispatch, dispose behavior, collections, history bounds, families, queries, and widget helpers.

## 1.0.1

- Analyzer hygiene: removed duplicate `LinkedHashSet` usage in favor of collection literals, dropped unused `dart:collection` import, removed `runtimeType.toString()` from state labels (replaced with stable widget names) and fixed doc comment references. `flutter analyze --fatal-infos` is now clean; all 11 tests still pass.

## 1.0.0

- Initial release of `logixa_state`.
- Pure Dart reactive core (`package:logixa_state/core.dart`):
  - `LxSignal<T>`, `LxComputed<T>` with automatic dependency tracking & cycle detection.
  - `LxBatch.run` for transactional multi-signal updates.
  - `LxAsyncSignal<T>` & sealed `LxAsyncState<T>` (`Loading`/`Data`/`Error`) with stale-request cancellation.
  - `LxStore` / `LxDisposable` lifecycle management with `autoDispose`.
  - `LxStateObserver` & `LxCallbackStateObserver` for centralized auditability and `logixa_logger` integration.
- Flutter widgets (`package:logixa_state/logixa_state.dart`):
  - `LxScope<T>`, `LxMultiScope`, and `context.readLx<T>()` for tree-scoped DI.
  - `LxWatch` for fine-grained auto-tracked UI rebuilds.
  - `LxSelector<T, R>` for explicit derived selectors.
