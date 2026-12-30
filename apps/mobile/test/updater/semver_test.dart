// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/domain/semver.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok;

void main() {
  group('Semver.parse', () {
    test('parses X.Y.Z components', () {
      final result = Semver.parse('12.34.56');
      expect(result.isOk, isTrue);
      final version = (result as Ok<Semver, SemverParseError>).value;
      expect(version.major, 12);
      expect(version.minor, 34);
      expect(version.patch, 56);
      expect(version.toString(), '12.34.56');
    });

    test('rejects malformed strings with typed errors', () {
      expect(
        (Semver.parse('') as Err<Semver, SemverParseError>).error.reason,
        SemverParseErrorReason.empty,
      );
      for (final value in <String>[
        '1',
        '1.2',
        '1.2.3.4',
        'v1.2.3',
        '1.2.x',
        '-1.2.3',
        '1.-2.3',
        ' 1.2.3',
        '1.2.3 ',
        '1.2.3-beta',
        '1.2.3+4',
      ]) {
        final result = Semver.parse(value);
        expect(result.isErr, isTrue, reason: value);
        expect(
          (result as Err<Semver, SemverParseError>).error.reason,
          SemverParseErrorReason.invalidFormat,
          reason: value,
        );
      }
      expect(
        (Semver.parse('a' * 65) as Err<Semver, SemverParseError>).error.reason,
        SemverParseErrorReason.tooLong,
      );
    });

    test('rejects numeric components that overflow int', () {
      final result = Semver.parse('999999999999999999999999.0.0');
      expect(result.isErr, isTrue);
      expect(
        (result as Err<Semver, SemverParseError>).error.reason,
        SemverParseErrorReason.componentOutOfRange,
      );
    });
  });

  group('compareSemver', () {
    int compare(String a, String b) {
      final result = compareSemver(a, b);
      expect(result.isOk, isTrue, reason: '$a vs $b');
      return (result as Ok<int, SemverParseError>).value;
    }

    test('orders major, minor, and patch components', () {
      expect(compare('0.4.2', '0.4.3'), -1);
      expect(compare('0.4.3', '0.4.2'), 1);
      expect(compare('0.4.2', '0.4.2'), 0);
      expect(compare('0.9.9', '1.0.0'), -1);
      expect(compare('1.0.0', '0.99.99'), 1);
      expect(compare('1.2.0', '1.1.99'), 1);
      expect(compare('1.1.99', '1.2.0'), -1);
      expect(compare('2.0.0', '10.0.0'), -1);
    });

    test('returns typed failures when either side is malformed', () {
      expect(compareSemver('bad', '1.2.3').isErr, isTrue);
      expect(compareSemver('1.2.3', 'bad').isErr, isTrue);
      expect(compareSemver('', '').isErr, isTrue);
    });
  });
}
