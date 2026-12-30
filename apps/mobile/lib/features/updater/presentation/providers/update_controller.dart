// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:app_updater_android/app_updater_android.dart';
import 'package:mobile/core/data/repositories/app_preferences_repository.dart';
import 'package:mobile/core/network/network_status.dart';
import 'package:mobile/core/network/network_status_provider.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/features/updater/data/services/apk_downloader.dart';
import 'package:mobile/features/updater/data/services/update_manifest_cache.dart';
import 'package:mobile/features/updater/data/services/update_manifest_fetcher.dart';
import 'package:mobile/features/updater/data/services/updater_http_transport.dart';
import 'package:mobile/features/updater/data/services/updater_storage.dart';
import 'package:mobile/features/updater/domain/asset_selection.dart';
import 'package:mobile/features/updater/domain/pending_update.dart';
import 'package:mobile/features/updater/domain/semver.dart';
import 'package:mobile/features/updater/domain/update_info.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

part 'update_controller.g.dart';

/// Provides the native updater client.
@Riverpod(keepAlive: true)
AppUpdater appUpdater(Ref ref) => AppUpdater();

/// Provides app-private updater storage.
@Riverpod(keepAlive: true)
UpdaterStorage updaterStorage(Ref ref) => UpdaterStorage();

/// Provides the HTTP transport shared by the manifest fetcher and downloader.
@Riverpod(keepAlive: true)
UpdaterHttpTransport updaterHttpTransport(Ref ref) {
  final transport = HttpClientUpdaterTransport();
  ref.onDispose(transport.close);
  return transport;
}

/// Provides the three-mirror manifest fetcher.
@Riverpod(keepAlive: true)
UpdateManifestFetcher updateManifestFetcher(Ref ref) {
  return UpdateManifestFetcher(
    transport: ref.watch(updaterHttpTransportProvider),
  );
}

/// Provides the validated app-private manifest cache.
@Riverpod(keepAlive: true)
UpdateManifestCache updateManifestCache(Ref ref) {
  return UpdateManifestCache(storage: ref.watch(updaterStorageProvider));
}

/// Provides the streaming, SHA-256-verifying APK downloader.
@Riverpod(keepAlive: true)
ApkDownloader apkDownloader(Ref ref) {
  final updater = ref.watch(appUpdaterProvider);
  return ApkDownloader(
    transport: ref.watch(updaterHttpTransportProvider),
    storage: ref.watch(updaterStorageProvider),
    freeStorageBytes: updater.getFreeStorageBytes,
  );
}

/// Provides the clock used for the 24-hour update-check throttle.
@Riverpod(keepAlive: true)
DateTime Function() updaterClock(Ref ref) => DateTime.now;

/// Provides a connectivity probe for automatic versus manual update checks.
///
/// Fails open (`true`) when the connectivity plugin is unavailable so the
/// fetch itself decides; automatic checks still fail silently on network
/// errors.
@Riverpod(keepAlive: true)
Future<bool> Function() updaterOnlineCheck(Ref ref) {
  final source = ref.watch(connectivitySourceProvider);
  return () async {
    try {
      final results = await source.checkConnectivity();
      return mapConnectivity(results) == NetworkStatus.online;
    } on Object {
      return true;
    }
  };
}

/// Runs startup reconciliation followed by the throttled update check with a
/// 10-second deadline.
///
/// Both controller operations share the serialized queue, so the check always
/// observes the reconciled state. The task is fire-and-forget from
/// `AppShell` after the first frame.
@Riverpod(keepAlive: true)
Future<void> Function() updaterStartupTask(Ref ref) {
  return () async {
    final controller = ref.read(updateControllerProvider.notifier);
    await Future.wait<void>(<Future<void>>[
      controller.reconcileOnStartup(),
      controller.check(),
    ]).timeout(const Duration(seconds: 10));
  };
}

/// Orchestrates update checks, downloads, verification, installs, and startup
/// reconciliation per `UPDATER_ROADMAP.md` $3.4.
///
/// Every operation runs through one serialized queue. Checks, downloads, and
/// installs are single-flight so repeated taps are no-ops. Cancellation flips
/// the active download token immediately and then waits for the serialized
/// operation to clean up.
@Riverpod(keepAlive: true)
class UpdateController extends _$UpdateController {
  static final RegExp _machineCodePattern = RegExp(r'^[A-Za-z0-9_.:-]{1,64}$');
  static const Duration _checkThrottle = Duration(hours: 24);

  UpdateInfo? _currentInfo;
  String? _pendingPath;
  String? _dismissedVersion;
  ApkDownloadCancellation? _downloadCancellation;
  Future<void>? _checkInFlight;
  Future<void>? _downloadInFlight;
  Future<void>? _installInFlight;
  Future<void>? _skipInFlight;
  Future<void>? _reconcileInFlight;
  Future<void>? _cleanupInFlight;
  Future<void> _tail = Future<void>.value();

