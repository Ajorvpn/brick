// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/domain/asset_selection.dart';
import 'package:mobile/features/updater/domain/update_info.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:mobile/features/updater/presentation/widgets/update_presentation.dart';
import 'package:shared_utils/shared_utils.dart' show Ok;

import '../localization_test_harness.dart';
import 'updater_test_fixtures.dart';

/// Loader serving the same English map as `en.json`, including `updater.*`.
TestAssetLoader updaterTestAssetLoader() => TestAssetLoader();

/// Builds a valid [UpdateInfo] for widget tests.
UpdateInfo testUpdateInfo({
  String version = '0.4.3',
  int build = 6,
  String notes = '- Faster startup\n- Bug fixes',
  int size = 82000000,
}) {
  final assets = <String, Object?>{
    'arm64-v8a': testAssetJson(
      assetKey: 'arm64-v8a',
      version: version,
      size: size,
      sha256: testSha256(9),
    ),
    'armeabi-v7a': testAssetJson(assetKey: 'armeabi-v7a', version: version),
    'x86_64': testAssetJson(assetKey: 'x86_64', version: version),
    'universal': testAssetJson(assetKey: 'universal', version: version),
  };
  final json = testManifestString(
    version: version,
    build: build,
    tag: 'v$version',
    notes: notes,
    assets: assets,
  );
  final parsed = parseUpdateManifest(json);
  expect(parsed.isOk, isTrue);
  final manifest =
      (parsed as Ok<UpdateManifest, UpdateManifestParseError>).value;
  final selection = selectAsset(
    abis: const <String>['arm64-v8a'],
    assets: manifest.assets,
    installedVersionCode: 2005,
    build: manifest.build,
  );
  expect(selection.isOk, isTrue);
  return UpdateInfo(
    manifest: manifest,
    selection:
        (selection as Ok<UpdateAssetSelection, UpdateAssetSelectionFailure>)
            .value,
  );
}

/// Scriptable [UpdateController] double that records UI-triggered calls.
final class FakeUpdateController extends UpdateController {
  /// Creates a fake controller starting in the given state.
  FakeUpdateController(this._initial);

  final UpdateState _initial;

  /// Every method invocation recorded as a short machine string.
  final List<String> calls = <String>[];

  /// Optional callback invoked by [check].
  Future<void> Function()? onCheck;

  /// Optional callback invoked by [download].
  Future<void> Function()? onDownload;

  /// Optional callback invoked by [install].
  Future<void> Function()? onInstall;

  /// Optional callback invoked by [skip].
  Future<void> Function()? onSkip;

  /// Optional callback invoked by [later].
  Future<void> Function()? onLater;

  @override
  String? dismissedVersion;

  @override
  UpdateState build() => _initial;

  /// Pushes a new state as the real controller would after an operation.
  void emit(UpdateState next) {
    if (state == next) return;
    state = next;
  }

  /// Returns the info carried by the current state, when present.
  UpdateInfo? get currentInfo => updateInfoOf(state);

  @override
  Future<void> check({bool force = false}) async {
    calls.add(force ? 'check:force' : 'check');
    await onCheck?.call();
  }

  @override
  Future<void> download() async {
    calls.add('download');
    await onDownload?.call();
  }

  @override
  Future<void> cancelDownload() async {
    calls.add('cancelDownload');
  }

  @override
  Future<void> install({bool openSettingsIfMissing = true}) async {
    calls.add(openSettingsIfMissing ? 'install' : 'install:noOpenSettings');
    await onInstall?.call();
  }

  @override
  Future<void> openInstallPermissionSettings() async {
    calls.add('openInstallPermissionSettings');
  }

  @override
  Future<void> skip() async {
    calls.add('skip');
    await onSkip?.call();
  }

  @override
  Future<void> later() async {
    calls.add('later');
    final info = currentInfo;
    if (info != null) dismissedVersion = info.version;
    await onLater?.call();
  }

  @override
  Future<void> reconcileOnStartup() async {
    calls.add('reconcileOnStartup');
  }

  @override
  Future<void> cleanup() async {
    calls.add('cleanup');
  }
}
