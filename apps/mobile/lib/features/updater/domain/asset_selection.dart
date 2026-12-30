// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:meta/meta.dart' show immutable;
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

/// Multiplier separating the split-ABI `versionCode` offset from the build.
const int kVersionCodeOffsetUnit = 1000;

/// Split-install `versionCode` offsets mapped to their asset keys.
///
/// `0` is reserved for universal installs.
const Map<int, String> kSplitVersionCodeOffsetToAssetKey = <int, String>{
  1: kUpdateAssetArmeabiV7a,
  2: kUpdateAssetArm64V8a,
  4: kUpdateAssetX86_64,
};

/// Android device ABI names mapped to manifest asset keys.
const Map<String, String> kDeviceAbiToAssetKey = <String, String>{
  kUpdateAssetArm64V8a: kUpdateAssetArm64V8a,
  kUpdateAssetArmeabiV7a: kUpdateAssetArmeabiV7a,
  'armeabi': kUpdateAssetArmeabiV7a,
  kUpdateAssetX86_64: kUpdateAssetX86_64,
};

/// Why [selectAsset] refused to choose an update asset.
enum UpdateAssetSelectionFailureReason {
  /// The installed `versionCode` was negative or beyond Android's limit.
  invalidInstalledVersionCode,

  /// The manifest build number was negative or beyond Android's limit.
  invalidBuild,

  /// The device has no supported ABI, or the required asset is missing.
  unsupportedDevice,

  /// The installed split offset is not one of the known ABI offsets.
  unsupportedInstalledSplit,

  /// The computed update `versionCode` exceeds Android's limit.
  versionCodeOutOfRange,

  /// The computed update `versionCode` is not newer than the installed one.
  versionCodeNotNewer,
}

/// Typed failure returned by [selectAsset].
@immutable
final class UpdateAssetSelectionFailure {
  /// Creates a selection failure with [reason] and safe numeric context.
  const UpdateAssetSelectionFailure(
    this.reason, {
    this.expectedVersionCode,
    this.installedVersionCode,
  });

  /// Machine-readable failure reason.
  final UpdateAssetSelectionFailureReason reason;

  /// Computed update `versionCode`, when available.
  final int? expectedVersionCode;

  /// Installed `versionCode` supplied to the selector.
  final int? installedVersionCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UpdateAssetSelectionFailure &&
          other.runtimeType == runtimeType &&
          other.reason == reason &&
          other.expectedVersionCode == expectedVersionCode &&
          other.installedVersionCode == installedVersionCode;

  @override
  int get hashCode => Object.hash(
    runtimeType,
    reason,
    expectedVersionCode,
    installedVersionCode,
  );

  @override
  String toString() =>
      'UpdateAssetSelectionFailure(${reason.name}, '
      'expected: $expectedVersionCode, installed: $installedVersionCode)';
}

/// The selected asset and computed Android `versionCode` for this device.
final class UpdateAssetSelection {
  /// Creates a validated selection.
  const UpdateAssetSelection({
    required this.assetKey,
    required this.asset,
    required this.expectedVersionCode,
    required this.installedVersionCode,
    required this.offset,
    required this.isSplit,
  });

  /// Manifest asset key (`arm64-v8a`, `armeabi-v7a`, `x86_64`, `universal`).
  final String assetKey;

  /// The selected asset metadata.
  final UpdateAsset asset;

  /// Android `versionCode` expected for the chosen asset.
  final int expectedVersionCode;

  /// Installed `versionCode` the selection was checked against.
  final int installedVersionCode;

  /// `installedVersionCode ~/ 1000` (0 = universal, 1/2/4 = split ABIs).
  final int offset;

  /// Whether the installed build is a split-ABI build.
  final bool isSplit;
}