  @override
  UpdateState build() {
    ref.onDispose(() {
      _downloadCancellation?.cancel();
    });
    return const UpdateIdle();
  }

  /// The version dismissed with [later] for this app session, if any.
  ///
  /// Dismissal is intentionally not persisted: the home banner reappears on
  /// the next launch when the cached manifest still advertises the update.
  String? get dismissedVersion => _dismissedVersion;

  /// Checks for a newer release.
  ///
  /// With [force] `false` this is the throttled automatic check: it skips
  /// when a successful check happened within 24 hours and silently no-ops
  /// when offline. With [force] `true` it bypasses the throttle and reports
  /// offline as a typed failure. Concurrent calls share one in-flight check.
  Future<void> check({bool force = false}) {
    final existing = _checkInFlight;
    if (existing != null) return existing;
    late final Future<void> future;
    future = _enqueue(() => _checkLocked(force: force)).whenComplete(() {
      if (identical(_checkInFlight, future)) _checkInFlight = null;
    });
    _checkInFlight = future;
    return future;
  }

  /// Downloads, verifies, and prepares the available update for installation.
  ///
  /// Retries are allowed from a failed download or verification state while
  /// the selected [UpdateInfo] is still known. Concurrent calls share one
  /// in-flight download so double taps are no-ops.
  Future<void> download() {
    final existing = _downloadInFlight;
    if (existing != null) return existing;
    final cancellation = ApkDownloadCancellation();
    _downloadCancellation = cancellation;
    late final Future<void> future;
    future = _enqueue(() => _downloadLocked(cancellation)).whenComplete(() {
      if (identical(_downloadInFlight, future)) _downloadInFlight = null;
      if (identical(_downloadCancellation, cancellation)) {
        _downloadCancellation = null;
      }
    });
    _downloadInFlight = future;
    return future;
  }

  /// Cancels an in-progress download and waits for its cleanup to finish.
  ///
  /// Safe to call when no download is active (no-op) and safe to call more
  /// than once.
  Future<void> cancelDownload() async {
    final cancellation = _downloadCancellation;
    if (cancellation == null) return;
    cancellation.cancel();
    final inFlight = _downloadInFlight;
    if (inFlight != null) await inFlight;
  }

  /// Starts the user-confirmed system install of the verified pending APK.
  ///
  /// If the "Install unknown apps" permission is missing, transitions to
  /// [UpdateAwaitingPermission] and — unless [openSettingsIfMissing] is
  /// `false` — opens the system settings screen. Calling [install] again after
  /// granting the permission continues the install; the UI passes
  /// [openSettingsIfMissing] `false` on app resume so returning without
  /// granting does not reopen settings.
  /// Install failures keep the verified APK and pending record for retry.
  /// Concurrent calls share one in-flight install so double taps are no-ops.
  Future<void> install({bool openSettingsIfMissing = true}) {
    final existing = _installInFlight;
    if (existing != null) return existing;
    late final Future<void> future;
    future =
        _enqueue(
          () => _installLocked(openSettingsIfMissing: openSettingsIfMissing),
        ).whenComplete(() {
          if (identical(_installInFlight, future)) _installInFlight = null;
        });
    _installInFlight = future;
    return future;
  }

  /// Opens Android's "Install unknown apps" settings for this app.
  ///
  /// Best effort; errors are swallowed because the UI keeps the permission
  /// explanation visible.
  Future<void> openInstallPermissionSettings() async {
    if (!ref.mounted) return;
    try {
      await ref.read(appUpdaterProvider).openInstallPermissionSettings();
    } on Object {
      // Best effort.
    }
  }

  /// Skips the current update version until a newer version is published.
  ///
  /// Persists `skippedUpdateVersion` and transitions to [UpdateUpToDate].
  Future<void> skip() {
    final existing = _skipInFlight;
    if (existing != null) return existing;
    late final Future<void> future;
    future = _enqueue(_skipLocked).whenComplete(() {
      if (identical(_skipInFlight, future)) _skipInFlight = null;
    });
    _skipInFlight = future;
    return future;
  }

  /// Dismisses the current update banner for this app session only.
  ///
  /// Does not persist anything, delete the APK, or change [state].
  Future<void> later() async {
    final current = state;
    if (current is UpdateAvailable) {
      _dismissedVersion = current.info.version;
    } else if (current is UpdateReadyToInstall) {
      _dismissedVersion = current.info.version;
    } else if (current is UpdateFailed &&
        _pendingPath == null &&
        _currentInfo != null) {
      _dismissedVersion = _currentInfo!.version;
    }
  }

