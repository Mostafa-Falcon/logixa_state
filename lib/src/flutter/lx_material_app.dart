/// `LxMaterialApp` — the standard Logixa application shell.
///
/// Replaces the hand-written `GetMaterialApp` boot boilerplate (title, theme,
/// locale, delegates, builder) with one widget that wires together:
///
/// * `LxI18n` — reactive locale and text direction on the widget tree.
/// * `LxThemeBinding` — a theme controller projected to `ThemeMode`.
/// * SDK localization delegates — always the `flutter/material.dart` brand
///   (`GlobalMaterialLocalizations` and friends) so `ar-EG` never loses its
///   delegate on Flutter 3.50+ while the UI still builds from
///   `package:flutter/material.dart`.
/// * `builder` hook — typically a breakpoints wrapper built on top of the
///   host app's responsive layer.
library;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:logixa_state/src/flutter/lx_i18n_scope.dart';
import 'package:logixa_state/src/flutter/lx_theme_binding.dart';
import 'package:logixa_state/src/i18n/lx_i18n.dart';
import 'package:logixa_state/src/i18n/lx_locale.dart';

/// Signature of the app-shell `builder` callback: receives the localized
/// context and the navigated child, returns the wrapped child.
typedef LxAppBuilder = Widget Function(BuildContext context, Widget child);

/// Standard Logixa `MaterialApp` shell.
///
/// A `MaterialApp` that reads its runtime configuration from live Logixa
/// state: the locale and text direction come from [i18n], and the light/dark
/// mode follows [themeBinding] when supplied. The SDK `Global*Localizations`
/// delegates are installed automatically.
///
/// ```dart
/// LxMaterialApp(
///   title: 'TEMO STORE ERP',
///   theme: AppTheme.light(),
///   darkTheme: AppTheme.dark(),
///   themeBinding: LxThemeBinding(
///     isDark: () => themeController.isDark,
///     setDark: themeController.setDark,
///     listen: themeController.addListener,
///     unlisten: themeController.removeListener,
///   ),
///   i18n: i18n,
///   home: const HomePage(),
/// );
/// ```
///
/// Navigation stays outside the shell: apps choose `home` / `routes` here or
/// host an `LxRouter` through its Flutter adapter.
class LxMaterialApp extends StatefulWidget {
  /// Creates the app shell.
  const LxMaterialApp({
    required this.title,
    required this.i18n,
    this.theme,
    this.darkTheme,
    this.themeBinding,
    this.themeMode,
    this.routes,
    this.home,
    this.initialRoute,
    this.onGenerateRoute,
    this.onGenerateInitialRoutes,
    this.onUnknownRoute,
    this.onGenerateTitle,
    this.debugShowCheckedModeBanner = false,
    this.builder,
    this.localeListResolutionCallback,
    this.localeResolutionCallback,
    this.supportedLocales = const <Locale>[],
    this.localizationsDelegates,
    this.showPerformanceOverlay = false,
    this.checkerboardRasterCacheImages = false,
    this.checkerboardOffscreenLayers = false,
    this.showSemanticsDebugger = false,
    this.scrollBehavior,
    this.restorationScopeId,
    this.applyLocaleDirection = true,
    super.key,
  });

  /// Application title shown by the OS task switcher.
  final String title;

  /// Reactive localization controller.
  final LxI18n i18n;

  /// Light theme.
  final ThemeData? theme;

  /// Dark theme.
  final ThemeData? darkTheme;

  /// Optional theme controller binding; when absent [themeMode] is used.
  final LxThemeBinding? themeBinding;

  /// Fallback [ThemeMode] when no [themeBinding] is supplied.
  final ThemeMode? themeMode;

  /// Plain route table forwarded to `MaterialApp.routes`.
  final Map<String, WidgetBuilder>? routes;

  /// Root screen when [routes] is not used.
  final Widget? home;

  /// Initial named route.
  final String? initialRoute;

  /// Custom route builder forwarded to `MaterialApp.onGenerateRoute`.
  final RouteFactory? onGenerateRoute;

  /// Custom initial route stack builder.
  final InitialRouteListFactory? onGenerateInitialRoutes;

  /// Fallback route builder for unknown routes.
  final RouteFactory? onUnknownRoute;

  /// Title builder callback.
  final GenerateAppTitle? onGenerateTitle;

  /// Whether the debug banner is shown.
  final bool debugShowCheckedModeBanner;

  /// Shell-level builder wrapping the navigator child.
  final LxAppBuilder? builder;

  /// Locale list resolution callback (system + supported -> chosen locale).
  final LocaleListResolutionCallback? localeListResolutionCallback;

  /// Single-locale resolution callback.
  final LocaleResolutionCallback? localeResolutionCallback;

  /// Locales the app supports. When empty, derived from [i18n]; when that is
  /// empty too, the Logixa default `[ar-EG, en-US]` is used.
  final List<Locale> supportedLocales;

  /// Overrides the default SDK localization delegates.
  final Iterable<LocalizationsDelegate<dynamic>>? localizationsDelegates;

