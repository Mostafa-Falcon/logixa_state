# logixa_state

Predictable, scoped reactive state management for Dart & Flutter from **Logixa Digital Systems**.

`logixa_state` combines **GetX-style zero-boilerplate atomic reactivity** (`LxSignal`, `LxComputed`, `LxWatch`) with **BLoC-style predictability, tree-scoped lifecycles, and global observability** (`LxBloc`, `LxScope`, `LxAsyncSignal`, `LxSelector`, `LxStateObserver`) — without global mutable singletons (`Get.put`) and without routing/dialog/HTTP bloat.

## Why `logixa_state`?

| Concern | GetX | BLoC | `logixa_state` |
| :--- | :--- | :--- | :--- |
| Boilerplate | Very low | High (events + states + states) | **Low** (`LxStore` + `signal`) |
| Dependency scoping | Global mutable map by default | `BlocProvider` tree-scoped | **`LxScope` / `LxProvider` tree-scoped** |
| Granular UI rebuilds | `Obx` (easy, global risk) | `BlocSelector` | **`LxWatch` & `LxSelector`** |
| Async race safety | Manual | Transformers (`restartable`) | **Built-in `LxAsyncSignal` + `LxQuery`** |
| Reducer pipeline | Not available | `on<Event>` handlers | **`LxBloc` reducer + middleware chain** |
| Global audit trail | Minimal | `BlocObserver` | **`LxStateObserver` + logger hook** |
| Undo / redo | Manual | Manual | **`LxHistory` built-in** |
| Localization / i18n | Third-party (`.tr`) | Third-party | **`LxI18n` + `LxTranslations` built-in** |
| Command lifecycle | Manual flags | Manual flags | **`LxCommand` / `LxCommandVoid` built-in** |
| Pure Dart testability | Partial | Full | **Full (`package:logixa_state/core.dart`)** |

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
it to the store's `autoDispose`, so `store.state`, `store.value`, `store`
`dispatch(action)` and `store.transitions` work out of the box.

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
  child: const Directionality(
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
LxWatch.builder((context) => switch (store.search.value) {
  LxCommandRunning() => const CircularProgressIndicator(),
  LxCommandFailure(:final error) => Text('\$error'),
  LxCommandSuccess(:final result) => UserList(result),
  LxCommandIdle() => const SizedBox.shrink(),
});
```

- `run` never throws: failures are captured into `LxCommandFailure` and
  reported through `LxStateEngine` observers (with `debugLabel`).
- `cancel()` / `dispose()` supersede an in-flight run; its late result is
  discarded instead of overwriting newer state.
- `restrict: false` allows overlapping runs where only the newest wins.
- `LxCommand<T, A>` takes typed arguments, `LxCommandVoid<T>` takes none.

### 9. Flutter helpers

- `LxAsyncBuilder<T>` — renders `LxAsyncState<T>` loading/data/error without
  manual flags.
- `LxConsumer<T>` — rebuilds on a provided store while reading signals directly.
- `LxListener` — invokes a callback on every change without rebuilding the child
  (snackbars, navigation, analytics).
- `LxScope(lazy: true)` / `LxProvider` — defer store creation until first lookup.
- `LxSelector<T, R>` — rebuilds only when the selected slice changes.

### 10. Wire Global Audit Logging (Optional `logixa_logger` bridge)

```dart
LxStateEngine.observer = LxCallbackStateObserver((event, data, {error, stackTrace}) {
  if (error != null) {
    logger.error(event, context: data, error: error, stackTrace: stackTrace);
  } else {
    logger.debug(event, context: data);
  }
});
```

## API Map

| Area | Types | Import |
| :--- | :--- | :--- |
| Reactivity core | `LxSignal`, `LxComputed`, `LxBatch`, `LxReadable` | `package:logixa_state/core.dart` |
| Async | `LxAsyncSignal`, `LxAsyncState` (Loading/Data/Error), `LxQuery` | `core.dart` |
| Reducer pipeline | `LxBloc`, `LxBlocMixin`, `LxTransition`, `LxMiddleware` | `core.dart` |
| Collections & history | `LxItems`, `LxHistory`, `LxSignalFamily` | `core.dart` |
| Store lifecycle | `LxStore`, `LxDisposable`, `autoDispose` | `core.dart` |
| Observability | `LxStateEngine`, `LxStateObserver`, `LxStateChange` | `core.dart` |
| Commands | `LxCommand`, `LxCommandVoid`, `LxCommandState` (Idle/Running/Success/Failure) | `core.dart` |
| Localization | `LxI18n`, `LxTranslations`, `LxLocale` | `core.dart` |
| Localization (Flutter) | `LxI18nScope`, `LxTranslate`, `LxText`, `context.tr` | `package:logixa_state/logixa_state.dart` |
| Flutter bindings | `LxScope`, `LxProvider`, `LxMultiScope`, `LxWatch`, `LxSelector`, `LxAsyncBuilder`, `LxConsumer`, `LxListener` | `package:logixa_state/logixa_state.dart` |

## Like it? Get in touch

If `logixa_state` helps your project, please give the package a **like on pub.dev** — it supports the team and helps other developers find it.

- **Like on pub.dev**: [pub.dev/packages/logixa_state](https://pub.dev/packages/logixa_state)
- **Comments, issues or ideas**: [github.com/Mostafa-Falcon/logixa_state/issues](https://github.com/Mostafa-Falcon/logixa_state/issues)
- **Contact the team**: [logixa-ds.vercel.app](https://logixa-ds.vercel.app/)

Feedback is always welcome — report a bug, request a feature, or tell us how you use the package.
