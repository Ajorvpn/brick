// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:meta/meta.dart' show immutable;
import 'package:mobile/features/updater/domain/update_info.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';

/// Immutable download progress snapshot for the UI.
@immutable
final class UpdateDownloadProgress {
  /// Creates a progress snapshot for [receivedBytes] of [totalBytes].
  const UpdateDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
  });

  /// Bytes written so far.
  final int receivedBytes;

  /// Expected total APK byte size.
  final int totalBytes;

  /// Progress fraction clamped to `[0, 1]`.
  double get fraction {
    if (totalBytes <= 0) return 0;
    final value = receivedBytes / totalBytes;
    if (value.isNaN || value <= 0) return 0;
    if (value >= 1) return 1;
    return value;
  }

  /// Whole-number percentage clamped to `0..100`.
  int get percent => (fraction * 100).floor().clamp(0, 100);

  @override
  bool operator ==(Object other) =>
      other is UpdateDownloadProgress &&
      other.receivedBytes == receivedBytes &&
      other.totalBytes == totalBytes;

  @override
  int get hashCode => Object.hash(runtimeType, receivedBytes, totalBytes);

  @override
  String toString() => 'UpdateDownloadProgress(§receivedBytes/§totalBytes)';
}

/// Sealed state machine for the in-app updater.
@immutable
sealed class UpdateState {
  /// Creates an updater state.
  const UpdateState();
}

/// No update information is loaded and no operation is running.
final class UpdateIdle extends UpdateState {
  /// Creates the idle state.
  const UpdateIdle();

  @override
  bool operator ==(Object other) => other is UpdateIdle;

  @override
  int get hashCode => runtimeType.hashCode;

  @override
  String toString() => 'UpdateIdle()';
}

/// A manifest check is in progress.
final class UpdateChecking extends UpdateState {
  /// Creates the checking state.
  const UpdateChecking();

  @override
  bool operator ==(Object other) => other is UpdateChecking;

  @override
  int get hashCode => runtimeType.hashCode;

  @override
  String toString() => 'UpdateChecking()';
}

/// The installed app is current (or the newer version was skipped).
final class UpdateUpToDate extends UpdateState {
  /// Creates the up-to-date state.
  const UpdateUpToDate();

  @override
  bool operator ==(Object other) => other is UpdateUpToDate;

  @override
  int get hashCode => runtimeType.hashCode;

  @override
  String toString() => 'UpdateUpToDate()';
}

/// A newer release is available for this device.
final class UpdateAvailable extends UpdateState {
  /// Creates an available-update state.
  const UpdateAvailable({required this.info});

  /// The selected update information.
  final UpdateInfo info;

  @override
  bool operator ==(Object other) =>
      other is UpdateAvailable &&
      other.info.version == info.version &&
      other.info.assetKey == info.assetKey;

  @override
  int get hashCode => Object.hash(runtimeType, info.version, info.assetKey);

  @override
  String toString() =>
      'UpdateAvailable(version: ${info.version}, asset: ${info.assetKey})';
}

/// The APK is downloading with throttled [progress].
final class UpdateDownloading extends UpdateState {
  /// Creates a downloading state.
  const UpdateDownloading({required this.info, required this.progress});

  /// The selected update information.
  final UpdateInfo info;

  /// Latest progress snapshot.
  final UpdateDownloadProgress progress;

  @override
  bool operator ==(Object other) =>
      other is UpdateDownloading &&
      other.info.version == info.version &&
      other.info.assetKey == info.assetKey &&
      other.progress == progress;

  @override
  int get hashCode =>
      Object.hash(runtimeType, info.version, info.assetKey, progress);

  @override
  String toString() =>
      'UpdateDownloading(version: ${info.version}, '
      'progress: ${progress.percent}%)';
}

/// The downloaded APK is being verified by the native plugin.
final class UpdateVerifying extends UpdateState {
  /// Creates a verifying state.
  const UpdateVerifying({required this.info, required this.apkPath});

