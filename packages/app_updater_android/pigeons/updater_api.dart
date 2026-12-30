// SPDX-License-Identifier: GPL-3.0-or-later
//
// U1-T1 — Pigeon schema for the Brick VPN Android in-app updater plugin.
//
// ARCHITECTURE.md Section 3.5 requires Pigeon-generated type-safe interfaces;
// hand-written MethodChannel string keys or raw argument maps are forbidden.
//
// CODEGEN IS MANUAL, NOT A BUILD HOOK:
//   cd packages/app_updater_android && dart run pigeon --input pigeons/updater_api.dart
//   dart format lib/src/updater_api.g.dart
//
// The second command keeps Pigeon's raw Dart output compliant with the
// workspace `dart format --set-exit-if-changed` check.
//
// The generated lib/src/updater_api.g.dart and
// android/src/main/kotlin/dev/brickvpn/updater/UpdaterApi.g.kt are committed
// (matching the repo's Riverpod/Pigeon convention) and must not be edited by
// hand.
//
// TYPE VOCABULARY: native-shaped, no app/domain models and no file contents.
// The native layer never logs or returns paths, URLs, or exception strings;
// `detail` and `reasonCode` are short machine codes only.

import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/updater_api.g.dart',
    dartOptions: DartOptions(),
    kotlinOut: 'android/src/main/kotlin/dev/brickvpn/updater/UpdaterApi.g.kt',
    kotlinOptions: KotlinOptions(package: 'dev.brickvpn.updater'),
    // The Dart package name (not the Android package). Channel names derive
    // from it: dev.flutter.pigeon.app_updater_android.<Api>.<method>.
    dartPackageName: 'app_updater_android',
  ),
)

/// Installed application version as reported by Android's PackageManager.
class AppVersionInfo {
  AppVersionInfo({required this.versionName, required this.versionCode});

  /// Installed `versionName` (semver `X.Y.Z`).
  String versionName;

  /// Installed `longVersionCode`, including split-ABI offsets
  /// (e.g. 2005 for arm64-v8a build 5).
  int versionCode;
}

/// Result of the native APK verification pass.
///
/// Every boolean is computed independently so the Dart layer can apply its
/// API-level policy (API 24–27 have no signer pin check on the host side; the
/// system installer still enforces signer continuity on install).
class ApkVerificationResult {
  ApkVerificationResult({
    required this.hashMatches,
    required this.packageMatches,
    required this.versionMatches,
    required this.signerMatches,
    required this.signerCheckSupported,
    required this.archiveParsed,
    this.detail,
  });

  /// Streaming SHA-256 of the file matches `expectedSha256` (case-insensitive).
  bool hashMatches;

  /// Archive package name equals `expectedPackage`.
  bool packageMatches;

  /// Archive `versionName` equals `expectedVersionName` AND its version code
  /// is strictly greater than the installed version code.
  bool versionMatches;

  /// Single signer certificate matches the pinned production fingerprint.
  /// Always `false` when [signerCheckSupported] is `false`.
  bool signerMatches;

  /// `true` on API 28+; `false` on API 24–27.
  bool signerCheckSupported;

  /// `false` when `getPackageArchiveInfo` returned `null` (hard failure;
  /// all other match flags are then `false` as well).
  bool archiveParsed;

  /// Short machine code (for example `hash_mismatch`, `parse_failed`,
  /// `signer_mismatch`, `signer_check_unsupported`); never a path or URL.
  String? detail;
}

/// Outcome of a PackageInstaller session, mapped from
/// `PackageInstaller.EXTRA_STATUS` (plus the API 36.1 developer-verification
/// reason extra).
enum InstallOutcome {
  /// The package was installed (the app process is normally replaced).
  success,

  /// The system install dialog was launched; the final outcome arrives later
  /// through [AppUpdaterHostApi.awaitInstallResult].
  pendingUserAction,

  /// Device policy, Play Protect/verifier, or Android Advanced Protection
  /// blocked the install.
  blocked,

  /// API 36.1+ developer verification rejected the install; `reasonCode`
  /// carries `EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON`.
  developerVerificationFailed,

  /// The user dismissed or aborted the system install dialog.
  cancelled,

  /// Any other failure; `statusCode` carries the raw status value.
  failed,
}

/// Result of an install session status broadcast.
class InstallResult {
  InstallResult({
    required this.outcome,
    required this.statusCode,
    this.reasonCode,
  });

  /// Mapped outcome.
  InstallOutcome outcome;

  /// Raw `PackageInstaller.EXTRA_STATUS` value (0 when not applicable).
  int statusCode;

  /// String form of `EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON` when
  /// present on a `developerVerificationFailed` outcome; otherwise null.
  String? reasonCode;
}

/// Commands Flutter invokes on the Android updater host.
@HostApi()
abstract class AppUpdaterHostApi {
  /// Reads the installed app's `versionName` and `longVersionCode`.
  AppVersionInfo getAppVersion();

  /// Returns `Build.SUPPORTED_ABIS` in preference order.
  List<String> getSupportedAbis();

  /// Available bytes on the app-private filesystem (`StatFs`).
  int getFreeStorageBytes();

  /// API 26+: `PackageManager.canRequestPackageInstalls()`; API 24–25: true.
  bool canRequestPackageInstalls();

  /// Opens the system "Install unknown apps" settings screen for this app
  /// (API 26+) or the security settings screen (API 24–25).
  void openInstallPermissionSettings();

  /// Verifies the APK at [path] without installing it. Runs on
  /// `Dispatchers.IO`; never logs or returns the path.
  @async
  ApkVerificationResult verifyApk(
    String path,
    String expectedSha256,
    String expectedPackage,
    String expectedVersionName,
  );

  /// Starts a `MODE_FULL_INSTALL` PackageInstaller session with
  /// `USER_ACTION_REQUIRED` (API 31+) and returns the first status broadcast.
  ///
  /// On API 31+ the first status is normally `pendingUserAction` (the system
  /// confirmation dialog was launched). The caller then awaits the final
  /// outcome with [awaitInstallResult]. On API 24–30, or when the session
  /// fails before any dialog, the first status can already be final.
  @async
  InstallResult installApk(String path);

  /// Awaits the final status of the session started by [installApk] after a
  /// `pendingUserAction` result.
  ///
  /// This is a two-phase completion because Pigeon `@async` returns a single
  /// value: `installApk` reports that the system dialog is showing, and this
  /// call reports the user's decision (success, cancelled, blocked, or
  /// developer-verification failure). If no session is awaiting a final
  /// result, returns `failed` with status code 0.
  @async
  InstallResult awaitInstallResult();
}