  /// Reconciles persisted update state on startup before checks and cleanup.
  ///
  /// Reconstructs [UpdateReadyToInstall] from a surviving verified APK, clears
  /// stale state when the installed version already caught up, exposes a
  /// cached newer manifest as [UpdateAvailable] even offline, and only then
  /// removes unreferenced files.
  Future<void> reconcileOnStartup() {
    final existing = _reconcileInFlight;
    if (existing != null) return existing;
    late final Future<void> future;
    future = _enqueue(_reconcileLocked).whenComplete(() {
      if (identical(_reconcileInFlight, future)) _reconcileInFlight = null;
    });
    _reconcileInFlight = future;
    return future;
  }

  /// Removes stale `.part` files and unreferenced APKs.
  ///
  /// Serialized with all other operations, so it never runs while a download,
  /// verification, or install is active. Always preserves the cache, the
  /// active path, and the pending verified APK.
  Future<void> cleanup() {
    final existing = _cleanupInFlight;
    if (existing != null) return existing;
    late final Future<void> future;
    future = _enqueue(_cleanupLocked).whenComplete(() {
      if (identical(_cleanupInFlight, future)) _cleanupInFlight = null;
    });
    _cleanupInFlight = future;
    return future;
  }

  Future<void> _checkLocked({required bool force}) async {
    if (!ref.mounted) return;
    final current = state;
    if (_pendingPath != null ||
        current is UpdateDownloading ||
        current is UpdateVerifying ||
        current is UpdateReadyToInstall ||
        current is UpdateAwaitingPermission ||
        current is UpdateInstalling ||
        current is UpdateAwaitingUserConfirmation) {
      return;
    }
    final prefs = ref.read(appPreferencesRepositoryProvider);
    final now = ref.read(updaterClockProvider)().toUtc();
    if (!force) {
      DateTime? last;
      try {
        last = prefs.getLastUpdateCheckAt();
      } on Object {
        last = null;
      }
      if (last != null) {
        final elapsed = now.difference(last);
        if (!elapsed.isNegative && elapsed < _checkThrottle) {
          return;
        }
      }
      if (!await _isOnline()) return;
    } else {
      if (!await _isOnline()) {
        _currentInfo = null;
        _pendingPath = null;
        _setState(const UpdateFailed(UpdateOfflineFailure()));
        return;
      }
    }
    if (!ref.mounted) return;
    if (_pendingPath != null) return;
    _currentInfo = null;
    _pendingPath = null;
    _setState(const UpdateChecking());
    final UpdateManifest manifest;
    try {
      final result = await ref.read(updateManifestFetcherProvider).fetch();
      if (result.isErr) {
        final failure =
            (result as Err<UpdateManifest, UpdateManifestFetchFailure>).error;
        _setState(
          UpdateFailed(
            UpdateCheckFailure(
              reason: _mapFetchFailure(failure),
              statusCode: failure.statusCode,
            ),
          ),
        );
        return;
      }
      manifest =
          (result as Ok<UpdateManifest, UpdateManifestFetchFailure>).value;
    } on Object {
      _setState(
        const UpdateFailed(
          UpdateCheckFailure(reason: UpdateCheckFailureReason.network),
        ),
      );
      return;
    }
    if (!ref.mounted) return;
    try {
      await prefs.setLastUpdateCheckAt(now);
    } on Object {
      // Throttle bookkeeping failure must not discard a valid manifest.
    }
    try {
      await ref.read(updateManifestCacheProvider).write(manifest);
    } on Object {
      // Cache is best-effort for offline/startup; current result is valid.
    }
    final AppVersionInfo installed;
    final List<String> abis;
    try {
      final updater = ref.read(appUpdaterProvider);
      installed = await updater.getAppVersion();
      abis = await updater.getSupportedAbis();
    } on Object {
      _setState(
        const UpdateFailed(
          UpdateCheckFailure(
            reason: UpdateCheckFailureReason.deviceInfoUnavailable,
          ),
        ),
      );
      return;
    }
    final installedComparison = _compareInstalledTo(
      installed,
      manifest.version,
    );
    if (installedComparison != null && installedComparison >= 0) {
      _setState(const UpdateUpToDate());
      return;
    }
    if (await _isVersionSkipped(prefs, manifest.version)) {
      _setState(const UpdateUpToDate());
      return;
    }
    final selectionResult = selectAsset(
      abis: abis,
      assets: manifest.assets,
      installedVersionCode: installed.versionCode,
      build: manifest.build,
    );
    if (selectionResult.isErr) {
      final failure =
          (selectionResult
                  as Err<UpdateAssetSelection, UpdateAssetSelectionFailure>)
              .error;
      _setState(_stateForSelectionFailure(failure));
      return;
    }
    final selection =
        (selectionResult
                as Ok<UpdateAssetSelection, UpdateAssetSelectionFailure>)
            .value;
    final info = UpdateInfo(manifest: manifest, selection: selection);
    _currentInfo = info;
    _pendingPath = null;
    if (_dismissedVersion != null && _dismissedVersion != info.version) {
      _dismissedVersion = null;
    }
    _setState(UpdateAvailable(info: info));
  }