  /// The selected update information.
  final UpdateInfo info;

  /// Canonical app-private APK path (never logged or rendered).
  final String apkPath;

  @override
  bool operator ==(Object other) =>
      other is UpdateVerifying &&
      other.info.version == info.version &&
      other.apkPath == apkPath;

  @override
  int get hashCode => Object.hash(runtimeType, info.version, apkPath);

  @override
  String toString() =>
      'UpdateVerifying(version: ${info.version}, asset: ${info.assetKey})';
}

/// A verified APK is ready to install.
final class UpdateReadyToInstall extends UpdateState {
  /// Creates a ready-to-install state.
  const UpdateReadyToInstall({required this.info, required this.apkPath});

  /// The selected update information.
  final UpdateInfo info;

  /// Canonical app-private APK path (never logged or rendered).
  final String apkPath;

  @override
  bool operator ==(Object other) =>
      other is UpdateReadyToInstall &&
      other.info.version == info.version &&
      other.apkPath == apkPath;

  @override
  int get hashCode => Object.hash(runtimeType, info.version, apkPath);

  @override
  String toString() =>
      'UpdateReadyToInstall(version: ${info.version}, '
      'asset: ${info.assetKey})';
}

/// Install is blocked on the "Install unknown apps" permission.
final class UpdateAwaitingPermission extends UpdateState {
  /// Creates an awaiting-permission state.
  const UpdateAwaitingPermission({required this.info, required this.apkPath});

  /// The selected update information.
  final UpdateInfo info;

  /// Canonical app-private APK path (never logged or rendered).
  final String apkPath;

  @override
  bool operator ==(Object other) =>
      other is UpdateAwaitingPermission &&
      other.info.version == info.version &&
      other.apkPath == apkPath;

  @override
  int get hashCode => Object.hash(runtimeType, info.version, apkPath);

  @override
  String toString() =>
      'UpdateAwaitingPermission(version: ${info.version}, '
      'asset: ${info.assetKey})';
}

/// An installer session was written and the system install was requested.
final class UpdateInstalling extends UpdateState {
  /// Creates an installing state.
  const UpdateInstalling({required this.info, required this.apkPath});

  /// The selected update information.
  final UpdateInfo info;

  /// Canonical app-private APK path (never logged or rendered).
  final String apkPath;

  @override
  bool operator ==(Object other) =>
      other is UpdateInstalling &&
      other.info.version == info.version &&
      other.apkPath == apkPath;

  @override
  int get hashCode => Object.hash(runtimeType, info.version, apkPath);

  @override
  String toString() =>
      'UpdateInstalling(version: ${info.version}, asset: ${info.assetKey})';
}

/// The Android system install confirmation dialog is showing.
final class UpdateAwaitingUserConfirmation extends UpdateState {
  /// Creates an awaiting-confirmation state.
  const UpdateAwaitingUserConfirmation({
    required this.info,
    required this.apkPath,
  });

  /// The selected update information.
  final UpdateInfo info;

  /// Canonical app-private APK path (never logged or rendered).
  final String apkPath;

  @override
  bool operator ==(Object other) =>
      other is UpdateAwaitingUserConfirmation &&
      other.info.version == info.version &&
      other.apkPath == apkPath;

  @override
  int get hashCode => Object.hash(runtimeType, info.version, apkPath);

  @override
  String toString() =>
      'UpdateAwaitingUserConfirmation(version: ${info.version}, '
      'asset: ${info.assetKey})';
}

/// The last operation failed with a typed [failure].
final class UpdateFailed extends UpdateState {
  /// Creates a failed state.
  const UpdateFailed(this.failure);

  /// Typed failure with a user-facing message.
  final UpdateFailure failure;

  @override
  bool operator ==(Object other) =>
      other is UpdateFailed && other.failure == failure;

  @override
  int get hashCode => Object.hash(runtimeType, failure);

  @override
  String toString() => 'UpdateFailed(${failure.kind.name})';
}
