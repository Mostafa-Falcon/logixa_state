# logixa_state

<!-- LOGIXA:BADGES -->
[![pub.dev](https://img.shields.io/pub/v/logixa_state.svg)](https://pub.dev/packages/logixa_state)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Dart](https://img.shields.io/badge/Dart-%5E3.8.0-0175C2?logo=dart)](https://dart.dev)
[![Flutter](https://img.shields.io/badge/Flutter-%3E%3D3.24.0-02569B?logo=flutter)](https://flutter.dev)
[![Logixa Digital Systems](https://img.shields.io/badge/Logixa-Digital%20Systems-111827?logo=github)](https://logixa-ds.vercel.app/)
<!-- /LOGIXA:BADGES -->

<!-- LOGIXA:COMPANY -->
Built and maintained by **Logixa Digital Systems** — Lead Architect: Eng. Mostafa Mousa (أبو رحيم / Abu Raheem).

Predictable, scoped reactive state management for Dart and Flutter — GetX-style atomic reactivity with BLoC-style predictability, tree-scoped lifecycles and global observability.

> [logixa-ds.vercel.app](https://logixa-ds.vercel.app/)  ·  MIT licensed  ·  Dart ^3.8.0  ·  Flutter >=3.24.0
<!-- /LOGIXA:COMPANY -->

Predictable, scoped reactive state management for Dart & Flutter from **Logixa Digital Systems**.

`logixa_state` combines **GetX-style zero-boilerplate atomic reactivity** (`LxSignal`, `LxComputed`, `LxWatch`) with **BLoC-style predictability, tree-scoped lifecycles, and global observability** (`LxBloc`, `LxScope`, `LxAsyncSignal`, `LxSelector`, `LxStateObserver`) — without global mutable singletons (`Get.put`) and without routing/dialog/HTTP bloat.

## Installation

```yaml
dependencies:
  logixa_state: ^1.5.1
```

```dart
// Flutter-free core — no package:flutter imports anywhere below it. Use it
// from tests, isolates, CLIs or server-side code, and from Flutter apps that
// want state without widgets.
import 'package:logixa_state/core.dart';

// Flutter bindings — widgets, scopes and the i18n scope.
import 'package:logixa_state/logixa_state.dart';
```

## Why `logixa_state`?

| Concern | GetX | BLoC | `logixa_state` |
| :--- | :--- | :--- | :--- |
| Boilerplate | Very low | High (events + states) | **Low** (`LxStore` + `signal`) |
| Dependency scoping | Global mutable map by default | `BlocProvider` tree-scoped | **`LxScope` / `LxProvider` tree-scoped** |
| Granular UI rebuilds | `Obx` (easy, global risk) | `BlocSelector` | **`LxWatch` & `LxSelector`** |
| Async race safety | Manual | Transformers (`restartable`) | **Built-in `LxAsyncSignal` + `LxQuery`** |
| Reducer pipeline | Not available | `on<Event>` handlers | **`LxBloc` reducer + middleware chain** |
| Global audit trail | Minimal | `BlocObserver` | **`LxStateObserver` + logger hook** |
| Undo / redo | Manual | Manual | **`LxHistory` built-in** |
| Localization / i18n | Third-party (`.tr`) | Third-party | **`LxI18n` + `LxTranslations` built-in** |
| Command lifecycle | Manual flags | Manual flags | **`LxCommand` / `LxCommandVoid` built-in** |
| Flutter-free core | Partial | Full | **Full (`package:logixa_state/core.dart`, enforced by a test)** |

## Quick Start

### 1. Define a Store (`LxStore`)

```dart
import 'package:logixa_state/core.dart';

class CounterStore extends LxStore {
  late final count = signal<int>(0, debugLabel: 'counter.count');
  late final doubled = computed<int>(
    () => count.value * 2,
    debugLabel: 'counter.doubled',
  );

  void increment() => count.update((v) => v + 1);
}
```

### 2. Scope it to the Widget Tree (`LxScope` + `LxWatch`)

```dart
import 'package:flutter/material.dart';
import 'package:logixa_state/logixa_state.dart';

class CounterPage extends StatelessWidget {
  const CounterPage({super.key});

  @override
  Widget build(BuildContext context) {
    return LxScope<CounterStore>(
      create: (_) => CounterStore(),
      lazy: true, // build on first lookup instead of immediately
      child: Builder(
        builder: (context) {
          final store = context.readLx<CounterStore>();
          return Column(
            children: [
              LxWatch((_) => Text('Count: ${store.count.value}')),
              ElevatedButton(
                onPressed: store.increment,
                child: const Text('+1'),
              ),
            ],
          );
        },
      ),
    );
  }
}
```

`LxProvider` wraps the common `LxScope` usage with provider-style ergonomics
and a `.value` constructor for externally owned stores:

```dart
LxProvider<CounterStore>(
  create: (_) => CounterStore(),
  child: const CounterPage(),
);
```

### 3. Reducer-driven state (`LxBloc` + middleware)

When you want explicit events, pure reducers, and middleware (logging,
persistence, validation) around every transition:

```dart
sealed class CounterAction {}
final class Increment extends CounterAction {}
final class Decrement extends CounterAction {}

class CounterBloc extends LxBloc<int, CounterAction> {
  CounterBloc()
      : super(
          initialState: 0,
          reducer: (state, action) => switch (action) {
            Increment() => state + 1,
            Decrement() => state - 1,
          },
        );
}

final bloc = CounterBloc();
bloc.stream.listen((t) => debugPrint('${t.currentState} -> ${t.state}'));
bloc.dispatch(Increment());
```

Middleware is a composable `(state, action, next) => state` chain:

```dart
final bloc = LxBloc<int, CounterAction>(
  initialState: 0,
  middleware: [
    (state, action, next) {
      debugPrint('dispatch: $action');
      return next(state, action);
    },
  ],
  reducer: (state, action) => switch (action) {
    Increment() => state + 1,
    Decrement() => state - 1,
  },
);
```

Or add the reducer API to any `LxStore` via the `LxBlocMixin`:

```dart
class CartStore extends LxStore with LxBlocMixin<CartState, CartAction> {
  @override
  CartState initialState() => CartState.initial();

  @override
  CartState reduce(CartState state, CartAction action) => state.apply(action);
}
```

`LxBlocMixin` lazily creates the underlying `LxBloc` on first access and binds
it to the store's `autoDispose`, so `store.state`, `store.value`,
`store.dispatch(action)` and `store.transitions` work out of the box.

Dispatching from inside `onTransition` or a synchronous `bloc.stream` listener
is safe: the nested action is queued and drained in FIFO order after the
current transition is emitted, and every transition's `currentState` is the
state actually committed by the previous one. The outer `dispatch` call still
returns the state produced by its own action.

### 4. Undo / redo history (`LxHistory`)

```dart
final history = LxHistory<String>(initialState: 'Hello');
history.commit('Hello world'); // undo depth: 1
history.undo();               // -> 'Hello'
history.redo();               // -> 'Hello world'
```

`LxHistory` is typed, bounded by `maxHistory`, and implemented on top of an
internal `LxBloc` — its transitions are observable through the same
`LxStateObserver` stream as everything else.

### 5. Parameterized signals (`LxSignalFamily`)

```dart
final counters = LxSignalFamily<String, int>(
  (key) => LxSignal<int>(0, debugLabel: 'counter.$key'),
);

counters['red'].value; // creates on demand
counters['red'].update((v) => v + 1);
counters.remove('red'); // disposes just that key
```

### 6. Declarative async queries (`LxQuery`)

```dart
final usersQuery = LxQuery<List<User>>(
  queryFn: () => api.fetchUsers(),
);

// Idempotent first load (safe in initState / build):
await usersQuery.ensureLoaded();

// Explicit retry:
await usersQuery.refresh();
```

`LxQuery` runs through `LxAsyncSignal`, so stale responses are discarded
automatically and `usersQuery.stateReadable` can be rendered with
`LxAsyncBuilder` or `LxWatch`.

### 7. Localization (`LxI18n` + `LxTranslations` + `LxI18nScope`)

`logixa_state` ships a complete, dependency-free i18n layer. Translations are
immutable data, the active locale is an `LxSignal`, so anything that reads a
translation inside `LxWatch` / `LxComputed` rebuilds automatically when the
locale changes.

```dart
final translations = LxTranslations({
  'en': {
    'greet': 'Hello, {name}!',
    'cart': '{count, plural, =0{Your cart is empty} '
        'one{1 item} other{# items}}',
    'status': '{kind, select, ok{All good} other{Unknown}}',
  },
  'ar': {
    'greet': 'مرحباً {name}!',
    'cart': '{count, plural, zero{السلة فارغة} one{عنصر واحد} '
        'two{عنصران} few{# عناصر} many{# عنصراً} other{# عنصر}}',
  },
});

final i18n = LxI18n(
  translations: translations,
  supportedLocales: const [LxLocale.en, LxLocale.ar],
  defaultLocale: LxLocale.en,
  fallbackLocale: LxLocale.en,
  onMissingKey: (locale, key) => logger.warn('missing translation $key'),
);

i18n.setLocale(const LxLocale('ar'));
i18n.t('greet', {'name': 'Mostafa'}); // مرحباً Mostafa!
```

- `LxTranslations.format` resolves `{name}` placeholders, nested ICU-style
  `plural` (with CLDR categories including Arabic `zero`/`one`/`two`/`few`/
  `many`/`other`) and `select` blocks; unbalanced braces never throw.
- A translation can also be a `String Function(Map<String, Object?>)` for
  logic-heavy messages.
- Missing keys fall back to `fallbackLocale`, then to the key itself, and are
  reported through `onMissingKey` (chain it to `logixa_logger` in production).

Flutter wiring — one `LxI18nScope` above your app and every descendant can
translate reactively:

```dart
LxI18nScope(
  i18n: i18n,
  child: Directionality(
    textDirection: TextDirection.rtl,
    child: Column(
      children: [
        LxText('greet', args: {'name': 'Mostafa'}),   // reactive Text
        LxTranslate((context, t) => Text(t('cart', {'count': 3}))),
      ],
    ),
  ),
);

// anywhere below the scope:
Text(context.tr('greet', {'name': 'Mostafa'}));
```

### 8. Commands (`LxCommand` / `LxCommandVoid`)

A command is a task with an observable lifecycle — ideal for buttons, form
submits and refresh actions where you need loading/error state and no race
conditions.

```dart
final save = LxCommandVoid<void>(() => api.save(form), debugLabel: 'profile.save');
final search = LxCommand<List<User>, String>(
  (query) => api.search(query),
  restrict: true, // block concurrent runs (default)
);

await save.run();
save.isRunning;                       // false
save.result;                          // last successful value
save.error;                           // last error, if any
save.value;                           // LxCommandIdle | Running | Success | Failure

// In UI:
LxWatch((context) => switch (store.search.value) {
  LxCommandRunning() => const CircularProgressIndicator(),
  LxCommandFailure(:final error) => Text('$error'),
  LxCommandSuccess(:final result) => UserList(result),
  LxCommandIdle() => const SizedBox.shrink(),
});
```

- `run` never throws and returns a typed `CommandResult<T>`:
  `LxCommandResultSuccess(value)` | `LxCommandResultFailure(error, stackTrace)`
  | `LxCommandResultCancelled(reason)`. `reason` is `disposed`,
  `alreadyRunning` (when `restrict` blocks a concurrent call) or `superseded`
  (a newer run, `cancel()` or `reset()` won).
- Failures are also captured into `LxCommandFailure` and reported through
  `LxStateEngine` observers (with `debugLabel`).
- `cancel()` / `dispose()` supersede an in-flight run; its late result is
  discarded instead of overwriting newer state.
- `restrict: false` allows overlapping runs where only the newest wins.
- `LxCommand<T, A>` takes typed arguments, `LxCommandVoid<T>` takes none.

```dart
final result = await search.run(args: 'mostafa');
switch (result) {
  case LxCommandResultSuccess(:final value): show(value);
  case LxCommandResultFailure(:final error): showError(error);
  case LxCommandResultCancelled(:final reason): log('cancelled: ${reason.name}');
}
```

### 9. App shell (`LxMaterialApp` + `LxAppBootstrap` + breakpoints)

`LxMaterialApp` is the standard Logixa application shell. It replaces the
hand-written `GetMaterialApp` start-up code: locale, text direction, theme
mode, localization delegates and a `builder` hook all come from live Logixa
state.

```dart
final bootstrap = LxAppBootstrap(timeout: const Duration(seconds: 10));
bootstrap.addAll([
  LxInitTask(name: 'settings', run: () => settings.load()),
  LxInitTask(name: 'session', run: () => auth.restoreSession()),
]);
await bootstrap.ready(); // concurrent, per-task timeout, rollback on failure

LxMaterialApp(
  title: 'TEMO STORE ERP',
  theme: AppTheme.light(),
  darkTheme: AppTheme.dark(),
  themeBinding: LxThemeBinding(
    isDark: () => themeController.isDark,
    setDark: themeController.setDark,
    listen: themeController.addListener,
    unlisten: themeController.removeListener,
  ),
  i18n: i18n,
  supportedLocales: const [Locale('ar', 'EG'), Locale('en', 'US')],
  builder: (context, child) => LxBreakpoints.wrap(context, child),
  home: const HomePage(),
);
```

- **Start-up state:** `bootstrap.state` is an immutable `LxStartupState`
  (`phase`, `tasks`, `completedCount`, `progress`, `error`, `errorTaskName`,
  `elapsed`). Read it inside `LxWatch` to build a splash screen; `ready()` is
  idempotent and joins an in-flight run.
- **Rollback:** when one task fails, completed tasks run their `rollback` in
  reverse order and are marked `rolledBack`.
- **Localization:** `LxMaterialApp` installs the SDK
  `GlobalMaterialLocalizations` / `GlobalWidgetsLocalizations` /
  `GlobalCupertinoLocalizations` delegates. They are intentionally the
  `package:flutter/material.dart` brand: the standalone `material_ui` /
  `cupertino_ui` delegates register a different type and leave `ar-EG` without
  support (Tooltip and dialog lookups crash) while the UI still builds from
  `material.dart`. Migrate delegates together with the whole UI.
- **Locale helpers:** `i18n.isRtl`, `i18n.localeCode`, `i18n.trySetLocale(...)`
  (non-throwing) and `LxI18n.resolveSystemLocale(deviceLocales, supported)`.
- **Breakpoints:** `LxBreakpoint` is a half-open `[start, end)` band;
  `lxDefaultBreakpoints` mirrors the `responsive_framework` `MOBILE` /
  `TABLET` / `DESKTOP` / `WIDE` ranges (`0-600-900-1400-infinity`).
  `LxBreakpointScope` overrides the ranges for a subtree and
  `LxBreakpoints.ofContext(context)` / `LxBreakpoints.nameOf(context)` read
  the active layout.

### 10. Flutter helpers

- `LxAsyncBuilder<T>` — renders `LxAsyncState<T>` loading/data/error without
  manual flags.
- `LxConsumer<T>` — rebuilds on a provided store while reading signals directly.
- `LxListener` — invokes a callback on every change without rebuilding the child
  (snackbars, navigation, analytics).
- `LxScope(lazy: true)` / `LxProvider` — defer store creation until first lookup.
- `LxSelector<T, R>` — rebuilds only when the selected slice changes.

### 11. Wire Global Audit Logging (Optional `logixa_logger` bridge)
`LxStateEngine.observer` is a single global hook receiving four lifecycle
events — `state.create`, `state.change`, `state.error`, `state.dispose` — each
with a structured context map. Point it at a logger module:

```dart
LxStateEngine.observer = LxCallbackStateObserver((event, data, {error, stackTrace}) {
  if (error != null) {
    logger.error(event, context: data, error: error, stackTrace: stackTrace);
  } else {
    logger.debug(event, context: data);
  }
});
```

> **Gotcha:** `LogPipeline.minLevel` defaults to `LogLevel.info`, so the
> `logger.debug` calls above are filtered out unless the pipeline is created
> with `minLevel: LogLevel.debug`.

`logixa_state` never imports `logixa_logger` — the observer is a plain
callback. `LxStateChange.toStructuredMap()` produces the `context` payload
(`label`, `owner`, `previous`, `next`, `timestamp`).

### 12. Fine-grained rebuilds (`context.select`)

Rebuild only the widget that depends on a slice of state:

```dart
class CartBadge extends StatelessWidget {
  const CartBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final count = context.select<CartStore, int>((store) => store.items.value.length);
    return Text('$count');
  }
}
```

The widget rebuilds only when the projected value changes. Pass `equals` for
value-object projections (`equals: (a, b) => a.id == b.id`).

### 13. Effects (`LxEffect`)

Run side effects that track the signals they read:

```dart
final stop = LxEffect.watch(() {
  // runs now, then again whenever `theme.value` changes
  logger.debug('theme changed to ${theme.value}');
});
// later: stop();
```

`LxEffect.watchScheduled` defers re-runs to a microtask, coalescing bursts of
mutations into one run. Conditional branches are tracked: signals that were
only read on an untaken branch stop being dependencies.

### 14. Persistence (`LxPersist`)

Bind signals to any key/value store (shared preferences, a file, SQLite):

```dart
final persist = LxPersist(store: SharedPrefsPersistStore(prefs))
  ..bind('theme', themeMode)
  ..bind('token', authToken);
await persist.restore(); // applies stored values without echoing writes
```

Writes are debounced (300 ms by default), serialized per key (a newer value
never loses to an older in-flight write), and failure-isolated: storage errors
go to `onError` and `LxStateEngine.reportError` and never reach the signal.
Call `flush()` before disposing to persist a pending write.

### 15. DevTools (`LxDevTools`)

```dart
final devtools = LxDevTools(capacity: 500)..install();
// ... app activity ...
print(devtools.exportJson(pretty: true));
devtools.dispose(); // uninstalls and restores the previous observer
```

`LxDevTools` chains to the previously installed observer, so existing
telemetry keeps working. Each event carries a sequence number, timestamp,
label, owner type and before/after values.

### 16. Testing helpers (`LxTest`)

```dart
final recorder = LxTest.record(counter);
counter.value = 1;
expect(recorder.values, [1]);
recorder.dispose();

final changes = LxTest.captureChanges(() => counter.value = 2);
expect(changes.single.nextValue, 2);
```

`LxTest.record`, `captureChanges`, `valuesDuring` and `disposeAll` are pure
Dart and work in any test runner.

## API Map

| Area | Types | Import |
| :--- | :--- | :--- |
| Reactivity core | `LxSignal`, `LxComputed`, `LxBatch`, `LxReadable` | `package:logixa_state/core.dart` |
| Async | `LxAsyncSignal`, `LxAsyncState` (Loading/Data/Error), `LxQuery` | `core.dart` |
| Reducer pipeline | `LxBloc`, `LxBlocMixin`, `LxTransition`, `LxMiddleware` | `core.dart` |
| Collections & history | `LxItems`, `LxHistory`, `LxSignalFamily` | `core.dart` |
| Store lifecycle | `LxStore`, `LxDisposable`, `autoDispose` | `core.dart` |
| Observability | `LxStateEngine`, `LxStateObserver`, `LxStateChange`, `LxDevTools` | `core.dart` |
| Persistence | `LxPersist`, `LxPersistStore`, `LxMemoryPersistStore` | `core.dart` |
| Effects & testing | `LxEffect`, `LxTest`, `LxRecorder`, `LxNotification` | `core.dart` |
| Commands | `LxCommand`, `LxCommandVoid`, `LxCommandState` (Idle/Running/Success/Failure) | `core.dart` |
| Localization | `LxI18n`, `LxTranslations`, `LxLocale` | `core.dart` |
| Localization (Flutter) | `LxI18nScope`, `LxTranslate`, `LxText`, `context.tr` | `package:logixa_state/logixa_state.dart` |
| Flutter bindings | `LxScope`, `LxProvider`, `LxMultiScope`, `LxWatch`, `LxSelector`, `LxAsyncBuilder`, `LxConsumer`, `LxListener`, `context.select` | `package:logixa_state/logixa_state.dart` |

<!-- LOGIXA:ECOSYSTEM -->
## Part of the Logixa ecosystem

Every Logixa package is **standalone by default** — adopt only what you
need. They are also designed to compose: no package depends on another,
so you can mix and match freely without version lock-in.

| Package | Use it for |
| :--- | :--- |
| [`logixa_design_system`](https://pub.dev/packages/logixa_design_system) | UI kit, theming and ERP widgets |
| **`logixa_state`** (this package) | Signals, BLoC, commands and Arabic i18n |
| [`logixa_db_sync`](https://pub.dev/packages/logixa_db_sync) | Offline-first SQLite to Supabase sync |
| [`logixa_math`](https://pub.dev/packages/logixa_math) | ERP, payroll, finance and geodesy math |
| [`logixa_logger`](https://pub.dev/packages/logixa_logger) | Structured, privacy-redacting telemetry |
| [`logixa_router`](https://pub.dev/packages/logixa_router) | Typed pure-Dart routing and navigation |
| [`logixa_cli`](https://pub.dev/packages/logixa_cli) | Developer CLI: diagnostics, compatibility and codegen |
| [`logixa_ecosystem`](https://pub.dev/packages/logixa_ecosystem) | Integration guide and verification suite |

Integrations are opt-in and live in the host app, not in the libraries:
bridge `logixa_state` to `logixa_logger` through `LxStateEngine.observer`,
and feed `logixa_db_sync` (`SyncTelemetry.onEvent` / `SyncConfig.logger`),
`logixa_math` (`LxMathTelemetry.onEvent`) and `logixa_router`
(route/guard events) into `logixa_logger` with `LxTelemetryBridge`. See the
[ecosystem guide](https://github.com/Mostafa-Falcon/logixa_ecosystem#readme)
for end-to-end wiring, including the `LogPipeline.minLevel` gotcha that
silently drops `debug` records.

<!-- /LOGIXA:ECOSYSTEM -->

<!-- LOGIXA:FOOTER -->
## License & changelog

MIT — see the [LICENSE](LICENSE) file and the [CHANGELOG](CHANGELOG.md) for release history.

## Credits

Developed by **Logixa Digital Systems** — Lead Architect:
Eng. Mostafa Mousa (أبو رحيم / Abu Raheem).

- **Official showcase**: [logixa-ds.vercel.app](https://logixa-ds.vercel.app/)
- **pub.dev**: [pub.dev/packages/logixa_state](https://pub.dev/packages/logixa_state)
- **Source**: [github.com/Mostafa-Falcon/logixa_state](https://github.com/Mostafa-Falcon/logixa_state)

<!-- /LOGIXA:FOOTER -->