  Future<void> _downloadLocked(ApkDownloadCancellation cancellation) async {
    if (!ref.mounted) return;
    final current = state;
    final UpdateInfo? candidate;
    if (current is UpdateAvailable) {
      candidate = current.info;
    } else if (current is UpdateFailed &&
        _pendingPath == null &&
        _currentInfo != null) {
      candidate = _currentInfo;
    } else {
      return;
    }
    if (candidate == null) return;
    final info = candidate;
    _currentInfo = info;
    _pendingPath = null;
    _setState(
      UpdateDownloading(
        info: info,
        progress: UpdateDownloadProgress(
          receivedBytes: 0,
          totalBytes: info.size,
        ),
      ),
    );
    if (cancellation.isCancelled) {
      _setState(UpdateAvailable(info: info));
      return;
    }
    final storage = ref.read(updaterStorageProvider);
    final downloader = ref.read(apkDownloaderProvider);
    final Result<DownloadedApk, ApkDownloadFailure> result;
    try {
      result = await downloader.download(
        url: info.asset.url,
        expectedSha256: info.sha256,
        expectedSize: info.size,
        fileName: info.apkFileName,
        cancellation: cancellation,
        onProgress: (receivedBytes, totalBytes) {
          if (!ref.mounted) return;
          final currentState = state;
          if (currentState is UpdateDownloading &&
              identical(currentState.info, info)) {
            _setState(
              UpdateDownloading(
                info: info,
                progress: UpdateDownloadProgress(
                  receivedBytes: receivedBytes,
                  totalBytes: totalBytes > 0 ? totalBytes : info.size,
                ),
              ),
            );
          }
        },
      );
    } on Object {
      _setState(
        const UpdateFailed(
          UpdateDownloadFailure(ApkDownloadFailureReason.ioFailure),
        ),
      );
      return;
    }
    if (result.isErr) {
      final failure = (result as Err<DownloadedApk, ApkDownloadFailure>).error;
      if (failure.reason == ApkDownloadFailureReason.cancelled) {
        _setState(UpdateAvailable(info: info));
      } else {
        _setState(
          UpdateFailed(
            UpdateDownloadFailure(
              failure.reason,
              statusCode: failure.statusCode,
            ),
          ),
        );
      }
      return;
    }
    final downloaded = (result as Ok<DownloadedApk, ApkDownloadFailure>).value;
    if (!ref.mounted) {
      await _deleteApkPath(storage, downloaded.path);
      return;
    }
    if (cancellation.isCancelled) {
      await _deleteApkPath(storage, downloaded.path);
      _setState(UpdateAvailable(info: info));
      return;
    }
    _setState(UpdateVerifying(info: info, apkPath: downloaded.path));
    if (downloaded.sha256 != info.sha256 || downloaded.size != info.size) {
      await _deleteApkPath(storage, downloaded.path);
      _setState(
        const UpdateFailed(
          UpdateVerifyFailure(detail: 'size_or_hash_mismatch'),
        ),
      );
      return;
    }
    final safePath = await storage.resolveSafeApkPath(
      downloaded.path,
      expectedSize: info.size,
    );
    if (safePath == null) {
      await _deleteApkPath(storage, downloaded.path);
      _setState(const UpdateFailed(UpdateVerifyFailure(detail: 'unsafe_path')));
      return;
    }
    final ApkVerificationResult verification;
    try {
      verification = await ref
          .read(appUpdaterProvider)
          .verifyApk(
            path: safePath,
            expectedSha256: info.sha256,
            expectedPackage: kUpdaterPackageName,
            expectedVersionName: info.version,
          );
    } on Object {
      await _deleteApkPath(storage, safePath);
      _setState(
        const UpdateFailed(UpdateVerifyFailure(detail: 'platform_error')),
      );
      return;
    }
    if (!ref.mounted) {
      await _deleteApkPath(storage, safePath);
      return;
    }
    if (cancellation.isCancelled) {
      await _deleteApkPath(storage, safePath);
      _setState(UpdateAvailable(info: info));
      return;
    }
    if (!_isVerificationSuccessful(verification)) {
      await _deleteApkPath(storage, safePath);
      _setState(
        UpdateFailed(
          UpdateVerifyFailure(detail: _verificationFailureDetail(verification)),
        ),
      );
      return;
    }
    final pending = PendingUpdate.fromUpdateInfo(info, path: safePath);
    final prefs = ref.read(appPreferencesRepositoryProvider);
    try {
      await prefs.setPendingUpdateJson(pending.toJsonString());
    } on Object {
      await _deleteApkPath(storage, safePath);
      _setState(
        const UpdateFailed(UpdateStorageFailure(UpdateStorageStage.download)),
      );
      return;
    }
    if (!ref.mounted) {
      await _deleteApkPath(storage, safePath);
      await _clearPendingRecord(prefs);
      return;
    }
    if (cancellation.isCancelled) {
      await _deleteApkPath(storage, safePath);
      await _clearPendingRecord(prefs);
      _setState(UpdateAvailable(info: info));
      return;
    }
    _pendingPath = safePath;
    _currentInfo = info;
    _setState(UpdateReadyToInstall(info: info, apkPath: safePath));
  }

