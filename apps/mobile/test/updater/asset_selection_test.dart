// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/domain/asset_selection.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok;

import 'updater_test_fixtures.dart';

Map<String, UpdateAsset> _assets({String? removeKey}) {
  final assets = <String, UpdateAsset>{
    for (final key in kUpdateAssetKeys)
      key: UpdateAsset(
        url: Uri.parse(testAssetUrl(assetKey: key)),
        size: 1000,
        sha256: testSha256(1),
      ),
  };
  if (removeKey != null) assets.remove(removeKey);
  return assets;
}

UpdateAssetSelectionFailure _failureFor({
  required List<String> abis,
  required int installedVersionCode,
  required int build,
  Map<String, UpdateAsset>? assets,
}) {
  final result = selectAsset(
    abis: abis,
    assets: assets ?? _assets(),
    installedVersionCode: installedVersionCode,
    build: build,
  );
  expect(result.isErr, isTrue);
  return (result as Err<UpdateAssetSelection, UpdateAssetSelectionFailure>)
      .error;
}

UpdateAssetSelection _selectionFor({
  required List<String> abis,
  required int installedVersionCode,
  required int build,
  Map<String, UpdateAsset>? assets,
}) {
  final result = selectAsset(
    abis: abis,
    assets: assets ?? _assets(),
    installedVersionCode: installedVersionCode,
    build: build,
  );
  expect(result.isOk, isTrue);
  return (result as Ok<UpdateAssetSelection, UpdateAssetSelectionFailure>)
      .value;
}

void main() {
  const arm64Device = <String>['arm64-v8a', 'armeabi-v7a', 'armeabi'];
  const arm32Device = <String>['armeabi-v7a', 'armeabi'];

  group('universal installs', () {
    test('select universal and compute base versionCode', () {
      final selection = _selectionFor(
        abis: arm64Device,
        installedVersionCode: 5,
        build: 6,
      );
      expect(selection.assetKey, kUpdateAssetUniversal);
      expect(selection.isSplit, isFalse);
      expect(selection.offset, 0);
      expect(selection.expectedVersionCode, 6);
      expect(selection.installedVersionCode, 5);
    });

    test('reject a build that is not newer than the installed build', () {
      final same = _failureFor(
        abis: arm64Device,
        installedVersionCode: 5,
        build: 5,
      );
      expect(
        same.reason,
        UpdateAssetSelectionFailureReason.versionCodeNotNewer,
      );
      expect(same.expectedVersionCode, 5);
      expect(same.installedVersionCode, 5);

      final older = _failureFor(
        abis: arm64Device,
        installedVersionCode: 5,
        build: 4,
      );
      expect(
        older.reason,
        UpdateAssetSelectionFailureReason.versionCodeNotNewer,
      );
    });
  });

  group('split installs', () {
    test('arm64 split selects only the arm64 asset', () {
      final selection = _selectionFor(
        abis: arm64Device,
        installedVersionCode: 2005,
        build: 6,
      );
      expect(selection.assetKey, kUpdateAssetArm64V8a);
      expect(selection.isSplit, isTrue);
      expect(selection.offset, 2);
      expect(selection.expectedVersionCode, 2006);
    });

    test('armeabi-v7a split matches both armeabi-v7a and armeabi ABIs', () {
      final selection = _selectionFor(
        abis: arm32Device,
        installedVersionCode: 1005,
        build: 6,
      );
      expect(selection.assetKey, kUpdateAssetArmeabiV7a);
      expect(selection.expectedVersionCode, 1006);

      final legacyAbiOnly = _selectionFor(
        abis: const <String>['armeabi'],
        installedVersionCode: 1005,
        build: 6,
      );
      expect(legacyAbiOnly.assetKey, kUpdateAssetArmeabiV7a);
    });

    test('x86_64 split selects the x86_64 asset', () {
      final selection = _selectionFor(
        abis: const <String>['x86_64'],
        installedVersionCode: 4005,
        build: 6,
      );
      expect(selection.assetKey, kUpdateAssetX86_64);
      expect(selection.expectedVersionCode, 4006);
    });

    test('never falls back to universal when a split is installed', () {
      // Even if the universal asset is present and its base build is higher,
      // a split install must use its matching split asset.
      final failure = _failureFor(
        abis: arm64Device,
        installedVersionCode: 2005,
        build: 7,
        assets: _assets(removeKey: kUpdateAssetArm64V8a),
      );
      expect(
        failure.reason,
        UpdateAssetSelectionFailureReason.unsupportedDevice,
      );

      // The universal downgrade trap: universal build 6 would be versionCode
      // 6 for a device installed at split versionCode 2005, so it must be
      // rejected rather than selected.
      final downgrade = _failureFor(
        abis: arm64Device,
        installedVersionCode: 2005,
        build: 5,
      );
      expect(
        downgrade.reason,
        UpdateAssetSelectionFailureReason.versionCodeNotNewer,
      );
      expect(downgrade.expectedVersionCode, 2005);
    });

    test('rejects a split asset when the device cannot run that ABI', () {
      final failure = _failureFor(
        abis: const <String>['armeabi-v7a', 'armeabi'],
        installedVersionCode: 2005,
        build: 6,
      );
      expect(
        failure.reason,
        UpdateAssetSelectionFailureReason.unsupportedDevice,
      );
    });

    test('rejects unknown split offsets', () {
      final failure = _failureFor(
        abis: arm64Device,
        installedVersionCode: 3005,
        build: 6,
      );
      expect(
        failure.reason,
        UpdateAssetSelectionFailureReason.unsupportedInstalledSplit,
      );
    });
  });

  group('unsupported devices and bounds', () {
    test('32-bit x86 and unknown ABIs are unsupported', () {
      expect(
        _failureFor(
          abis: const <String>['x86'],
          installedVersionCode: 5,
          build: 6,
        ).reason,
        UpdateAssetSelectionFailureReason.unsupportedDevice,
      );
      expect(
        _failureFor(
          abis: const <String>[],
          installedVersionCode: 5,
          build: 6,
        ).reason,
        UpdateAssetSelectionFailureReason.unsupportedDevice,
      );
      expect(
        _failureFor(
          abis: const <String>['riscv64'],
          installedVersionCode: 5,
          build: 6,
        ).reason,
        UpdateAssetSelectionFailureReason.unsupportedDevice,
      );
    });

    test('missing universal asset is unsupported', () {
      final failure = _failureFor(
        abis: arm64Device,
        installedVersionCode: 5,
        build: 6,
        assets: _assets(removeKey: kUpdateAssetUniversal),
      );
      expect(
        failure.reason,
        UpdateAssetSelectionFailureReason.unsupportedDevice,
      );
    });

    test('rejects invalid installed versionCode and build bounds', () {
      expect(
        _failureFor(
          abis: arm64Device,
          installedVersionCode: -1,
          build: 6,
        ).reason,
        UpdateAssetSelectionFailureReason.invalidInstalledVersionCode,
      );
      expect(
        _failureFor(
          abis: arm64Device,
          installedVersionCode: kMaxAndroidVersionCode + 1,
          build: 6,
        ).reason,
        UpdateAssetSelectionFailureReason.invalidInstalledVersionCode,
      );
      expect(
        _failureFor(
          abis: arm64Device,
          installedVersionCode: 5,
          build: -1,
        ).reason,
        UpdateAssetSelectionFailureReason.invalidBuild,
      );
      expect(
        _failureFor(
          abis: arm64Device,
          installedVersionCode: 2005,
          build: kMaxAndroidVersionCode,
        ).reason,
        UpdateAssetSelectionFailureReason.versionCodeOutOfRange,
      );
    });
  });
}
