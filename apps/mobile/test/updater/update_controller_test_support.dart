// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:app_updater_android/app_updater_android.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/data/repositories/app_preferences_repository.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/features/updater/data/services/update_manifest_cache.dart';
import 'package:mobile/features/updater/data/services/updater_storage.dart';
import 'package:mobile/features/updater/domain/asset_selection.dart';
import 'package:mobile/features/updater/domain/pending_update.dart';
import 'package:mobile/features/updater/domain/update_info.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:shared_utils/shared_utils.dart' show Ok;

import 'fake_updater_transport.dart';
import 'updater_test_fixtures.dart';

/// Builds a schema-v1 manifest JSON whose selected asset matches [sha256] and
/// [size], with valid metadata for the other three required assets.
String manifestJsonFor({
  required String sha256,
  required int size,
  String assetKey = 'arm64-v8a',
  String version = testVersion,
  int build = testBuild,
}) {
  const defaultSizes = <String, int>{
    'arm64-v8a': 82000000,
    'armeabi-v7a': 76000000,
    'x86_64': 87000000,
    'universal': 239000000,
  };
  final assets = <String, Object?>{};
  var seed = 1;
  for (final key in const <String>[
    'arm64-v8a',
    'armeabi-v7a',
    'x86_64',
    'universal',
  ]) {
    assets[key] = testAssetJson(
      assetKey: key,
      version: version,
      sha256: key == assetKey ? sha256 : testSha256(seed),
      size: key == assetKey ? size : defaultSizes[key]!,
    );
    seed++;
  }
  return testManifestString(
    version: version,
    build: build,
    tag: 'v$version',
    assets: assets,
  );
}

/// Mutable clock used to test the 24-hour throttle deterministically.
final class TestClock {
  /// Creates a clock at [now].
  TestClock(this.now);

  /// Current UTC time.
  DateTime now;
}

/// Fake native host API with call counters, injectable failures, and
/// programmable verification/install results.
final class FakeAppUpdaterHostApi extends AppUpdaterHostApi {
  /// Creates a fake host API with defaults for an arm64-v8a split install of
  /// version 0.4.2 build 5.
  FakeAppUpdaterHostApi();

  /// Installed version returned by `getAppVersion`.
  AppVersionInfo version = AppVersionInfo(
    versionName: '0.4.2',
    versionCode: 2005,
  );

  /// Supported ABIs returned by `getSupportedAbis`.
  List<String> abis = <String>['arm64-v8a', 'armeabi-v7a'];

  /// Free storage bytes returned by `getFreeStorageBytes`.
  int freeStorageBytes = 1 << 40;

  /// Whether `canRequestPackageInstalls` returns true.
  bool canInstall = true;

  /// When non-null, thrown by `getAppVersion`.
  Error? versionError;

  /// When non-null, thrown by `getSupportedAbis`.
  Error? abisError;

  /// When non-null, thrown by `canRequestPackageInstalls`.
  Error? canInstallError;

  /// When non-null, thrown by `openInstallPermissionSettings`.
  Error? openSettingsError;

  /// When non-null, thrown by `verifyApk`.
  Error? verifyError;

  /// When non-null, thrown by `installApk`.
  Error? installError;

  /// When non-null, thrown by `awaitInstallResult`.
  Error? awaitError;

  /// Optional verification handler.
  ApkVerificationResult Function(
    String path,
    String expectedSha256,
    String expectedPackage,
    String expectedVersionName,
  )?
  verifyHandler;

  /// Optional first-phase install handler.
  Future<InstallResult> Function(String path)? installHandler;

  /// Optional final install-result handler.
  Future<InstallResult> Function()? awaitHandler;

  /// Number of `getAppVersion` calls.
  int getVersionCalls = 0;

  /// Number of `getSupportedAbis` calls.
  int getAbisCalls = 0;

  /// Number of `canRequestPackageInstalls` calls.
  int canInstallCalls = 0;

  /// Number of `openInstallPermissionSettings` calls.
  int openSettingsCalls = 0;

  /// Number of `verifyApk` calls.
  int verifyCalls = 0;

  /// Number of `installApk` calls.
  int installCalls = 0;

  /// Number of `awaitInstallResult` calls.
  int awaitCalls = 0;

  /// Last arguments passed to `verifyApk`.
  List<Object?>? lastVerifyArgs;

  /// Last path passed to `installApk`.
  String? lastInstallPath;

  @override
  Future<AppVersionInfo> getAppVersion() async {
    getVersionCalls++;
    final error = versionError;
    if (error != null) throw error;
    return version;
  }

  @override
  Future<List<String>> getSupportedAbis() async {
    getAbisCalls++;
    final error = abisError;
    if (error != null) throw error;
    return List<String>.from(abis);
  }

  @override
  Future<int> getFreeStorageBytes() async => freeStorageBytes;