  Future<void> _installLocked({required bool openSettingsIfMissing}) async {
    if (!ref.mounted) return;
    final current = state;
    final UpdateInfo info;
    final String storedPath;
    if (current is UpdateReadyToInstall) {
      info = current.info;
      storedPath = current.apkPath;
    } else if (current is UpdateAwaitingPermission) {
      info = current.info;
      storedPath = current.apkPath;
    } else if (current is UpdateFailed &&
        _pendingPath != null &&
        _currentInfo != null) {
      info = _currentInfo!;
      storedPath = _pendingPath!;
    } else {
      return;
    }
    final storage = ref.read(updaterStorageProvider);
    final updater = ref.read(appUpdaterProvider);
    final prefs = ref.read(appPreferencesRepositoryProvider);
    final safePath = await storage.resolveSafeApkPath(
      storedPath,
      expectedSize: info.size,
    );
    if (safePath == null) {
      await _clearPendingApk(storage, prefs, storedPath);
      _pendingPath = null;
      _currentInfo = info;
      _setState(
        const UpdateFailed(UpdateVerifyFailure(detail: 'pending_missing')),
      );
      return;
    }
    _pendingPath = safePath;
    _currentInfo = info;
    final bool canInstall;
    try {
      canInstall = await updater.canRequestPackageInstalls();
    } on Object {
      _setState(const UpdateFailed(UpdateInstallFailure(statusCode: 0)));
      return;
    }
    if (!canInstall) {
      _setState(UpdateAwaitingPermission(info: info, apkPath: safePath));
      if (openSettingsIfMissing) {
        try {
          await updater.openInstallPermissionSettings();
        } on Object {
          // Best effort; the UI keeps the permission explanation visible.
        }
      }
      return;
    }
    final revalidated = await storage.resolveSafeApkPath(
      safePath,
      expectedSize: info.size,
    );
    if (revalidated == null) {
      await _clearPendingApk(storage, prefs, safePath);
      _pendingPath = null;
      _currentInfo = info;
      _setState(
        const UpdateFailed(UpdateVerifyFailure(detail: 'pending_missing')),
      );
      return;
    }
    _pendingPath = revalidated;
    _setState(UpdateInstalling(info: info, apkPath: revalidated));
    final InstallResult first;
    try {
      first = await updater.installApk(path: revalidated);
    } on Object {
      _setState(const UpdateFailed(UpdateInstallFailure(statusCode: 0)));
      return;
    }
    var finalResult = first;
    if (first.outcome == InstallOutcome.pendingUserAction) {
      _setState(
        UpdateAwaitingUserConfirmation(info: info, apkPath: revalidated),
      );
      try {
        finalResult = await updater.awaitInstallResult();
      } on Object {
        _setState(const UpdateFailed(UpdateInstallFailure(statusCode: 0)));
        return;
      }
    }
    await _handleInstallOutcome(finalResult, info, revalidated, storage, prefs);
  }

  Future<void> _handleInstallOutcome(
    InstallResult result,
    UpdateInfo info,
    String apkPath,
    UpdaterStorage storage,
    AppPreferencesRepository prefs,
  ) async {
    if (result.outcome == InstallOutcome.success) {
      await _clearPendingRecord(prefs);
      await _deleteApkPath(storage, apkPath);
      _pendingPath = null;
      _currentInfo = null;
      _dismissedVersion = null;
      _setState(const UpdateUpToDate());
      return;
    }
    _pendingPath = apkPath;
    _currentInfo = info;
    switch (result.outcome) {
      case InstallOutcome.blocked:
        _setState(
          UpdateFailed(UpdateBlockedFailure(statusCode: result.statusCode)),
        );
      case InstallOutcome.developerVerificationFailed:
        _setState(
          UpdateFailed(
            UpdateDeveloperVerificationFailure(
              statusCode: result.statusCode,
              reasonCode: _sanitizeMachineCode(result.reasonCode),
            ),
          ),
        );
      case InstallOutcome.cancelled:
        _setState(
          UpdateFailed(UpdateCancelledFailure(statusCode: result.statusCode)),
        );
      case InstallOutcome.failed:
      case InstallOutcome.pendingUserAction:
        _setState(
          UpdateFailed(UpdateInstallFailure(statusCode: result.statusCode)),
        );
      case InstallOutcome.success:
        break;
    }
  }

