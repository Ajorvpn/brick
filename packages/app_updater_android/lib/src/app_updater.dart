// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:app_updater_android/src/updater_api.g.dart';

/// Typed, injectable client over the generated [AppUpdaterHostApi].
///
/// The app's updater controller (U2-T4) depends on this wrapper rather than on
/// the generated host API directly, so tests can inject a fake
/// [AppUpdaterHostApi] without touching platform channels.
class AppUpdater {
  /// Creates an [AppUpdater] backed by [hostApi] (defaults to the real
  /// Pigeon platform-channel client).
  AppUpdater({AppUpdaterHostApi? hostApi})
      : _hostApi = hostApi ?? AppUpdaterHostApi();

  final AppUpdaterHostApi _hostApi;

  /// Reads the installed app version from Android's `PackageManager`.
  Future<AppVersionInfo> getAppVersion() => _hostApi.getAppVersion();

  /// Returns `Build.SUPPORTED_ABIS` in preference order.
  Future<List<String>> getSupportedAbis() => _hostApi.getSupportedAbis();

  /// Available bytes on the app-private filesystem.
  Future<int> getFreeStorageBytes() => _hostApi.getFreeStorageBytes();

  /// Whether this app may request installs of unknown packages.
  Future<bool> canRequestPackageInstalls() =>
      _hostApi.canRequestPackageInstalls();

  /// Opens the system "Install unknown apps" screen for this app.
  Future<void> openInstallPermissionSettings() =>
      _hostApi.openInstallPermissionSettings();

  /// Verifies the APK at [path] against the expected SHA-256, package name,
  /// and version name. Never logs or returns the path.
  Future<ApkVerificationResult> verifyApk({
    required String path,
    required String expectedSha256,
    required String expectedPackage,
    required String expectedVersionName,
  }) =>
      _hostApi.verifyApk(
        path,
        expectedSha256,
        expectedPackage,
        expectedVersionName,
      );

  /// Starts the user-confirmed system install of the APK at [path].
  ///
  /// Returns `pendingUserAction` once the system dialog is showing; call
  /// [awaitInstallResult] to receive the final outcome.
  Future<InstallResult> installApk({required String path}) =>
      _hostApi.installApk(path);

  /// Awaits the final outcome after [installApk] returned
  /// `pendingUserAction`.
  Future<InstallResult> awaitInstallResult() => _hostApi.awaitInstallResult();
}