  @override
  Future<bool> canRequestPackageInstalls() async {
    canInstallCalls++;
    final error = canInstallError;
    if (error != null) throw error;
    return canInstall;
  }

  @override
  Future<void> openInstallPermissionSettings() async {
    openSettingsCalls++;
    final error = openSettingsError;
    if (error != null) throw error;
  }

  @override
  Future<ApkVerificationResult> verifyApk(
    String path,
    String expectedSha256,
    String expectedPackage,
    String expectedVersionName,
  ) async {
    verifyCalls++;
    lastVerifyArgs = <Object?>[
      path,
      expectedSha256,
      expectedPackage,
      expectedVersionName,
    ];
    final error = verifyError;
    if (error != null) throw error;
    final handler = verifyHandler;
    if (handler != null) {
      return handler(
        path,
        expectedSha256,
        expectedPackage,
        expectedVersionName,
      );
    }
    return ApkVerificationResult(
      hashMatches: true,
      packageMatches: true,
      versionMatches: true,
      signerMatches: true,
      signerCheckSupported: true,
      archiveParsed: true,
    );
  }

  @override
  Future<InstallResult> installApk(String path) async {
    installCalls++;
    lastInstallPath = path;
    final error = installError;
    if (error != null) throw error;
    final handler = installHandler;
    if (handler != null) {
      final result = await handler(path);
      return result;
    }
    return InstallResult(
      outcome: InstallOutcome.pendingUserAction,
      statusCode: -1,
    );
  }

  @override
  Future<InstallResult> awaitInstallResult() async {
    awaitCalls++;
    final error = awaitError;
    if (error != null) throw error;
    final handler = awaitHandler;
    if (handler != null) {
      final result = await handler();
      return result;
    }
    return InstallResult(outcome: InstallOutcome.success, statusCode: 0);
  }
}

/// Preferences fake whose pending-update persistence always fails.
final class ThrowingPendingPrefs extends FakeAppPreferencesRepository {
  @override
  Future<void> setPendingUpdateJson(String? json) async {
    throw StateError('prefs failure /secret/path');
  }
}

/// Shared test harness with a real storage/cache/downloader pipeline and fake
/// native, transport, clock, connectivity, and preference boundaries.
final class UpdateTestHarness {
  UpdateTestHarness._({
    required this.hostApi,
    required this.prefs,
    required this.transport,
    required this.tempDir,
    required this.storage,
    required this.clock,
    required this.online,
    required this.payload,
    required this.payloadSha,
    required this.manifestJson,
  });

  /// Fake native plugin host API.
  final FakeAppUpdaterHostApi hostApi;

  /// Fake preferences repository.
  final FakeAppPreferencesRepository prefs;

  /// Fake HTTP transport.
  final FakeUpdaterTransport transport;

  /// Temporary app support directory.
  final Directory tempDir;

  /// Real updater storage rooted at [tempDir].
  final UpdaterStorage storage;

  /// Mutable test clock.
  final TestClock clock;

  /// Whether the fake connectivity probe reports online.
  bool online;

  /// APK payload served by the default transport handler.
  final Uint8List payload;

  /// SHA-256 of [payload].
  final String payloadSha;

  /// Default manifest JSON matching [payload].
  final String manifestJson;

  /// Provider container for the controller and its overrides.
  late ProviderContainer container;

  /// Simulates process death by disposing the container and creating a new
  /// one over the same storage, preferences, native fake, and transport.
  void restartControllerContainer() {
    container.dispose();
    container = createUpdateTestContainer(this);
  }

  /// Controller under test.
  UpdateController get controller =>
      container.read(updateControllerProvider.notifier);

  /// Current controller state.
  UpdateState get state => container.read(updateControllerProvider);

  /// Current fake time.
  DateTime get now => clock.now;

  /// Updates fake time.
  set now(DateTime value) => clock.now = value;

  /// Canonical updates directory path.
  String get updatesDir =>
      '${tempDir.path}${Platform.pathSeparator}$kUpdaterUpdatesDirectoryName';

  /// Absolute path of a direct child of the updates directory.
  String filePath(String fileName) =>
      '$updatesDir${Platform.pathSeparator}$fileName';

  /// Expected final APK path for the default arm64-v8a manifest.
  String get selectedApkPath => filePath('brick-$testVersion-arm64-v8a.apk');

  /// Runs a forced check and asserts an update becomes available.
  Future<void> driveToAvailable() async {
    await controller.check(force: true);
    expect(state, isA<UpdateAvailable>());
  }

  /// Runs check + download and asserts the APK is ready to install.
  Future<void> driveToReady() async {
    await driveToAvailable();
    await controller.download();
    expect(state, isA<UpdateReadyToInstall>());
  }