  Future<void> _skipLocked() async {
    if (!ref.mounted) return;
    final current = state;
    final UpdateInfo? info;
    if (current is UpdateAvailable) {
      info = current.info;
    } else if (current is UpdateFailed &&
        _pendingPath == null &&
        _currentInfo != null) {
      info = _currentInfo;
    } else {
      return;
    }
    if (info == null) return;
    final prefs = ref.read(appPreferencesRepositoryProvider);
    try {
      await prefs.setSkippedUpdateVersion(info.version);
    } on Object {
      _setState(
        const UpdateFailed(UpdateStorageFailure(UpdateStorageStage.check)),
      );
      return;
    }
    if (!ref.mounted) return;
    _currentInfo = null;
    _pendingPath = null;
    _dismissedVersion = null;
    _setState(const UpdateUpToDate());
  }

  Future<void> _reconcileLocked() async {
    if (!ref.mounted) return;
    final prefs = ref.read(appPreferencesRepositoryProvider);
    final storage = ref.read(updaterStorageProvider);
    final updater = ref.read(appUpdaterProvider);
    final cache = ref.read(updateManifestCacheProvider);
    _dismissedVersion = null;
    _currentInfo = null;
    _pendingPath = null;
    final prepared = await storage.prepare();
    if (prepared.isErr) {
      _setState(
        const UpdateFailed(UpdateStorageFailure(UpdateStorageStage.check)),
      );
      return;
    }
    final AppVersionInfo installed;
    final List<String> abis;
    try {
      installed = await updater.getAppVersion();
      abis = await updater.getSupportedAbis();
    } on Object {
      _setState(
        const UpdateFailed(
          UpdateCheckFailure(
            reason: UpdateCheckFailureReason.deviceInfoUnavailable,
          ),
        ),
      );
      return;
    }
    final cachedManifest = await cache.read();
    var pending = await _readPendingUpdate(prefs);
    if (pending != null && _isInstalledAtLeast(installed, pending.version)) {
      await _deletePendingApk(storage, pending);
      await _clearPendingRecord(prefs);
      pending = null;
    }
    if (pending == null && cachedManifest != null) {
      final comparison = _compareInstalledTo(installed, cachedManifest.version);
      if (comparison != null && comparison >= 0) {
        _setState(const UpdateUpToDate());
        await _cleanupLocked();
        return;
      }
    }
    if (pending != null) {
      final reconstructed = await _reconstructPending(
        pending: pending,
        manifest: cachedManifest,
        abis: abis,
        installed: installed,
        storage: storage,
        updater: updater,
      );
      if (reconstructed != null) {
        _currentInfo = reconstructed.info;
        _pendingPath = reconstructed.path;
        _setState(
          UpdateReadyToInstall(
            info: reconstructed.info,
            apkPath: reconstructed.path,
          ),
        );
        await _cleanupLocked();
        return;
      }
      await _deletePendingApk(storage, pending);
      await _clearPendingRecord(prefs);
    }
    if (cachedManifest != null) {
      final comparison = _compareInstalledTo(installed, cachedManifest.version);
      if (comparison != null && comparison >= 0) {
        _setState(const UpdateUpToDate());
        await _cleanupLocked();
        return;
      }
      if (await _isVersionSkipped(prefs, cachedManifest.version)) {
        _setState(const UpdateUpToDate());
        await _cleanupLocked();
        return;
      }
      final selectionResult = selectAsset(
        abis: abis,
        assets: cachedManifest.assets,
        installedVersionCode: installed.versionCode,
        build: cachedManifest.build,
      );
      if (selectionResult.isErr) {
        final failure =
            (selectionResult
                    as Err<UpdateAssetSelection, UpdateAssetSelectionFailure>)
                .error;
        _setState(_stateForSelectionFailure(failure));
        await _cleanupLocked();
        return;
      }
      final selection =
          (selectionResult
                  as Ok<UpdateAssetSelection, UpdateAssetSelectionFailure>)
              .value;
      final info = UpdateInfo(manifest: cachedManifest, selection: selection);
      _currentInfo = info;
      _pendingPath = null;
      _setState(UpdateAvailable(info: info));
      await _cleanupLocked();
      return;
    }
    _setState(const UpdateIdle());
    await _cleanupLocked();
  }