  /// Enables the performance overlay debug flag.
  final bool showPerformanceOverlay;

  /// Enables raster cache checkerboard debug flag.
  final bool checkerboardRasterCacheImages;

  /// Enables offscreen layer checkerboard debug flag.
  final bool checkerboardOffscreenLayers;

  /// Enables the semantics debugger.
  final bool showSemanticsDebugger;

  /// Custom scroll behaviour.
  final ScrollBehavior? scrollBehavior;

  /// Restoration scope id forwarded to `MaterialApp`.
  final String? restorationScopeId;

  /// When `true`, the shell applies the active [LxI18n] direction (RTL for
  /// Arabic) and re-renders when the locale changes.
  final bool applyLocaleDirection;

  @override
  State<LxMaterialApp> createState() => _LxMaterialAppState();
}

class _LxMaterialAppState extends State<LxMaterialApp> {
  bool _localeRebuildArmed = false;

  @override
  void initState() {
    super.initState();
    widget.i18n.localeSignal.addListener(_onLocaleChanged);
  }

  @override
  void didUpdateWidget(covariant LxMaterialApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.i18n, widget.i18n)) {
      oldWidget.i18n.localeSignal.removeListener(_onLocaleChanged);
      widget.i18n.localeSignal.addListener(_onLocaleChanged);
    }
  }

  @override
  void dispose() {
    widget.i18n.localeSignal.removeListener(_onLocaleChanged);
    super.dispose();
  }

  /// Rebuilds the `MaterialApp` when the locale signal changes. The armed
  /// flag coalesces duplicate notifications into one rebuild.
  void _onLocaleChanged() {
    if (!mounted || _localeRebuildArmed) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      _localeRebuildArmed = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _localeRebuildArmed = false;
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  List<Locale> _supportedLocales() {
    if (widget.supportedLocales.isNotEmpty) return widget.supportedLocales;
    final fromI18n = widget.i18n.supportedLocales;
    if (fromI18n.isNotEmpty) {
      return <Locale>[for (final locale in fromI18n) _toLocale(locale)];
    }
    return const <Locale>[Locale('ar', 'EG'), Locale('en', 'US')];
  }

  Locale _toLocale(LxLocale locale) =>
      Locale(locale.languageCode, locale.regionCode);

  /// Default delegates: the `flutter/material.dart` brand.
  ///
  /// Flutter 3.50 deprecated these in favour of the standalone `material_ui` /
  /// `cupertino_ui` packages. Keeping the SDK delegates here is deliberate:
  /// this shell builds its UI from `package:flutter/material.dart`, whose
  /// widgets look up the SDK `MaterialLocalizations` type. The standalone
  /// delegates register a different type and leave `ar-EG` without support
  /// (Tooltip and dialog lookups crash). Migrate together with the whole UI.
  List<LocalizationsDelegate<dynamic>> _defaultDelegates() {
    return const <LocalizationsDelegate<dynamic>>[
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final binding = widget.themeBinding;
    final locale = widget.i18n.localeSignal.value;
    final direction = widget.applyLocaleDirection
        ? (widget.i18n.isRtl ? TextDirection.rtl : TextDirection.ltr)
        : null;

    final app = MaterialApp(
      title: widget.title,
      debugShowCheckedModeBanner: widget.debugShowCheckedModeBanner,
      theme: widget.theme,
      darkTheme: widget.darkTheme,
      themeMode: binding?.themeMode ?? widget.themeMode ?? ThemeMode.system,
      locale: _toLocale(locale),
      supportedLocales: _supportedLocales(),
      localizationsDelegates:
          widget.localizationsDelegates ?? _defaultDelegates(),
      routes: widget.routes ?? const <String, WidgetBuilder>{},
      home: widget.home,
      initialRoute: widget.initialRoute,
      onGenerateRoute: widget.onGenerateRoute,
      onGenerateInitialRoutes: widget.onGenerateInitialRoutes,
      onUnknownRoute: widget.onUnknownRoute,
      onGenerateTitle: widget.onGenerateTitle,
      localeListResolutionCallback: widget.localeListResolutionCallback,
      localeResolutionCallback: widget.localeResolutionCallback,
      showPerformanceOverlay: widget.showPerformanceOverlay,
      checkerboardRasterCacheImages: widget.checkerboardRasterCacheImages,
      checkerboardOffscreenLayers: widget.checkerboardOffscreenLayers,
      showSemanticsDebugger: widget.showSemanticsDebugger,
      scrollBehavior: widget.scrollBehavior,
      restorationScopeId: widget.restorationScopeId,
      builder: (context, child) {
        final inner = child ?? const SizedBox.shrink();
        final wrapped = widget.builder == null
            ? inner
            : widget.builder!(context, inner);
        return direction == null
            ? wrapped
            : Directionality(textDirection: direction, child: wrapped);
      },
    );

    return LxI18nScope(i18n: widget.i18n, child: app);
  }
}
