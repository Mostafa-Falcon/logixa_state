# Changelog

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