  Future<({UpdateInfo info, String path})?> _reconstructPending({
    required PendingUpdate pending,
    required UpdateManifest? manifest,
    required List<String> abis,
    required AppVersionInfo installed,
    required UpdaterStorage storage,
    required AppUpdater updater,
  }) async {
    if (manifest == null) return null;
    if (manifest.version != pending.version || manifest.tag != pending.tag) {
      return null;
    }
    final asset = manifest.assetFor(pending.assetKey);
    if (asset == null ||
        asset.sha256 != pending.sha256 ||
        asset.size != pending.size) {
      return null;
    }
    final selectionResult = selectAsset(
      abis: abis,
      assets: manifest.assets,
      installedVersionCode: installed.versionCode,
      build: manifest.build,
    );
    if (selectionResult.isErr) return null;
    final selection =
        (selectionResult
                as Ok<UpdateAssetSelection, UpdateAssetSelectionFailure>)
            .value;
    if (selection.assetKey != pending.assetKey) return null;
    final safePath = await storage.resolveSafeApkPath(
      pending.path,
      expectedSize: pending.size,
    );
    if (safePath == null) return null;
    final ApkVerificationResult verification;
    try {
      verification = await updater.verifyApk(
        path: safePath,
        expectedSha256: pending.sha256,
        expectedPackage: kUpdaterPackageName,
        expectedVersionName: pending.version,
      );
    } on Object {
      return null;
    }
    if (!_isVerificationSuccessful(verification)) return null;
    return (
      info: UpdateInfo(manifest: manifest, selection: selection),
      path: safePath,
    );
  }

  Future<void> _cleanupLocked() async {
    if (!ref.mounted) return;
    try {
      final storage = ref.read(updaterStorageProvider);
      final keep = await _collectKeepFileNames();
      if (keep == null) return;
      await storage.cleanup(keepFileNames: keep);
    } on Object {
      // Cleanup is best effort; without a complete keep set, do nothing.
    }
  }

  Future<Set<String>?> _collectKeepFileNames() async {
    final keep = <String>{kUpdaterManifestFileName};
    void addPath(String? path) {
      if (path == null) return;
      final name = _fileNameFromPath(path);
      if (name != null) keep.add(name);
    }

    addPath(_pendingPath);
    final current = state;
    switch (current) {
      case UpdateDownloading(:final info):
        keep
          ..add(info.apkFileName)
          ..add('${info.apkFileName}.part');
      case UpdateVerifying(:final apkPath):
        addPath(apkPath);
      case UpdateReadyToInstall(:final apkPath):
        addPath(apkPath);
      case UpdateAwaitingPermission(:final apkPath):
        addPath(apkPath);
      case UpdateInstalling(:final apkPath):
        addPath(apkPath);
      case UpdateAwaitingUserConfirmation(:final apkPath):
        addPath(apkPath);
      case UpdateIdle():
      case UpdateChecking():
      case UpdateUpToDate():
      case UpdateAvailable():
      case UpdateFailed():
        break;
    }
    final prefs = ref.read(appPreferencesRepositoryProvider);
    final raw = prefs.getPendingUpdateJson();
    if (raw != null) {
      final parsed = parsePendingUpdate(raw);
      if (parsed.isErr) return null;
      final pending =
          (parsed as Ok<PendingUpdate, PendingUpdateParseError>).value;
      addPath(pending.path);
    }
    return keep;
  }

  Future<PendingUpdate?> _readPendingUpdate(
    AppPreferencesRepository prefs,
  ) async {
    final String? raw;
    try {
      raw = prefs.getPendingUpdateJson();
    } on Object {
      return null;
    }
    if (raw == null) return null;
    final parsed = parsePendingUpdate(raw);
    if (parsed.isErr) {
      await _clearPendingRecord(prefs);
      return null;
    }
    return (parsed as Ok<PendingUpdate, PendingUpdateParseError>).value;
  }

  Future<bool> _isVersionSkipped(
    AppPreferencesRepository prefs,
    String version,
  ) async {
    final String? skipped;
    try {
      skipped = prefs.getSkippedUpdateVersion();
    } on Object {
      return false;
    }
    if (skipped == null) return false;
    final comparison = compareSemver(version, skipped);
    if (comparison.isOk) {
      return (comparison as Ok<int, SemverParseError>).value <= 0;
    }
    try {
      await prefs.setSkippedUpdateVersion(null);
    } on Object {
      // Ignore corrupt-skip cleanup failures; it still will not suppress.
    }
    return false;
  }

  Future<bool> _isOnline() async {
    try {
      return await ref.read(updaterOnlineCheckProvider)();
    } on Object {
      return true;
    }
  }

  int? _compareInstalledTo(AppVersionInfo installed, String version) {
    final result = compareSemver(installed.versionName, version);
    if (result.isOk) {
      return (result as Ok<int, SemverParseError>).value;
    }
    return null;
  }

  bool _isInstalledAtLeast(AppVersionInfo installed, String version) {
    final comparison = _compareInstalledTo(installed, version);
    if (comparison != null) return comparison >= 0;
    return installed.versionName == version;
  }

