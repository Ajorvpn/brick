// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:easy_localization/easy_localization.dart';
import 'package:meta/meta.dart' show immutable;
import 'package:mobile/core/presentation/utils/error_mapper.dart';
import 'package:mobile/features/updater/data/services/apk_downloader.dart';
import 'package:mobile/features/updater/domain/asset_selection.dart';

/// Category of an updater failure, used by the UI to choose recovery actions.
enum UpdateFailureKind {
  /// The device is offline and the user explicitly asked to check.
  offline,

  /// The manifest could not be fetched, validated, or selected.
  checkFailed,

  /// The APK download failed or was aborted by the network/storage.
  downloadFailed,

  /// The downloaded APK failed native verification.
  verifyFailed,

  /// App-private storage or preferences could not be read or written.
  storageFailed,

  /// The device has no compatible split asset or ABI.
  unsupportedDevice,

  /// The Android installer reported a generic failure.
  installFailed,

  /// Device policy, Play Protect, or Advanced Protection blocked install.
  blocked,

  /// Android 16.1+ developer verification rejected the install.
  developerVerificationFailed,

  /// The user dismissed or aborted the system install dialog.
  cancelled,
}

/// Stage at which a storage failure occurred.
enum UpdateStorageStage {
  /// Reading or writing check-related metadata (throttle, skip, cache).
  check,

  /// Writing or reading downloaded APK state.
  download,

  /// Persisting or reading the pending verified-update record.
  install,
}

/// Reason an update check could not produce an update candidate.
enum UpdateCheckFailureReason {
  /// Network failure while fetching every mirror.
  network,

  /// Every mirror attempt timed out.
  timeout,

  /// Every mirror returned a non-200 status.
  httpStatus,

  /// A mirror returned a malformed, oversized, redirect, or encoding failure.
  invalidResponse,

  /// The compile-time updater repository configuration is invalid.
  invalidConfiguration,

  /// The manifest or selected asset metadata failed validation.
  invalidManifest,

  /// Native device version or ABI information was unavailable.
  deviceInfoUnavailable,
}

/// Base type for every typed updater failure.
///
/// Implements [HasUserMessage] so [ErrorMapper.mapToUserMessage] maps it
/// without extra registration. Failure objects carry only machine-readable
/// reasons, status codes, and sanitized short codes — never paths, URLs, or
/// exception strings.
sealed class UpdateFailure implements HasUserMessage {
  /// Creates a typed updater failure.
  const UpdateFailure();

  /// Machine-readable category.
  UpdateFailureKind get kind;

  /// Localization key for the user-facing message.
  String get messageKey;

  @override
  String toUserMessage() => messageKey.tr();
}

/// The device was offline during an explicit (manual) update check.
@immutable
final class UpdateOfflineFailure extends UpdateFailure {
  /// Creates an offline-check failure.
  const UpdateOfflineFailure();

  @override
  UpdateFailureKind get kind => UpdateFailureKind.offline;

  @override
  String get messageKey => 'updater.offline';

  @override
  bool operator ==(Object other) => other is UpdateOfflineFailure;

  @override
  int get hashCode => runtimeType.hashCode;

  @override
  String toString() => 'UpdateOfflineFailure()';
}

/// The manifest fetch or update selection failed.
@immutable
final class UpdateCheckFailure extends UpdateFailure {
  /// Creates a check failure with [reason] and optional HTTP [statusCode].
  const UpdateCheckFailure({required this.reason, this.statusCode});

  /// Machine-readable check failure reason.
  final UpdateCheckFailureReason reason;

  /// Final HTTP status code, when relevant.
  final int? statusCode;

  @override
  UpdateFailureKind get kind => UpdateFailureKind.checkFailed;

  @override
  String get messageKey => 'updater.check_failed';

  @override
  bool operator ==(Object other) =>
      other is UpdateCheckFailure &&
      other.reason == reason &&
      other.statusCode == statusCode;

  @override
  int get hashCode => Object.hash(runtimeType, reason, statusCode);

  @override
  String toString() =>
      'UpdateCheckFailure(${reason.name}'
      '${statusCode == null ? '' : ', status: §statusCode'})';
}

/// The APK download failed.
@immutable
final class UpdateDownloadFailure extends UpdateFailure {
  /// Creates a download failure with [reason] and optional HTTP [statusCode].
  const UpdateDownloadFailure(this.reason, {this.statusCode});

  /// Machine-readable download failure reason.
  final ApkDownloadFailureReason reason;

  /// Final HTTP status code, when relevant.
  final int? statusCode;

  @override
  UpdateFailureKind get kind => UpdateFailureKind.downloadFailed;

  @override
  String get messageKey => 'updater.download_failed';

  @override
  bool operator ==(Object other) =>
      other is UpdateDownloadFailure &&
      other.reason == reason &&
      other.statusCode == statusCode;

  @override
  int get hashCode => Object.hash(runtimeType, reason, statusCode);

  @override
  String toString() =>
      'UpdateDownloadFailure(${reason.name}'
      '${statusCode == null ? '' : ', status: §statusCode'})';
}

/// Native verification of the downloaded APK failed.
@immutable
final class UpdateVerifyFailure extends UpdateFailure {
  /// Creates a verification failure with an optional sanitized [detail] code.
  const UpdateVerifyFailure({this.detail});

  /// Short machine code such as `hash_mismatch` or `signer_mismatch`.
  final String? detail;

