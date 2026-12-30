// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:easy_localization/easy_localization.dart';
import 'package:mobile/core/presentation/utils/error_mapper.dart';
import 'package:mobile/features/updater/domain/update_info.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';

/// Returns the [UpdateInfo] carried by [state], or `null` when the state has
/// no selected update.
UpdateInfo? updateInfoOf(UpdateState state) {
  return switch (state) {
    UpdateAvailable(:final info) => info,
    UpdateDownloading(:final info) => info,
    UpdateVerifying(:final info) => info,
    UpdateReadyToInstall(:final info) => info,
    UpdateAwaitingPermission(:final info) => info,
    UpdateInstalling(:final info) => info,
    UpdateAwaitingUserConfirmation(:final info) => info,
    UpdateIdle() ||
    UpdateChecking() ||
    UpdateUpToDate() ||
    UpdateFailed() => null,
  };
}

/// Localized Settings-row subtitle for [state].
String updateStateSubtitle(UpdateState state) {
  return switch (state) {
    UpdateIdle() => 'updater.check_for_updates'.tr(),
    UpdateChecking() => 'updater.checking'.tr(),
    UpdateUpToDate() => 'updater.up_to_date'.tr(),
    UpdateAvailable(:final info) => 'updater.version_available'.tr(
      namedArgs: <String, String>{'version': info.version},
    ),
    UpdateDownloading(:final progress) => 'updater.downloading'.tr(
      namedArgs: <String, String>{'percent': '${progress.percent}'},
    ),
    UpdateVerifying() => 'updater.downloading'.tr(
      namedArgs: const <String, String>{'percent': '100'},
    ),
    UpdateReadyToInstall() => 'updater.ready_to_install'.tr(),
    UpdateAwaitingPermission() => 'updater.permission_title'.tr(),
    UpdateInstalling() ||
    UpdateAwaitingUserConfirmation() => 'updater.installing'.tr(),
    UpdateFailed(:final failure) => ErrorMapper.mapToUserMessage(failure),
  };
}

/// Whether the Settings row should show an update badge for [state].
bool updateStateHasBadge(UpdateState state) {
  return switch (state) {
    UpdateAvailable() ||
    UpdateReadyToInstall() ||
    UpdateAwaitingPermission() => true,
    UpdateIdle() ||
    UpdateChecking() ||
    UpdateUpToDate() ||
    UpdateDownloading() ||
    UpdateVerifying() ||
    UpdateInstalling() ||
    UpdateAwaitingUserConfirmation() ||
    UpdateFailed() => false,
  };
}

/// Whether tapping the Settings row should open the update sheet instead of
/// starting a fresh check.
bool updateStateOpensSheet(UpdateState state) {
  return switch (state) {
    UpdateAvailable() ||
    UpdateDownloading() ||
    UpdateVerifying() ||
    UpdateReadyToInstall() ||
    UpdateAwaitingPermission() ||
    UpdateInstalling() ||
    UpdateAwaitingUserConfirmation() => true,
    UpdateFailed(:final failure) => switch (failure) {
      UpdateOfflineFailure() ||
      UpdateCheckFailure() ||
      UpdateUnsupportedDeviceFailure() => false,
      UpdateStorageFailure(:final stage) => stage != UpdateStorageStage.check,
      UpdateDownloadFailure() ||
      UpdateVerifyFailure() ||
      UpdateInstallFailure() ||
      UpdateBlockedFailure() ||
      UpdateDeveloperVerificationFailure() ||
      UpdateCancelledFailure() => true,
    },
    UpdateIdle() || UpdateChecking() || UpdateUpToDate() => false,
  };
}

/// Localized sheet header title for [state].
String updateSheetTitle(UpdateState state) {
  return switch (state) {
    UpdateIdle() ||
    UpdateChecking() ||
    UpdateUpToDate() => 'updater.check_for_updates'.tr(),
    UpdateAvailable() ||
    UpdateDownloading() ||
    UpdateVerifying() => 'updater.update_available'.tr(),
    UpdateReadyToInstall() => 'updater.ready_to_install'.tr(),
    UpdateAwaitingPermission() => 'updater.permission_title'.tr(),
    UpdateInstalling() ||
    UpdateAwaitingUserConfirmation() => 'updater.installing'.tr(),
    UpdateFailed(:final failure) => switch (failure) {
      UpdateOfflineFailure() ||
      UpdateCheckFailure() ||
      UpdateUnsupportedDeviceFailure() => 'updater.check_for_updates'.tr(),
      UpdateStorageFailure(:final stage) =>
        stage == UpdateStorageStage.check
            ? 'updater.check_for_updates'.tr()
            : 'updater.update_available'.tr(),
      UpdateDownloadFailure() ||
      UpdateVerifyFailure() ||
      UpdateInstallFailure() ||
      UpdateBlockedFailure() ||
      UpdateDeveloperVerificationFailure() ||
      UpdateCancelledFailure() => 'updater.update_available'.tr(),
    },
  };
}

/// Formats an APK byte size for display (B / KB / MB, one decimal).
String formatApkSize(int bytes) {
  if (bytes <= 0) return '0 B';
  const mib = 1024 * 1024;
  const kib = 1024;
  if (bytes >= mib) {
    return '${(bytes / mib).toStringAsFixed(1)} MB';
  }
  if (bytes >= kib) {
    return '${(bytes / kib).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}
