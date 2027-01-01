/// Reactive state core for `logixa_state` — pure Dart, zero Flutter imports.
///
/// Every file reachable from this library imports only `dart:*` and
/// `package:meta`, so the core compiles and runs in plain Dart (tests, CLIs,
/// servers, isolates) and in Flutter apps alike. A test enforces this: no
/// `package:flutter` import may appear anywhere in the `src/core` or
/// `src/i18n` trees.
///
/// Note on packaging: because `logixa_state` also ships Flutter widget
/// bindings, its `pubspec.yaml` declares the `flutter` SDK dependency, so
/// `pub get` still requires the Flutter SDK to be installed. The widget-free
/// core is what makes the package usable from Dart code inside a Flutter
/// project (or a Flutter-enabled toolchain) without touching `WidgetsBinding`.
library;

export 'src/core/lx_async.dart';
export 'src/core/lx_bloc.dart';
export 'src/core/lx_bootstrap.dart';
export 'src/core/lx_collections.dart';
export 'src/core/lx_command.dart';
export 'src/core/lx_devtools.dart';
export 'src/core/lx_disposable.dart';
export 'src/core/lx_effect.dart';
export 'src/core/lx_observer.dart';
export 'src/core/lx_persist.dart';
export 'src/core/lx_query.dart';
export 'src/core/lx_reactive.dart'
    show
        LxBatch,
        LxComputed,
        LxDependencyTracker,
        LxEquality,
        LxListenable,
        LxReadable,
        LxSignal,
        LxVoidCallback,
        LxWritable,
        lxUntracked;
export 'src/core/lx_test.dart';