  @override
  UpdateFailureKind get kind => UpdateFailureKind.verifyFailed;

  @override
  String get messageKey => 'updater.verify_failed';

  @override
  bool operator ==(Object other) =>
      other is UpdateVerifyFailure && other.detail == detail;

  @override
  int get hashCode => Object.hash(runtimeType, detail);

  @override
  String toString() => 'UpdateVerifyFailure(${detail ?? ''})';
}

/// App-private storage or preference persistence failed.
@immutable
final class UpdateStorageFailure extends UpdateFailure {
  /// Creates a storage failure for [stage].
  const UpdateStorageFailure(this.stage);

  /// Stage at which the storage operation failed.
  final UpdateStorageStage stage;

  @override
  UpdateFailureKind get kind => UpdateFailureKind.storageFailed;

  @override
  String get messageKey => switch (stage) {
    UpdateStorageStage.check => 'updater.check_failed',
    UpdateStorageStage.download => 'updater.download_failed',
    UpdateStorageStage.install => 'updater.install_failed',
  };

  @override
  bool operator ==(Object other) =>
      other is UpdateStorageFailure && other.stage == stage;

  @override
  int get hashCode => Object.hash(runtimeType, stage);

  @override
  String toString() => 'UpdateStorageFailure(${stage.name})';
}

/// This device has no compatible update asset.
@immutable
final class UpdateUnsupportedDeviceFailure extends UpdateFailure {
  /// Creates an unsupported-device failure with the selector [reason].
  const UpdateUnsupportedDeviceFailure({this.reason});

  /// Asset-selection reason, when available.
  final UpdateAssetSelectionFailureReason? reason;

  @override
  UpdateFailureKind get kind => UpdateFailureKind.unsupportedDevice;

  @override
  String get messageKey => 'updater.unsupported_device';

  @override
  bool operator ==(Object other) =>
      other is UpdateUnsupportedDeviceFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(runtimeType, reason);

  @override
  String toString() => 'UpdateUnsupportedDeviceFailure(${reason?.name ?? ''})';
}

/// The Android installer reported a generic failure.
@immutable
final class UpdateInstallFailure extends UpdateFailure {
  /// Creates an install failure with the raw installer [statusCode].
  const UpdateInstallFailure({required this.statusCode});

  /// Raw `PackageInstaller.EXTRA_STATUS` value, or 0 when unavailable.
  final int statusCode;

  @override
  UpdateFailureKind get kind => UpdateFailureKind.installFailed;

  @override
  String get messageKey => 'updater.install_failed';

  @override
  bool operator ==(Object other) =>
      other is UpdateInstallFailure && other.statusCode == statusCode;

  @override
  int get hashCode => Object.hash(runtimeType, statusCode);

  @override
  String toString() => 'UpdateInstallFailure(statusCode: §statusCode)';
}

/// Device policy, Play Protect, or Advanced Protection blocked the install.
@immutable
final class UpdateBlockedFailure extends UpdateFailure {
  /// Creates a blocked-install failure with the installer [statusCode].
  const UpdateBlockedFailure({required this.statusCode});

  /// Raw `PackageInstaller.EXTRA_STATUS` value.
  final int statusCode;

  @override
  UpdateFailureKind get kind => UpdateFailureKind.blocked;

  @override
  String get messageKey => 'updater.install_blocked';

  @override
  bool operator ==(Object other) =>
      other is UpdateBlockedFailure && other.statusCode == statusCode;

  @override
  int get hashCode => Object.hash(runtimeType, statusCode);

  @override
  String toString() => 'UpdateBlockedFailure(statusCode: §statusCode)';
}

/// Android 16.1+ developer verification rejected the install.
@immutable
final class UpdateDeveloperVerificationFailure extends UpdateFailure {
  /// Creates a developer-verification failure with installer context.
  const UpdateDeveloperVerificationFailure({
    required this.statusCode,
    this.reasonCode,
  });

  /// Raw `PackageInstaller.EXTRA_STATUS` value.
  final int statusCode;

  /// Sanitized `EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON`, when present.
  final String? reasonCode;

  @override
  UpdateFailureKind get kind => UpdateFailureKind.developerVerificationFailed;

  @override
  String get messageKey => 'updater.install_blocked_verification';

  @override
  bool operator ==(Object other) =>
      other is UpdateDeveloperVerificationFailure &&
      other.statusCode == statusCode &&
      other.reasonCode == reasonCode;

  @override
  int get hashCode => Object.hash(runtimeType, statusCode, reasonCode);

  @override
  String toString() =>
      'UpdateDeveloperVerificationFailure(statusCode: §statusCode, '
      'reasonCode: ${reasonCode ?? ''})';
}

/// The user dismissed or aborted the system install dialog.
@immutable
final class UpdateCancelledFailure extends UpdateFailure {
  /// Creates a cancelled-install failure with the installer [statusCode].
  const UpdateCancelledFailure({required this.statusCode});

  /// Raw `PackageInstaller.EXTRA_STATUS` value.
  final int statusCode;

  @override
  UpdateFailureKind get kind => UpdateFailureKind.cancelled;

  @override
  String get messageKey => 'updater.install_cancelled';

  @override
  bool operator ==(Object other) =>
      other is UpdateCancelledFailure && other.statusCode == statusCode;

  @override
  int get hashCode => Object.hash(runtimeType, statusCode);

  @override
  String toString() => 'UpdateCancelledFailure(statusCode: §statusCode)';
}
