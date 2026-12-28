import 'package:meta/meta.dart';

/// Immutable BCP-47 locale identifier such as `en`, `en-US`, `ar-EG`.
///
/// Normalizes casing: language is lowercase, script is title-case, region is
/// uppercase. Use [LxLocale.of] to parse a compact string safely.
@immutable
class LxLocale {
  /// Creates a locale from explicit parts.
  const LxLocale(this.languageCode, [this.regionCode, this.scriptCode]);

  /// Parses `"ar-EG"`, `"zh-Hans-CN"`, `"en"` into an [LxLocale].
  ///
  /// Returns `null` for empty input.
  static LxLocale? of(String code) {
    final parts = code.replaceAll('_', '-').split('-');
    if (parts.isEmpty || parts.first.isEmpty) return null;
    final language = parts.first.toLowerCase();
    String? script;
    String? region;
    for (final part in parts.skip(1)) {
      if (part.length == 4) {
        script = '${part[0].toUpperCase()}${part.substring(1).toLowerCase()}';
      } else if (part.length == 2 || part.length == 3) {
        region = part.toUpperCase();
      }
    }
    return LxLocale(language, region, script);
  }

  /// ISO-639 language code in lowercase (`ar`, `en`).
  final String languageCode;

  /// Region/territory code in uppercase (`EG`, `US`), if any.
  final String? regionCode;

  /// Script code in title case (`Hans`), if any.
  final String? scriptCode;

  /// Canonical BCP-47 tag (`ar-EG`).
  String get code => <String>[
    languageCode,
    ?scriptCode,
    ?regionCode,
  ].join('-');

  /// Whether two locales share the same canonical [code].
  bool sameAs(LxLocale other) => code == other.code;

  /// English locale.
  static const LxLocale en = LxLocale('en');

  /// Arabic locale.
  static const LxLocale ar = LxLocale('ar');

  @override
  bool operator ==(Object other) => other is LxLocale && code == other.code;

  @override
  int get hashCode => code.hashCode;

  @override
  String toString() => code;
}
