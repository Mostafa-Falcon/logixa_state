# logixa_state

Predictable, scoped reactive state management for Dart & Flutter from **Logixa Digital Systems**.

`logixa_state` combines **GetX-style zero-boilerplate atomic reactivity** (`LxSignal`, `LxComputed`, `LxWatch`) with **BLoC-style predictability, tree-scoped lifecycles, and global observability** (`LxScope`, `LxAsyncSignal`, `LxSelector`, `LxStateObserver`) — without global mutable singletons (`Get.put`) and without routing/dialog/HTTP bloat.

## Why `logixa_state`?

| Concern | GetX | BLoC | `logixa_state` |
| :--- | :--- | :--- | :--- |
| Boilerplate | Very low | High (events + states) | **Low** (`LxStore` + `signal`) |
| Dependency scoping | Global mutable map by default | `BlocProvider` tree-scoped | **`LxScope` tree-scoped** |
| Granular UI rebuilds | `Obx` (easy, global risk) | `BlocSelector` | **`LxWatch` & `LxSelector`** |
| Async race safety | Manual | Transformers (`restartable`) | **Built-in `LxAsyncSignal`** |
| Global audit trail | Minimal | `BlocObserver` | **`LxStateObserver` + logger hook** |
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

### 3. Wire Global Audit Logging (Optional `logixa_logger` bridge)

```dart
LxStateEngine.observer = LxCallbackStateObserver((event, data, {error, stackTrace}) {
  if (error != null) {
    logger.error(event, context: data, error: error, stackTrace: stackTrace);
  } else {
    logger.debug(event, context: data);
  }
});
```

## Like it? Get in touch

If `logixa_state` helps your project, please give the package a **like on pub.dev** — it supports the team and helps other developers find it.

- **Like on pub.dev**: [pub.dev/packages/logixa_state](https://pub.dev/packages/logixa_state)
- **Comments, issues or ideas**: [github.com/Mostafa-Falcon/logixa_state/issues](https://github.com/Mostafa-Falcon/logixa_state/issues)
- **Contact the team**: [logixa-ds.vercel.app](https://logixa-ds.vercel.app/)

Feedback is always welcome — report a bug, request a feature, or tell us how you use the package.

