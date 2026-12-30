// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:mobile/features/updater/domain/asset_selection.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';

/// A validated manifest paired with the asset selected for this device.
final class UpdateInfo {
  /// Creates update information from [manifest] and [selection].
  const UpdateInfo({required this.manifest, required this.selection});

  /// The full validated manifest.
  final UpdateManifest manifest;

  /// The asset and expected `versionCode` chosen for this device.
  final UpdateAssetSelection selection;

  /// Release version name (`X.Y.Z`).
  String get version => manifest.version;

  /// Manifest build number.
  int get build => manifest.build;

  /// Release tag (`v<version>`).
  String get tag => manifest.tag;

  /// Publication time in UTC.
  DateTime get publishedAt => manifest.publishedAt;

  /// Sanitized, capped release notes.
  String get notes => manifest.notes;

  /// Selected asset key.
  String get assetKey => selection.assetKey;

  /// Selected asset metadata.
  UpdateAsset get asset => selection.asset;

  /// Expected SHA-256 of the selected APK.
  String get sha256 => selection.asset.sha256;

  /// Expected byte size of the selected APK.
  int get size => selection.asset.size;

  /// Expected Android `versionCode` of the selected APK.
  int get expectedVersionCode => selection.expectedVersionCode;

  /// App-private APK filename: `brick-<version>-<abi>.apk`.
  String get apkFileName => 'brick-$version-$assetKey.apk';

  @override
  String toString() =>
      'UpdateInfo(version: $version, asset: $assetKey, build: $build)';
}
