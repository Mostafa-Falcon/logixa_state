import 'package:flutter/widgets.dart';

import 'package:logixa_state/src/flutter/lx_watch.dart';
import 'package:logixa_state/src/i18n/lx_i18n.dart';

/// Signature of a translation lookup passed to [LxTranslate].
typedef LxTranslateFn =
    String Function(
      String key, [
      Map<String, Object?> args,
    ]);

/// Provides an [LxI18n] controller to the widget subtree.
///
/// Wrap your app once — typically right above `MaterialApp` or the screen —
/// and translate anywhere with `context.tr('key')` or [LxTranslate].
class LxI18nScope extends InheritedWidget {
  /// Wraps [child] with an [LxI18n] controller.
  const LxI18nScope({
    required this.i18n,
    required super.child,
    super.key,
  });

  /// The localization controller exposed to descendants.
  final LxI18n i18n;

  /// Returns the nearest [LxI18n] ancestor, throwing a readable [FlutterError]
  /// when missing.
  static LxI18n of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LxI18nScope>();
    if (scope == null) {
      throw FlutterError.fromParts(<DiagnosticsNode>[
        ErrorSummary('No LxI18nScope found in widget ancestry.'),
        ErrorDescription(
          'Wrap your app (or the screen) with LxI18nScope(i18n: ...).',
        ),
      ]);
    }
    return scope.i18n;
  }

  /// Returns the nearest [LxI18n], or `null` when absent.
  static LxI18n? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LxI18nScope>()?.i18n;

  @override
  bool updateShouldNotify(covariant LxI18nScope oldWidget) =>
      !identical(oldWidget.i18n, i18n);
}

/// One-line shortcuts so any `BuildContext` can translate.
extension LxI18nContextX on BuildContext {
  /// Translates [key] using the nearest [LxI18nScope].
  ///
  /// Inside an `LxWatch` builder the read is tracked, so the widget rebuilds
  /// when the locale changes.
  String tr(String key, [Map<String, Object?> args = const {}]) =>
      LxI18nScope.of(this).t(key, args);
}

/// Reactive translation builder — rebuilds only this subtree when the active
/// locale or the translation catalogue changes.
///
/// ```dart
/// LxTranslate(
///   (context, t) => Text(t('greet', {'name': 'Mostafa'})),
/// );
/// ```
class LxTranslate extends StatelessWidget {
  /// Creates a reactive translation widget from [builder].
  const LxTranslate(this.builder, {super.key});

  /// Builds the widget from `(context, t)`.
  final Widget Function(BuildContext context, LxTranslateFn t) builder;

  @override
  Widget build(BuildContext context) {
    final i18n = LxI18nScope.of(context);
    return LxWatch(
      (context) => builder(
        context,
        i18n.t,
      ),
    );
  }
}

/// Reactive plain-text translation of a single [key].
///
/// ```dart
/// const LxText('greet', args: {'name': 'Mostafa'});
/// ```
class LxText extends StatelessWidget {
  /// Creates a translated text body.
  const LxText(
    this.messageKey, {
    this.args = const {},
    this.textAlign,
    this.style,
    this.maxLines,
    this.overflow,
    super.key,
  });

  /// Key looked up in the active [LxI18n].
  final String messageKey;

  /// Placeholder arguments for the message.
  final Map<String, Object?> args;

  /// Forwarded to `Text`.
  final TextAlign? textAlign;

  /// Forwarded to `Text`.
  final TextStyle? style;

  /// Forwarded to `Text`.
  final int? maxLines;

  /// Forwarded to `Text`.
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) => LxWatch(
    (context) => Text(
      LxI18nScope.of(context).t(messageKey, args),
      textAlign: textAlign,
      style: style,
      maxLines: maxLines,
      overflow: overflow,
    ),
  );
}
