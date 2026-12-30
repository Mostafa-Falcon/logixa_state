import 'package:logixa_state/src/core/lx_reactive.dart';
import 'package:logixa_state/src/i18n/lx_locale.dart';
import 'package:logixa_state/src/i18n/lx_translations.dart';

/// Reactive localization controller with locale switching, fallback and
/// `LxReadable` access so widgets and computed values rebuild on locale change.
///
/// ```dart
/// final i18n = LxI18n(
///   translations: appTranslations,
///   defaultLocale: const LxLocale('en'),
///   supportedLocales: const [LxLocale('en'), LxLocale('ar')],
///   fallbackLocale: const LxLocale('en'),
/// );
///
/// i18n.setLocale(const LxLocale('ar'));
/// i18n.t('greet', {'name': 'Mostafa'}); // مرحباً Mostafa!
/// ```
class LxI18n {
  /// Creates a localization controller.
  LxI18n({
    required LxTranslations translations,
    LxLocale? defaultLocale,
    List<LxLocale>? supportedLocales,
    this.fallbackLocale,
    this.onMissingKey,
  }) : _translations = translations,
       _supportedLocales = List.unmodifiable(
         supportedLocales ?? const <LxLocale>[],
       ),
       _locale = LxSignal<LxLocale>(
         defaultLocale ?? LxLocale.en,
         debugLabel: 'LxI18n.locale',
       );

  LxTranslations _translations;
  final List<LxLocale> _supportedLocales;
  final LxSignal<LxLocale> _locale;

  /// Locale whose messages back missing keys in the active locale.
  final LxLocale? fallbackLocale;

  /// Optional hook invoked when [t] misses a key in every catalogue.
  final void Function(LxLocale locale, String key)? onMissingKey;

  /// Reactive locale signal (for `LxWatch`, `LxComputed` or `LxSelector`).
  LxSignal<LxLocale> get localeSignal => _locale;

  /// Locales the app declares as supported.
  List<LxLocale> get supportedLocales => _supportedLocales;

  /// Currently active locale.
  LxLocale get locale => _locale.peek();

  /// Current translations catalogue.
  LxTranslations get translations => _translations;

  /// Replaces the catalogue (e.g. after a remote sync) and notifies readers.
  void setTranslations(LxTranslations value) {
    _translations = value;
    _locale.notifyListeners();
  }

  /// Switches the active locale.
  ///
  /// When [supportedLocales] is non-empty, unknown locales throw
  /// [ArgumentError] to surface wiring mistakes early.
  void setLocale(LxLocale next) {
    if (_supportedLocales.isNotEmpty && !_supportedLocales.any(next.sameAs)) {
      throw ArgumentError.value(
        next.code,
        'next',
        'Locale is not in supportedLocales '
            '(${_supportedLocales.map((l) => l.code).join(', ')})',
      );
    }
    _locale.value = next;
  }

  /// Switches the active locale and returns `true` when the locale changed.
  ///
  /// Unlike [setLocale], an unsupported locale is ignored (returns `false`)
  /// instead of throwing, so callers such as system-locale observers can pass
  /// whatever the OS reports without pre-filtering.
  bool trySetLocale(LxLocale next) {
    if (_supportedLocales.isNotEmpty && !_supportedLocales.any(next.sameAs)) {
      return false;
    }
    if (_locale.peek().sameAs(next)) return false;
    _locale.value = next;
    return true;
  }

  /// Translates [key] with [args] using the current locale.
  ///
  /// Reads the locale reactively, so calling [t] inside an `LxWatch` builder
  /// or `LxComputed` automatically rebuilds when the locale changes.
  String t(String key, [Map<String, Object?> args = const {}]) {
    final active = _locale.value;
    final primary = _translations.lookup(active, key);
    if (primary != null) {
      return _translations.translate(active, key, args);
    }
    final fallback = fallbackLocale;
    if (fallback != null) {
      final secondary = _translations.lookup(fallback, key);
      if (secondary != null) {
        return _translations.translate(fallback, key, args);
      }
    }
    onMissingKey?.call(active, key);
    LxTranslations.onMissingKey?.call(active, key);
    return key;
  }

  /// BCP-47 code of the language for the active locale (`ar-EG` -> `ar`).
  String get languageCode => _locale.peek().languageCode;

  /// BCP-47 tag of the active locale (`ar-EG`, `en-US`).
  String get localeCode => _locale.peek().code;

  /// Whether the active locale reads right-to-left (`ar`, `he`, `fa`, `ur`).
  bool get isRtl => rtlLanguages.contains(languageCode);

  /// Language codes that are written right-to-left.
  static const Set<String> rtlLanguages = <String>{
    'ar',
    'arc',
    'ckb',
    'dv',
    'fa',
    'he',
    'iw',
    'ks',
    'ku',
    'ps',
    'sd',
    'ug',
    'ur',
    'yi',
  };

  /// Resolves the startup locale from the OS hint list.
  ///
  /// The first entry whose [LxLocale.code] (full tag) or language code matches
  /// a supported locale wins: `ar-EG` prefers `ar-EG` then any `ar*` entry.
  /// Falls back to [LxLocale.en] when nothing matches, without throwing.
  static LxLocale resolveSystemLocale(
    List<LxLocale> deviceLocales,
    List<LxLocale> supported,
  ) {
    for (final device in deviceLocales) {
      // Exact tag match wins first (e.g. `ar-EG` over `ar-SA`).
      for (final candidate in supported) {
        if (candidate.sameAs(device)) return candidate;
      }
      // Then any supported locale sharing the language code.
      for (final candidate in supported) {
        if (candidate.languageCode == device.languageCode) return candidate;
      }
    }
    return LxLocale.en;
  }
}
