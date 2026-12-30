// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/domain/asset_selection.dart';
import 'package:mobile/features/updater/domain/pending_update.dart';
import 'package:mobile/features/updater/domain/update_info.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok;

import 'updater_test_fixtures.dart';

const String _validPath =
    '/data/user/0/dev.brickvpn.mobile/files/updates/brick-0.4.3-arm64-v8a.apk';

const Object _unset = Object();

Map<String, Object?> _validJson({
  Object? version = testVersion,
  Object? tag = testTag,
  Object? asset = 'arm64-v8a',
  Object? path = _validPath,
  Object? sha256 = _unset,
  Object? size = 82000000,
}) {
  return <String, Object?>{
    'version': version,
    'tag': tag,
    'asset': asset,
    'path': path,
    'sha256': identical(sha256, _unset) ? testSha256(7) : sha256,
    'size': size,
  };
}

PendingUpdateParseError _errorFor(String json) {
  final result = parsePendingUpdate(json);
  expect(result.isErr, isTrue);
  return (result as Err<PendingUpdate, PendingUpdateParseError>).error;
}

void main() {
  group('PendingUpdate', () {
    test('round-trips through JSON', () {
      final pending = PendingUpdate(
        version: testVersion,
        tag: testTag,
        assetKey: 'arm64-v8a',
        path: _validPath,
        sha256: testSha256(7),
        size: 82000000,
      );
      final parsed = parsePendingUpdate(pending.toJsonString());
      expect(parsed.isOk, isTrue);
      expect(
        (parsed as Ok<PendingUpdate, PendingUpdateParseError>).value,
        equals(pending),
      );
    });

    test('builds from UpdateInfo and the verified APK path', () {
      final manifest = (parseUpdateManifest(
        testManifestString(),
      ) as Ok<UpdateManifest, UpdateManifestParseError>).value;
      final selection = (selectAsset(
        abis: const <String>['arm64-v8a'],
        assets: manifest.assets,
        installedVersionCode: 2005,
        build: manifest.build,
      ) as Ok<UpdateAssetSelection, UpdateAssetSelectionFailure>).value;
      final info = UpdateInfo(manifest: manifest, selection: selection);
      final pending = PendingUpdate.fromUpdateInfo(info, path: _validPath);

      expect(pending.version, info.version);
      expect(pending.tag, info.tag);
      expect(pending.assetKey, info.assetKey);
      expect(pending.sha256, info.sha256);
      expect(pending.size, info.size);
      expect(pending.path, _validPath);
      expect(pending.toJsonString(), contains('"asset":"arm64-v8a"'));
    });

    test('ignores unknown extra keys', () {
      final json = jsonEncode(<String, Object?>{
        ..._validJson(),
        'future_field': 'ignored',
      });
      expect(parsePendingUpdate(json).isOk, isTrue);
    });

    test('rejects invalid JSON, shape, and size', () {
      expect(
        _errorFor('{bad').reason,
        PendingUpdateParseErrorReason.invalidJson,
      );
      expect(
        _errorFor('[]').reason,
        PendingUpdateParseErrorReason.invalidShape,
      );
      final deeplyNested = '${'[' * 100}1${']' * 100}';
      expect(
        _errorFor(deeplyNested).reason,
        PendingUpdateParseErrorReason.tooDeep,
      );
      expect(
        _errorFor(
          jsonEncode(<String, Object?>{..._validJson(), 'padding': 'x' * 5000}),
        ).reason,
        PendingUpdateParseErrorReason.tooLarge,
      );
    });

    test('rejects malformed version, tag, asset, path, hash, and size', () {
      expect(
        _errorFor(jsonEncode(_validJson(version: '0.4'))).reason,
        PendingUpdateParseErrorReason.invalidVersion,
      );
      expect(
        _errorFor(jsonEncode(_validJson(tag: 'v0.4.4'))).reason,
        PendingUpdateParseErrorReason.invalidTag,
      );
      expect(
        _errorFor(jsonEncode(_validJson(asset: 'mips'))).reason,
        PendingUpdateParseErrorReason.invalidAsset,
      );
      for (final path in <Object?>[
        'relative/path.apk',
        '/data/../evil.apk',
        '/data/./evil.apk',
        '/data//evil.apk',
        '/data/evil.apk/',
        r'/data\evil.apk',
        '/data/evil\u0000.apk',
        '/data/evil\n.apk',
        '',
        123,
        null,
      ]) {
        expect(
          _errorFor(jsonEncode(_validJson(path: path))).reason,
          PendingUpdateParseErrorReason.invalidPath,
          reason: 'path=$path',
        );
      }
      for (final digest in <Object?>['a' * 63, 'A' * 64, 'z' * 64, 123, null]) {
        expect(
          _errorFor(jsonEncode(_validJson(sha256: digest))).reason,
          PendingUpdateParseErrorReason.invalidHash,
          reason: 'sha256=$digest',
        );
      }
      for (final size in <Object?>[
        0,
        -1,
        1.0,
        '1',
        kUpdateAssetMaxBytes + 1,
        null,
      ]) {
        expect(
          _errorFor(jsonEncode(_validJson(size: size))).reason,
          PendingUpdateParseErrorReason.invalidSize,
          reason: 'size=$size',
        );
      }
    });
  });
}
