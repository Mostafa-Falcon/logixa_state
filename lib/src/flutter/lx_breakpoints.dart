/// Breakpoints for the Logixa app shell.
///
/// Mirrors the `responsive_framework` ranges the TEMO STORE ERP shell already
/// uses (`MOBILE`, `TABLET`, `DESKTOP`, `WIDE`) so an app can drop the
/// dependency and keep the same layout checks through [LxBreakpoints] and
/// [LxBreakpointScope].
library;

import 'package:flutter/widgets.dart';

/// Immutable half-open range `[start, end)` tagged with a layout [name].
@immutable
class LxBreakpoint {
  /// Creates a breakpoint covering `[start, end)` with a diagnostic [name].
  const LxBreakpoint({
    required this.start,
    required this.end,
    required this.name,
  });

  /// Inclusive lower bound in logical pixels.
  final double start;

  /// Exclusive upper bound in logical pixels. Use `double.infinity` for an
  /// open-ended final band.
  final double end;

  /// Layout name such as `MOBILE` or `DESKTOP`.
  final String name;

  /// Whether [width] falls inside this half-open range.
  bool matches(double width) => width >= start && width < end;

  @override
  String toString() => 'LxBreakpoint($name: $start..$end)';
}

/// Default layout names matching the `responsive_framework` constants so
/// existing UI checks keep working.
abstract final class LxBreakpointNames {
  /// Phones and narrow windows.
  static const String mobile = 'MOBILE';

  /// Small tablets and split-screen panes.
  static const String tablet = 'TABLET';

  /// Standard desktop windows.
  static const String desktop = 'DESKTOP';

  /// Large monitors and ultra-wide windows.
  static const String wide = 'WIDE';
}

/// Default viewport bands used by [LxBreakpoints].
///
/// Ranges are contiguous and half-open: `[0, 600)` is mobile, `[600, 900)`
/// tablet, `[900, 1400)` desktop and `[1400, infinity)` wide. The continuity
/// matters because [LxBreakpoint.matches] is `start <= width < end` — a gap
/// would make [LxBreakpoints.of] return `null` for widths inside it.
const List<LxBreakpoint> lxDefaultBreakpoints = <LxBreakpoint>[
  LxBreakpoint(start: 0, end: 600, name: LxBreakpointNames.mobile),
  LxBreakpoint(start: 600, end: 900, name: LxBreakpointNames.tablet),
  LxBreakpoint(start: 900, end: 1400, name: LxBreakpointNames.desktop),
  LxBreakpoint(start: 1400, end: double.infinity, name: LxBreakpointNames.wide),
];

/// Resolves the active [LxBreakpoint] for a viewport width against the
/// defaults or a custom configuration.
///
/// ```dart
/// LxBreakpointScope(
///   breakpoints: lxDefaultBreakpoints,
///   child: LxMaterialApp(
///     ...
///     builder: (context, child) => LxBreakpoints.wrap(context, child),
///   ),
/// );
/// ```
abstract final class LxBreakpoints {
  /// Returns the breakpoint containing [width], or `null` when no configured
  /// range matches.
  static LxBreakpoint? of(
    double width, {
    List<LxBreakpoint> breakpoints = lxDefaultBreakpoints,
  }) {
    for (final breakpoint in breakpoints) {
      if (breakpoint.matches(width)) return breakpoint;
    }
    return null;
  }

  /// Returns the active breakpoint for [context]'s viewport width.
  static LxBreakpoint? ofContext(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final custom = LxBreakpointScope.maybeOf(context);
    return of(width, breakpoints: custom ?? lxDefaultBreakpoints);
  }

  /// Returns the active layout name for [context], or `null` when unmatched.
  static String? nameOf(BuildContext context) => ofContext(context)?.name;

  /// Wraps [child] in a [LxBreakpointScope] exposing the breakpoints configured
  /// on the nearest scope (or the defaults) so screen code can call
  /// [ofContext] / [nameOf].
  static Widget wrap(
    BuildContext context,
    Widget child, {
    List<LxBreakpoint> breakpoints = lxDefaultBreakpoints,
  }) {
    final current = LxBreakpointScope.maybeOf(context);
    if (current != null) return child;
    return LxBreakpointScope(breakpoints: breakpoints, child: child);
  }
}

/// Exposes a breakpoint configuration to descendants.
class LxBreakpointScope extends InheritedWidget {
  /// Wraps [child] with [breakpoints].
  const LxBreakpointScope({
    required this.breakpoints,
    required super.child,
    super.key,
  });

  /// Configured viewport bands.
  final List<LxBreakpoint> breakpoints;

  /// Returns the nearest configuration, or `null` when absent.
  static List<LxBreakpoint>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<LxBreakpointScope>()
      ?.breakpoints;

  @override
  bool updateShouldNotify(covariant LxBreakpointScope oldWidget) =>
      !identical(oldWidget.breakpoints, breakpoints);
}