/// Selects the safe update asset for a device under §3.2 rules.
///
/// * Split installs (`installedVersionCode ~/ 1000 > 0`) must use the
///   matching split asset for the installed offset; universal is never a
///   fallback because its lower base `versionCode` would be rejected as a
///   downgrade.
/// * Universal installs (`offset == 0`) use only the `universal` asset.
/// * A device whose `SUPPORTED_ABIS` contains no supported ABI is rejected
///   as [UpdateAssetSelectionFailureReason.unsupportedDevice].
/// * The expected `versionCode` is `offset * 1000 + build`; a value not
///   strictly greater than [installedVersionCode] is rejected before any
///   download or install.
Result<UpdateAssetSelection, UpdateAssetSelectionFailure> selectAsset({
  required List<String> abis,
  required Map<String, UpdateAsset> assets,
  required int installedVersionCode,
  required int build,
}) {
  if (installedVersionCode < 0 ||
      installedVersionCode > kMaxAndroidVersionCode) {
    return Err(
      UpdateAssetSelectionFailure(
        UpdateAssetSelectionFailureReason.invalidInstalledVersionCode,
        installedVersionCode: installedVersionCode,
      ),
    );
  }
  if (build < 0 || build > kMaxAndroidVersionCode) {
    return Err(
      UpdateAssetSelectionFailure(
        UpdateAssetSelectionFailureReason.invalidBuild,
        installedVersionCode: installedVersionCode,
      ),
    );
  }

  final supportedAbis = <String>{};
  for (final rawAbi in abis) {
    final mapped = kDeviceAbiToAssetKey[rawAbi.trim().toLowerCase()];
    if (mapped != null) supportedAbis.add(mapped);
  }
  if (supportedAbis.isEmpty) {
    return Err(
      UpdateAssetSelectionFailure(
        UpdateAssetSelectionFailureReason.unsupportedDevice,
        installedVersionCode: installedVersionCode,
      ),
    );
  }

  final offset = installedVersionCode ~/ kVersionCodeOffsetUnit;
  final String assetKey;
  final bool isSplit;
  if (offset == 0) {
    assetKey = kUpdateAssetUniversal;
    isSplit = false;
  } else {
    final splitKey = kSplitVersionCodeOffsetToAssetKey[offset];
    if (splitKey == null) {
      return Err(
        UpdateAssetSelectionFailure(
          UpdateAssetSelectionFailureReason.unsupportedInstalledSplit,
          installedVersionCode: installedVersionCode,
        ),
      );
    }
    if (!supportedAbis.contains(splitKey)) {
      return Err(
        UpdateAssetSelectionFailure(
          UpdateAssetSelectionFailureReason.unsupportedDevice,
          installedVersionCode: installedVersionCode,
        ),
      );
    }
    assetKey = splitKey;
    isSplit = true;
  }

  final asset = assets[assetKey];
  if (asset == null) {
    return Err(
      UpdateAssetSelectionFailure(
        UpdateAssetSelectionFailureReason.unsupportedDevice,
        installedVersionCode: installedVersionCode,
      ),
    );
  }

  final expectedVersionCode = offset * kVersionCodeOffsetUnit + build;
  if (expectedVersionCode <= 0 ||
      expectedVersionCode > kMaxAndroidVersionCode) {
    return Err(
      UpdateAssetSelectionFailure(
        UpdateAssetSelectionFailureReason.versionCodeOutOfRange,
        expectedVersionCode: expectedVersionCode,
        installedVersionCode: installedVersionCode,
      ),
    );
  }
  if (expectedVersionCode <= installedVersionCode) {
    return Err(
      UpdateAssetSelectionFailure(
        UpdateAssetSelectionFailureReason.versionCodeNotNewer,
        expectedVersionCode: expectedVersionCode,
        installedVersionCode: installedVersionCode,
      ),
    );
  }

  return Ok(
    UpdateAssetSelection(
      assetKey: assetKey,
      asset: asset,
      expectedVersionCode: expectedVersionCode,
      installedVersionCode: installedVersionCode,
      offset: offset,
      isSplit: isSplit,
    ),
  );
}
