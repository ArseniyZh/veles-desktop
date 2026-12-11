import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'data libraries do not depend on application views or widgets',
    () async {
      final imports = RegExp(
        r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
        multiLine: true,
      );
      final List<String> violations = [];
      await for (final entity in Directory('lib/data').list(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        for (final match in imports.allMatches(await entity.readAsString())) {
          final String uri = match.group(1)!;
          final String? target = uri.startsWith('package:veles_desktop/')
              ? uri.substring('package:veles_desktop/'.length)
              : Uri.parse(uri).hasScheme
              ? null
              : p.relative(
                  p.normalize(p.join(entity.parent.path, uri)),
                  from: 'lib',
                );
          if (uri == 'package:flutter/widgets.dart' ||
              uri == 'package:flutter/material.dart' ||
              uri.startsWith('package:material_ui/') ||
              (target != null &&
                  ['ui', 'app', 'catalog'].contains(p.split(target).first))) {
            violations.add('${entity.path}: $uri');
          }
        }
      }
      expect(violations, isEmpty);
    },
  );
}
