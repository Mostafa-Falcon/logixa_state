/// Typed `ThemeMode` projection of a theme controller for the Logixa app shell.
///
/// `logixa_state` deliberately does not depend on `logixa_design_system`
/// (independence rule), so [LxThemeBinding] accepts callbacks rather than a
/// concrete theme controller type. The canonical wiring for `LxThemeController`
/// lives in the integration suite:
///
/// ```dart
/// LxThemeBinding(
///   isDark: () => themeController.isDark,
///   setDark: themeController.setDark,
///   listen: themeController.addListener,
///   unlisten: themeController.removeListener,
/// )
/// ```
library;

import 'package:flutter/material.dart';

/// The subset of a theme controller the app shell needs, expressed as plain
/// callbacks so any theme manager (or a test double) can drive it.
@immutable
class LxThemeBinding {
  /// Creates a binding from callbacks.
  ///
  /// [listen] and [unlisten] wire change notifications; when omitted the
  /// binding is static (the app still rebuilds when one of the other
  /// constructor arguments changes).
  const LxThemeBinding({
    required this.isDark,
    this.setDark,
    this.listen,
    this.unlisten,
  });

  /// Whether the dark variant is active.
  final bool Function() isDark;

  /// Applies a new brightness choice. When `null` the binding is read-only:
  /// the shell still follows [listen] notifications, but exposes no
  /// programmatic toggle.
  final void Function(bool isDark)? setDark;

  /// Registers a change listener on the underlying controller.
  final void Function(VoidCallback listener)? listen;

  /// Removes a previously registered change listener.
  final void Function(VoidCallback listener)? unlisten;

  /// Projection to Flutter's `ThemeMode`.
  ThemeMode get themeMode => isDark() ? ThemeMode.dark : ThemeMode.light;
}
