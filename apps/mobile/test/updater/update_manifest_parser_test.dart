// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok;

import 'updater_test_fixtures.dart';

UpdateManifestParseError _errorFor(String json, {String repo = testRepo}) {
  final result = parseUpdateManifest(json, repo: repo);
  expect(result.isErr, isTrue, reason: 'expected parse failure');
  return (result as Err<UpdateManifest, UpdateManifestParseError>).error;
}

Map<String, Object?> _assetsWith({
  String? removeKey,
  String? replaceKey,
  Object? replacement,
  Map<String, Object?>? extra,
}) {
  final assets = <String, Object?>{
    for (final key in kUpdateAssetKeys) key: testAssetJson(assetKey: key),
    ...?extra,
  };
  if (removeKey != null) assets.remove(removeKey);
  if (replaceKey != null) assets[replaceKey] = replacement;
  return assets;
}

void main() {
  group('parseUpdateManifest happy paths', () {
    test('parses a complete schema-v1 manifest', () {
      final result = parseUpdateManifest(
        testManifestString(extraTopLevel: const {'future_field': 'ignored'}),
      );

      expect(result, isA<Ok<UpdateManifest, UpdateManifestParseError>>());
      final manifest =
          (result as Ok<UpdateManifest, UpdateManifestParseError>).value;
      expect(manifest.schema, 1);
      expect(manifest.channel, 'stable');
      expect(manifest.version, testVersion);
      expect(manifest.build, testBuild);
      expect(manifest.tag, testTag);
      expect(manifest.publishedAt, DateTime.utc(2026, 12, 30, 12));
      expect(manifest.publishedAt.isUtc, isTrue);
      expect(manifest.notes, '- Change one\n- Change two');
      expect(manifest.assets.keys, containsAll(kUpdateAssetKeys));
      expect(manifest.assets.length, 4);
      expect(
        manifest.assetFor('arm64-v8a')!.url.toString(),
        testAssetUrl(assetKey: 'arm64-v8a'),
      );
      expect(manifest.assetFor('universal')!.size, 239000000);
    });

    test('ignores unknown asset keys and missing notes defaults to empty', () {
      final json = testManifestString(
        notes: null,
        assets: _assetsWith(
          extra: <String, Object?>{
            'future-abi': <String, Object?>{
              'url': 'http://evil.example/x.apk',
              'size': -1,
              'sha256': 'bad',
            },
          },
        ),
      );
      final result = parseUpdateManifest(json);
      expect(result.isOk, isTrue);
      final manifest =
          (result as Ok<UpdateManifest, UpdateManifestParseError>).value;
      expect(manifest.notes, isEmpty);
      expect(manifest.assets.containsKey('future-abi'), isFalse);
    });

    test('accepts UTC +00:00 and fractional seconds', () {
      final result = parseUpdateManifest(
        testManifestString(publishedAt: '2026-12-30T12:00:00.123456+00:00'),
      );
      expect(result.isOk, isTrue);
      final manifest =
          (result as Ok<UpdateManifest, UpdateManifestParseError>).value;
      expect(
        manifest.publishedAt,
        DateTime.utc(2026, 12, 30, 12, 0, 0, 123, 456),
      );
    });

    test('round-trips through toJsonString', () {
      final result = parseUpdateManifest(
        testManifestString(
          publishedAt: '2026-12-30T12:00:00.123456Z',
          notes: 'line 1\nline 2',
        ),
      );
      final manifest =
          (result as Ok<UpdateManifest, UpdateManifestParseError>).value;
      final reparsed = parseUpdateManifest(manifest.toJsonString());
      expect(reparsed.isOk, isTrue);
      final copy =
          (reparsed as Ok<UpdateManifest, UpdateManifestParseError>).value;
      expect(copy.version, manifest.version);
      expect(copy.build, manifest.build);
      expect(copy.publishedAt, manifest.publishedAt);
      expect(copy.notes, manifest.notes);
      expect(copy.assets, manifest.assets);
    });

    test('sanitizes control characters and caps notes at 8 KiB UTF-8', () {
      const raw = 'a\u0000b\u0007c\nd\te\rf';
      final sanitized = parseUpdateManifest(testManifestString(notes: raw));
      final manifest =
          (sanitized as Ok<UpdateManifest, UpdateManifestParseError>).value;
      expect(manifest.notes, 'abc\nd\te\rf');

      final longAscii = 'x' * 9000;
      final asciiResult = parseUpdateManifest(
        testManifestString(notes: longAscii),
      );
      final asciiManifest =
          (asciiResult as Ok<UpdateManifest, UpdateManifestParseError>).value;
      expect(asciiManifest.notes.length, kUpdateNotesMaxBytes);
      expect(utf8.encode(asciiManifest.notes).length, kUpdateNotesMaxBytes);

      // 5000 Persian characters are ~10 KiB in UTF-8; the cap must cut on a
      // valid UTF-8 code-point boundary, never in the middle of a character.
      final persian = 'س' * 5000;
      final persianResult = parseUpdateManifest(
        testManifestString(notes: persian),
      );
      final persianManifest =
          (persianResult as Ok<UpdateManifest, UpdateManifestParseError>).value;
      final byteLength = utf8.encode(persianManifest.notes).length;
      expect(byteLength, lessThanOrEqualTo(kUpdateNotesMaxBytes));
      expect(byteLength, greaterThan(kUpdateNotesMaxBytes - 4));
      expect(
        () => utf8.decode(utf8.encode(persianManifest.notes)),
        returnsNormally,
      );
    });

    test('honours the repository override for test builds', () {
      const customRepo = 'Ajorvpn/brick-updater-test';
      final json = testManifestString(repo: customRepo);
      final ok = parseUpdateManifest(json, repo: customRepo);
      expect(ok.isOk, isTrue);

      final rejected = parseUpdateManifest(json);
      expect(rejected.isErr, isTrue);
      final error =
          (rejected as Err<UpdateManifest, UpdateManifestParseError>).error;
      expect(error.code, UpdateManifestParseErrorCode.invalidAssetUrl);
    });
  });

  group('parseUpdateManifest rejects hostile and malformed input', () {
    test('rejects an invalid repository configuration', () {
      final error = _errorFor(testManifestString(), repo: '../evil/repo');
      expect(error.code, UpdateManifestParseErrorCode.invalidRepository);
    });

    test('rejects oversized payloads', () {
      final json = testManifestString(
        extraTopLevel: <String, Object?>{'padding': 'x' * 70000},
      );
      expect(_errorFor(json).code, UpdateManifestParseErrorCode.tooLarge);
    });

    test('rejects invalid JSON and non-object roots', () {
      expect(
        _errorFor('{not json').code,
        UpdateManifestParseErrorCode.invalidJson,
      );
      expect(_errorFor('[]').code, UpdateManifestParseErrorCode.invalidShape);
      expect(
        _errorFor('"text"').code,
        UpdateManifestParseErrorCode.invalidShape,
      );
      expect(_errorFor('null').code, UpdateManifestParseErrorCode.invalidShape);
      final deeplyNested = '${'{' * 500}1${'}' * 500}';
      expect(
        _errorFor(deeplyNested).code,
        UpdateManifestParseErrorCode.tooDeep,
      );
    });

    test('rejects bad schema values', () {
      for (final schema in <Object?>[2, 0, '1', 1.0, null]) {
        expect(
          _errorFor(testManifestString(schema: schema)).code,
          UpdateManifestParseErrorCode.invalidSchema,
          reason: 'schema=$schema',
        );
      }
    });

    test('rejects non-stable channels', () {
      for (final channel in <Object?>['beta', 'STABLE', '', 1, null]) {
        expect(
          _errorFor(testManifestString(channel: channel)).code,
          UpdateManifestParseErrorCode.invalidChannel,
          reason: 'channel=$channel',
        );
      }
    });

    test('rejects malformed versions', () {
      for (final version in <Object?>[
        '0.4',
        'v0.4.3',
        '0.4.3.1',
        '',
        ' 0.4.3',
        '0.4.3 ',
        '-1.0.0',
        123,
        null,
      ]) {
        expect(
          _errorFor(testManifestString(version: version)).code,
          UpdateManifestParseErrorCode.invalidVersion,
          reason: 'version=$version',
        );
      }
    });

    test('rejects bad build numbers', () {
      for (final build in <Object?>[
        -1,
        6.0,
        '6',
        kMaxAndroidVersionCode + 1,
        null,
      ]) {
        expect(
          _errorFor(testManifestString(build: build)).code,
          UpdateManifestParseErrorCode.invalidBuild,
          reason: 'build=$build',
        );
      }
    });

    test('rejects a tag that does not equal v<version>', () {
      for (final tag in <Object?>['v0.4.4', '0.4.3', 'v0.4.3 ', '', 6, null]) {
        expect(
          _errorFor(testManifestString(tag: tag)).code,
          UpdateManifestParseErrorCode.invalidTag,
          reason: 'tag=$tag',
        );
      }
    });

    test('rejects malformed published_at values', () {
      for (final publishedAt in <Object?>[
        '2026-12-30T12:00:00',
        '2026-12-30 12:00:00Z',
        '2026-02-30T12:00:00Z',
        '2026-12-30T24:00:00Z',
        '2026-12-30T12:60:00Z',
        '2026-12-30T12:00:00+03:30',
        'not-a-date',
        '',
        20261230,
        null,
      ]) {
        expect(
          _errorFor(testManifestString(publishedAt: publishedAt)).code,
          UpdateManifestParseErrorCode.invalidPublishedAt,
          reason: 'published_at=$publishedAt',
        );
      }
    });

    test('rejects non-string notes', () {
      for (final notes in <Object?>[
        123,
        <String>['a'],
        <String, Object?>{},
      ]) {
        expect(
          _errorFor(testManifestString(notes: notes)).code,
          UpdateManifestParseErrorCode.invalidNotes,
        );
      }
    });

    test('requires assets to be an object with all four keys', () {
      expect(
        _errorFor(jsonEncode(testManifestJson()..remove('assets'))).code,
        UpdateManifestParseErrorCode.invalidAssets,
      );
      expect(
        _errorFor(
          testManifestString(extraTopLevel: <String, Object?>{'assets': null}),
        ).code,
        UpdateManifestParseErrorCode.invalidAssets,
      );
      expect(
        _errorFor(jsonEncode(testManifestJson()..['assets'] = <Object?>[]))
            .code,
        UpdateManifestParseErrorCode.invalidAssets,
      );
      for (final key in kUpdateAssetKeys) {
        final error = _errorFor(
          testManifestString(assets: _assetsWith(removeKey: key)),
        );
        expect(error.code, UpdateManifestParseErrorCode.invalidAssets);
        expect(error.field, 'assets.$key');
      }
    });

    test('rejects invalid asset URLs', () {
      final hostileUrls = <String>[
        'http://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        'https://evil.example/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        'https://github.com.evil.example/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        'https://github.com@evil.example/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        'https://user:pass@github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk?token=x',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk#frag',
        'https://github.com/Ajorvpn/other/releases/download/v0.4.3/app.apk',
        'https://github.com/Ajorvpn/brick/releases/download/',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/',
        'https://github.com/Ajorvpn/brick/releases/download/../../evil/app.apk',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/%2e%2e/%2e%2e/evil.apk',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/a%2Fb.apk',
        'https://github.com:8443/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        'https://objects.githubusercontent.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        'javascript:alert(1)',
        'not a uri',
        '',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/${'a' * 2100}',
      ];
      for (final url in hostileUrls) {
        final error = _errorFor(
          testManifestString(
            assets: _assetsWith(
              replaceKey: 'arm64-v8a',
              replacement: testAssetJson(assetKey: 'arm64-v8a', url: url),
            ),
          ),
        );
        expect(
          error.code,
          UpdateManifestParseErrorCode.invalidAssetUrl,
          reason: 'url=$url',
        );
        expect(error.field, 'assets.arm64-v8a.url');
      }
    });

    test('rejects invalid SHA-256 digests', () {
      for (final digest in <Object?>[
        'a' * 63,
        'a' * 65,
        'A' * 64,
        'g' * 64,
        '',
        123,
        null,
      ]) {
        final assets = _assetsWith();
        assets['x86_64'] = <String, Object?>{
          'url': testAssetUrl(assetKey: 'x86_64'),
          'size': 87000000,
          'sha256': digest,
        };
        final error = _errorFor(testManifestString(assets: assets));
        expect(
          error.code,
          UpdateManifestParseErrorCode.invalidAssetHash,
          reason: 'digest=$digest',
        );
      }
    });

    test('rejects invalid asset sizes', () {
      for (final size in <Object?>[
        0,
        -1,
        1.0,
        '1',
        kUpdateAssetMaxBytes + 1,
        null,
      ]) {
        final assets = _assetsWith();
        assets['universal'] = <String, Object?>{
          'url': testAssetUrl(assetKey: 'universal'),
          'size': size,
          'sha256': testSha256(1),
        };
        final error = _errorFor(testManifestString(assets: assets));
        expect(
          error.code,
          UpdateManifestParseErrorCode.invalidAssetSize,
          reason: 'size=$size',
        );
      }
    });
  });
}