  /// Writes [json] to the real manifest cache and returns the parsed manifest.
  Future<UpdateManifest> writeCache(String json) async {
    final parsed = parseUpdateManifest(json);
    expect(parsed.isOk, isTrue);
    final manifest =
        (parsed as Ok<UpdateManifest, UpdateManifestParseError>).value;
    final wrote = await UpdateManifestCache(storage: storage).write(manifest);
    expect(wrote, isTrue);
    return manifest;
  }

  /// Selects [manifest] for the fake installed version/ABIs.
  UpdateInfo infoForManifest(UpdateManifest manifest) {
    final selection = selectAsset(
      abis: hostApi.abis,
      assets: manifest.assets,
      installedVersionCode: hostApi.version.versionCode,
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

  /// Seeds a pending APK record, cache, and APK file for reconciliation tests.
  Future<({UpdateInfo info, String path})> seedReadyOnDisk({
    String? manifestJson,
    bool writeCache = true,
    bool writeApk = true,
    bool writePending = true,
    String? pendingJsonOverride,
  }) async {
    final json = manifestJson ?? this.manifestJson;
    final parsed = parseUpdateManifest(json);
    expect(parsed.isOk, isTrue);
    final manifest =
        (parsed as Ok<UpdateManifest, UpdateManifestParseError>).value;
    if (writeCache) {
      final wrote = await UpdateManifestCache(storage: storage).write(manifest);
      expect(wrote, isTrue);
    }
    final info = infoForManifest(manifest);
    final path = filePath(info.apkFileName);
    await storage.prepare();
    if (writeApk) {
      await File(path).writeAsBytes(payload, flush: true);
    }
    if (writePending) {
      final pending = PendingUpdate.fromUpdateInfo(info, path: path);
      await prefs.setPendingUpdateJson(
        pendingJsonOverride ?? pending.toJsonString(),
      );
    }
    return (info: info, path: path);
  }

  /// Writes stale managed files that cleanup is expected to remove.
  Future<void> writeStaleFiles() async {
    await storage.prepare();
    await File(filePath('stale.apk.part')).writeAsBytes(const <int>[1, 2, 3]);
    await File(filePath('brick-0.1.0-arm64-v8a.apk'))
        .writeAsBytes(const <int>[4, 5, 6]);
  }

  /// Disposes the container and deletes the temporary directory.
  Future<void> dispose() async {
    container.dispose();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  }
}

/// Creates a harness with a fresh temp directory and a default success
/// transport serving the generated manifest and payload.
Future<UpdateTestHarness> createUpdateTestHarness({
  FakeAppUpdaterHostApi? hostApi,
  FakeAppPreferencesRepository? prefs,
  FakeUpdaterHandler? handler,
  DateTime? now,
  bool online = true,
  Future<Directory> Function()? supportDirectoryProvider,
}) async {
  final tempDir = await Directory.systemTemp.createTemp(
    'brick_update_controller_',
  );
  final storage = UpdaterStorage(
    supportDirectoryProvider: supportDirectoryProvider ?? () async => tempDir,
  );
  final fakeHost = hostApi ?? FakeAppUpdaterHostApi();
  final fakePrefs = prefs ?? FakeAppPreferencesRepository();
  final payload = fakeApkBytes(4096, seed: 5);
  final payloadSha = sha256.convert(payload).toString();
  final manifestJson = manifestJsonFor(
    sha256: payloadSha,
    size: payload.length,
  );
  final transport = FakeUpdaterTransport(
    handler ??
        (uri, headers) async {
          if (uri.path.endsWith('update.json')) {
            return fakeResponse(body: manifestJson);
          }
          if (uri.path.endsWith('.apk')) {
            return fakeResponse(stream: Stream<List<int>>.value(payload));
          }
          return fakeResponse(statusCode: 404);
        },
  );
  final harness = UpdateTestHarness._(
    hostApi: fakeHost,
    prefs: fakePrefs,
    transport: transport,
    tempDir: tempDir,
    storage: storage,
    clock: TestClock(now ?? DateTime.utc(2026, 12, 30, 12)),
    online: online,
    payload: payload,
    payloadSha: payloadSha,
    manifestJson: manifestJson,
  );
  harness.container = createUpdateTestContainer(harness);
  return harness;
}

/// Creates a fresh provider container over [harness]'s existing fakes.
ProviderContainer createUpdateTestContainer(UpdateTestHarness harness) {
  return ProviderContainer(
    overrides: [
      appPreferencesRepositoryProvider.overrideWithValue(harness.prefs),
      appUpdaterProvider.overrideWithValue(
        AppUpdater(hostApi: harness.hostApi),
      ),
      updaterStorageProvider.overrideWithValue(harness.storage),
      updaterHttpTransportProvider.overrideWithValue(harness.transport),
      updaterClockProvider.overrideWithValue(() => harness.clock.now),
      updaterOnlineCheckProvider.overrideWithValue(() async => harness.online),
    ],
  );
}
