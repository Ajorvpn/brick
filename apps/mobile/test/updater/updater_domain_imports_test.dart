// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('updater domain is pure Dart with no framework or I/O imports', () {
    final direct = Directory('lib/features/updater/domain');
    final fromRoot = Directory('apps/mobile/lib/features/updater/domain');
    final directory = direct.existsSync() ? direct : fromRoot;
    expect(directory.existsSync(), isTrue);

    final files = directory
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();
    expect(files, isNotEmpty);

    final directivePattern = RegExp(
      r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
      multiLine: true,
    );
    const forbidden = <String>[
      'package:flutter',
      'package:easy_localization',
      'package:flutter_riverpod',
      'package:riverpod',
      'package:path_provider',
      'dart:io',
      'dart:ui',
    ];
    for (final file in files) {
      final source = file.readAsStringSync();
      final directives = directivePattern
          .allMatches(source)
          .map((match) => match.group(1)!)
          .toList();
      for (final directive in directives) {
        for (final marker in forbidden) {
          expect(
            directive.startsWith(marker),
            isFalse,
            reason: '${file.path} must not import $directive',
          );
        }
      }
    }
  });
}