  UpdateCheckFailureReason _mapFetchFailure(
    UpdateManifestFetchFailure failure,
  ) {
    return switch (failure.reason) {
      UpdateManifestFetchFailureReason.invalidConfiguration =>
        UpdateCheckFailureReason.invalidConfiguration,
      UpdateManifestFetchFailureReason.networkFailure =>
        UpdateCheckFailureReason.network,
      UpdateManifestFetchFailureReason.timeout =>
        UpdateCheckFailureReason.timeout,
      UpdateManifestFetchFailureReason.httpStatus =>
        UpdateCheckFailureReason.httpStatus,
      UpdateManifestFetchFailureReason.tooManyRedirects ||
      UpdateManifestFetchFailureReason.invalidRedirect ||
      UpdateManifestFetchFailureReason.responseTooLarge ||
      UpdateManifestFetchFailureReason.unsupportedEncoding ||
      UpdateManifestFetchFailureReason.invalidEncoding =>
        UpdateCheckFailureReason.invalidResponse,
      UpdateManifestFetchFailureReason.invalidManifest =>
        UpdateCheckFailureReason.invalidManifest,
    };
  }

  UpdateState _stateForSelectionFailure(UpdateAssetSelectionFailure failure) {
    return switch (failure.reason) {
      UpdateAssetSelectionFailureReason.versionCodeNotNewer =>
        const UpdateUpToDate(),
      UpdateAssetSelectionFailureReason.unsupportedDevice ||
      UpdateAssetSelectionFailureReason.unsupportedInstalledSplit =>
        UpdateFailed(UpdateUnsupportedDeviceFailure(reason: failure.reason)),
      UpdateAssetSelectionFailureReason.invalidInstalledVersionCode =>
        const UpdateFailed(
          UpdateCheckFailure(
            reason: UpdateCheckFailureReason.deviceInfoUnavailable,
          ),
        ),
      UpdateAssetSelectionFailureReason.invalidBuild ||
      UpdateAssetSelectionFailureReason.versionCodeOutOfRange =>
        const UpdateFailed(
          UpdateCheckFailure(reason: UpdateCheckFailureReason.invalidManifest),
        ),
    };
  }

  bool _isVerificationSuccessful(ApkVerificationResult result) {
    if (!result.archiveParsed ||
        !result.hashMatches ||
        !result.packageMatches ||
        !result.versionMatches) {
      return false;
    }
    return !result.signerCheckSupported || result.signerMatches;
  }

  String? _verificationFailureDetail(ApkVerificationResult result) {
    if (!result.archiveParsed) return 'parse_failed';
    if (!result.hashMatches) return 'hash_mismatch';
    if (!result.packageMatches) return 'package_mismatch';
    if (!result.versionMatches) return 'version_mismatch';
    if (result.signerCheckSupported && !result.signerMatches) {
      return 'signer_mismatch';
    }
    return _sanitizeMachineCode(result.detail);
  }

  String? _sanitizeMachineCode(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > 64) return null;
    return _machineCodePattern.hasMatch(trimmed) ? trimmed : null;
  }

  String? _fileNameFromPath(String path) {
    final separator = Platform.pathSeparator;
    final index = path.lastIndexOf(separator);
    if (index < 0 || index == path.length - 1) return null;
    final name = path.substring(index + 1);
    return isSafeUpdaterFileName(name) ? name : null;
  }

  Future<void> _deletePendingApk(
    UpdaterStorage storage,
    PendingUpdate pending,
  ) async {
    await _deleteApkPath(storage, pending.path);
  }

  Future<void> _deleteApkPath(UpdaterStorage storage, String path) async {
    try {
      final safePath = await storage.resolveSafeApkPath(path);
      if (safePath == null) return;
      final name = _fileNameFromPath(safePath);
      if (name == null) return;
      await storage.deleteFile(name);
    } on Object {
      // Best effort; cleanup removes unreferenced files later.
    }
  }

  Future<void> _clearPendingApk(
    UpdaterStorage storage,
    AppPreferencesRepository prefs,
    String path,
  ) async {
    await _deleteApkPath(storage, path);
    await _clearPendingRecord(prefs);
  }

  Future<void> _clearPendingRecord(AppPreferencesRepository prefs) async {
    try {
      await prefs.setPendingUpdateJson(null);
    } on Object {
      // Best effort; reconciliation clears stale records on next launch.
    }
  }

  void _setState(UpdateState next) {
    if (!ref.mounted) return;
    state = next;
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final previous = _tail;
    final completer = Completer<void>();
    _tail = previous.then((_) async {
      try {
        await action();
      } on Object {
        // Public operations map expected failures to state; this guard keeps
        // a bug from breaking the serialization chain or escaping callers.
      } finally {
        completer.complete();
      }
    });
    return completer.future;
  }
}
