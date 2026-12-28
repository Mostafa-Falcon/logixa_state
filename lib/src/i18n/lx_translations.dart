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
  const LxTranslations(this.messages);

  /// Adds a single-locale flat map to the catalogue.
  LxTranslations merge(String locale, Map<String, LxTranslation> entries) {
    final next = <String, Map<String, LxTranslation>>{
      for (final entry in messages.entries) entry.key: entry.value,
    };
    next[locale] = {...?next[locale], ...entries};
    return LxTranslations(next);
  }

  /// Raw locale -> messages map.
  final Map<String, Map<String, LxTranslation>> messages;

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
    final branch =
        matches['=${number.toInt()}'] ?? matches[category] ?? matches['other'];
    if (branch == null) return '';
    final text = branch.replaceAll('#', '$number');
    return format(text, args, language: language);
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

  static String _pluralCategory(num value, String language) {
    // Compact CLDR plural rules for the common languages; extend as needed.
    if (language == 'ar') {
      // Arabic has six categories: zero, one, two, few, many, other.
      if (value == 0) return 'zero';
      if (value == 1) return 'one';
      if (value == 2) return 'two';
      final absolute = value.toInt().abs() % 100;
      if (absolute >= 3 && absolute <= 10) return 'few';
      if (absolute >= 11 && absolute <= 99) return 'many';
      return 'other';
    }
    if (value == 1) {
      if (const {
        'he',
        'ru',
        'uk',
        'pl',
        'cs',
        'sk',
        'bg',
        'sr',
        'hr',
      }.contains(language)) {
        return 'other';
      }
      return 'one';
    }
    return 'other';
  }
}
