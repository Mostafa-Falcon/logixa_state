import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Walks a directory and returns every `.dart` file under it.
List<File> _dartFiles(Directory dir) => dir
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .toList();

void main() {
  group('Flutter-free core (P2-6)', () {
    test('src/core and src/i18n never import package:flutter', () {
      final libDir = Directory('lib');
      final forbidden = RegExp(r'''import\s+['"]package:flutter/''');

      final offenders = <String>[];
      for (final sub in ['src/core', 'src/i18n']) {
        final dir = Directory('${libDir.path}/$sub');
        expect(dir.existsSync(), isTrue, reason: '$sub must exist');
        for (final file in _dartFiles(dir)) {
          final source = file.readAsStringSync();
          if (forbidden.hasMatch(source)) {
            offenders.add(file.path);
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'The Dart core must stay Flutter-free; found imports in '
            '${offenders.join(', ')}',
      );
    });

    test('core.dart and its exports never reach into src/flutter', () {
      final coreSource = File('lib/core.dart').readAsStringSync();
      expect(coreSource, isNot(contains('src/flutter')));
      // core.dart must not import or export the Flutter bindings.
      final directives = RegExp(
        r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
        multiLine: true,
      );
      for (final match in directives.allMatches(coreSource)) {
        final uri = match.group(1)!;
        expect(uri, isNot(startsWith('package:flutter')));
        expect(uri, isNot(contains('src/flutter')));
      }
    });
  });
}
