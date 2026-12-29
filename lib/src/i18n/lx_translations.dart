import 'package:logixa_state/src/i18n/lx_locale.dart';
import 'package:meta/meta.dart';

/// A translation is either a template string or a builder receiving the args.
typedef LxTranslation = Object;

/// Signature for a function translation value.
typedef LxTranslationBuilder = String Function(Map<String, Object?> args);

/// Immutable catalogue of translations for one or more locales.
///
/// ```dart
/// final app = LxTranslations({
///   'en': {
///     'greet': 'Hello, {name}!',
///     'items':
///         '{count, plural, =0{No items} one{1 item} other{{count} items}}',
///   },
///   'ar': {
///     'greet': 'مرحباً {name}!',
///     'items': '{count, plural, =0{لا توجد عناصر} one{عنصر واحد} '
///         'other{{count} عناصر}}',
///   },
/// });
/// ```
@immutable
class LxTranslations {
  /// Creates a catalogue keyed by canonical locale code (`en`, `ar-EG`).
  ///
  /// The incoming maps are deep-copied into unmodifiable views at construction
  /// time, so mutating the caller's original maps after construction cannot
  /// change the catalogue, and the catalogue itself can never be mutated.
  ///
  /// The constructor is intentionally **not** `const`: a const constructor
  /// cannot defensively copy its arguments, which would let callers mutate the
  /// supposedly immutable catalogue through their own map reference.
  LxTranslations(Map<String, Map<String, LxTranslation>> messages)
    : messages = _freeze(messages);

  /// Raw locale -> messages map (deep unmodifiable).
  final Map<String, Map<String, LxTranslation>> messages;

  /// Deep-freezes [source] into a two-level unmodifiable view.
  static Map<String, Map<String, LxTranslation>> _freeze(
    Map<String, Map<String, LxTranslation>> source,
  ) {
    return Map<String, Map<String, LxTranslation>>.unmodifiable(
      <String, Map<String, LxTranslation>>{
        for (final entry in source.entries)
          entry.key: Map<String, LxTranslation>.unmodifiable(entry.value),
      },
    );
  }

  /// Adds a single-locale flat map to the catalogue.
  LxTranslations merge(String locale, Map<String, LxTranslation> entries) {
    final next = <String, Map<String, LxTranslation>>{
      for (final entry in messages.entries)
        entry.key: Map<String, LxTranslation>.of(entry.value),
    };
    next[locale] = {...?next[locale], ...entries};
    return LxTranslations(next);
  }

  /// Locales present in this catalogue.
  Iterable<String> get locales => messages.keys;

  /// Looks up [key] for [locale], falling back to the base language, then to
  /// [fallback] catalogue if supplied.
  LxTranslation? lookup(
    LxLocale locale,
    String key, {
    LxTranslations? fallback,
  }) {
    final exact = messages[locale.code] ?? messages[locale.languageCode];
    if (exact != null && exact.containsKey(key)) return exact[key];
    return fallback?.lookup(locale, key);
  }

  /// Formats a message for [locale] with [args].
  ///
  /// Returns `[key]` when the key is missing (visible in UI instead of a
  /// crash), and reports it through [onMissingKey] when provided.
  String translate(
    LxLocale locale,
    String key, [
    Map<String, Object?> args = const {},
    LxTranslations? fallback,
  ]) {
    final entry = lookup(locale, key, fallback: fallback);
    if (entry == null) {
      onMissingKey?.call(locale, key);
      return key;
    }
    if (entry is LxTranslationBuilder) return entry(args);
    if (entry is String) {
      return format(entry, args, language: locale.languageCode);
    }
    return entry.toString();
  }

  /// Hook invoked for missing keys (e.g. to log through `logixa_logger`).
  static void Function(LxLocale locale, String key)? onMissingKey;

  /// Formats [template] by resolving plural/select blocks and `{name}` tokens.
  static String format(
    String template,
    Map<String, Object?> args, {
    String language = 'en',
  }) {
    final buffer = StringBuffer();
    var index = 0;
    while (index < template.length) {
      final open = template.indexOf('{', index);
      if (open == -1) {
        buffer.write(template.substring(index));
        break;
      }
      buffer.write(template.substring(index, open));
      final close = _matchingBrace(template, open);
      if (close == -1) {
        // Unbalanced brace: emit the rest verbatim.
        buffer.write(template.substring(open));
        break;
      }
      final token = template.substring(open + 1, close);
      buffer.write(_resolveToken(token, args, language));
      index = close + 1;
    }
    return buffer.toString();
  }

