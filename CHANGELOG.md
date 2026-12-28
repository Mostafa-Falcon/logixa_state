# Changelog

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