  static int _matchingBrace(String source, int open) {
    var depth = 0;
    for (var i = open; i < source.length; i++) {
      final ch = source[i];
      if (ch == '{') depth++;
      if (ch == '}') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }

  static String _resolveToken(
    String token,
    Map<String, Object?> args,
    String language,
  ) {
    final parts = token.split(',');
    final name = parts.first.trim();
    if (parts.length >= 3) {
      final type = parts[1].trim();
      final raw = token.substring(token.indexOf(',') + 1);
      final body = raw.substring(raw.indexOf(',') + 1).trim();
      if (type == 'plural') return _plural(name, body, args, language);
      if (type == 'select') return _select(name, body, args);
    }
    final value = args[name];
    return value == null ? '' : value.toString();
  }

  static String _plural(
    String name,
    String body,
    Map<String, Object?> args,
    String language,
  ) {
    final value = args[name];
    final number = value is num ? value : num.tryParse('$value') ?? 0;
    final matches = _parseBranches(body);
    final category = _pluralCategory(number, language);
    // Exact `=N` branches win; otherwise use the CLDR category, then `other`.
    // The exact match must use the raw numeric value (`=1.5`, not `=1`) so a
    // fractional plural such as 1.5 never silently collapses into the `=1`
    // branch.
    final branch =
        matches['=${_formatNumber(number)}'] ??
        matches[category] ??
        matches['other'];
    if (branch == null) return '';
    final text = branch.replaceAll('#', _formatNumber(number));
    return format(text, args, language: language);
  }

  /// Renders [value] as the shortest exact decimal text (no trailing `.0`).
  ///
  /// `1` -> `1`, `1.5` -> `1.5`, `1.50` -> `1.5`, `0` -> `0`.
  static String _formatNumber(num value) {
    if (value is int) return '$value';
    final text = value.toString();
    if (text.endsWith('.0')) return text.substring(0, text.length - 2);
    return text;
  }

  static String _select(
    String name,
    String body,
    Map<String, Object?> args,
  ) {
    final key = '${args[name]}';
    final matches = _parseBranches(body);
    final branch = matches[key] ?? matches['other'];
    return branch ?? '';
  }

  /// Parses `=0{...} one{...} other{...}` into a branch map.
  static Map<String, String> _parseBranches(String body) {
    final result = <String, String>{};
    var i = 0;
    while (i < body.length) {
      while (i < body.length && body[i].trim().isEmpty) {
        i++;
      }
      final keyStart = i;
      while (i < body.length && body[i] != '{') {
        i++;
      }
      if (i >= body.length) break;
      final key = body.substring(keyStart, i).trim();
      final close = _matchingBrace(body, i);
      if (close == -1) break;
      result[key] = body.substring(i + 1, close);
      i = close + 1;
    }
    return result;
  }

  /// CLDR plural category for [value] in [language].
  ///
  /// Covers the categories that matter for the languages the ecosystem ships
  /// with (English/Arabic plus the common European and Slavic families) using
  /// the integer part `n` and absolute value, which is what the compact
  /// `one / few / many / other` rules need. Languages with only `one` and
  /// `other` (en, de, es, fr, it, pt, nl, tr, ...) fall through to the default
  /// branch, and any language without explicit rules behaves like English.
  static String _pluralCategory(num value, String language) {
    final absolute = value.abs();
    // Use the integer part for the modulo-based rules (CLDR `n`).
    final n = absolute.toInt();
    switch (language) {
      case 'ar':
        // Arabic has six categories: zero, one, two, few, many, other.
        if (n == 0) return 'zero';
        if (n == 1) return 'one';
        if (n == 2) return 'two';
        final mod100 = n % 100;
        if (mod100 >= 3 && mod100 <= 10) return 'few';
        if (mod100 >= 11 && mod100 <= 99) return 'many';
        return 'other';
      case 'he':
        // Hebrew: one (1), two (2), many (20, 30, ... multiples of 10), other.
        if (n == 1) return 'one';
        if (n == 2) return 'two';
        if (n != 0 && n % 10 == 0) return 'many';
        return 'other';
      case 'ru':
      case 'uk':
      case 'bg':
      case 'sr':
      case 'hr':
        // Slavic family with one / few / many / other. Fractions take `other`.
        if (_hasFraction(value)) return 'other';
        final mod10 = n % 10;
        final mod100 = n % 100;
        if (mod10 == 1 && mod100 != 11) return 'one';
        if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
          return 'few';
        }
        return 'many';
      case 'pl':
        // Polish: one (1), few (2-4, 22-24, ...), many (everything else,
        // including 0 and teens), other (fractions).
        if (_hasFraction(value)) return 'other';
        final mod10 = n % 10;
        final mod100 = n % 100;
        if (n == 1) return 'one';
        if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
          return 'few';
        }
        return 'many';
      case 'cs':
      case 'sk':
        // Czech/Slovak: one (1), few (2-4), many (fractions), other.
        if (_hasFraction(value)) return 'many';
        if (n == 1) return 'one';
        if (n >= 2 && n <= 4) return 'few';
        return 'other';
      default:
        // Default two-form languages (en, de, es, fr, it, pt, nl, tr, ...).
        // Fractions such as 1.5 are `other`, not `one`.
        return !_hasFraction(value) && n == 1 ? 'one' : 'other';
    }
  }

  /// Whether [value] carries a non-zero fractional part.
  static bool _hasFraction(num value) => value != value.truncate();
}
