// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:meta/meta.dart' show immutable;
import 'package:mobile/features/updater/domain/semver.dart';
import 'package:mobile/features/updater/domain/update_info.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

/// Maximum size of a serialized pending-update record stored in preferences.
const int kPendingUpdateMaxJsonBytes = 4096;

/// Why a stored pending-update JSON record was rejected.
enum PendingUpdateParseErrorReason {
  /// The record exceeded [kPendingUpdateMaxJsonBytes].
  tooLarge,

  /// The payload was not valid JSON.
  invalidJson,

  /// The JSON nesting exceeded the parser's defensive depth cap.
  tooDeep,

  /// The root JSON value was not an object.
  invalidShape,

  /// The version was not `X.Y.Z`.
  invalidVersion,

  /// The tag did not equal `v<version>`.
  invalidTag,

  /// The asset key was not one of the four known keys.
  invalidAsset,

  /// The APK path was relative, oversized, or contained traversal/control
  /// characters.
  invalidPath,

  /// The SHA-256 was not exactly 64 lowercase hex characters.
  invalidHash,

  /// The size was not an integer in `(0, 400 MiB]`.
  invalidSize,
}

/// Typed failure returned by [parsePendingUpdate].
@immutable
final class PendingUpdateParseError {
  /// Creates a parse error with [reason].
  const PendingUpdateParseError(this.reason);

  /// Machine-readable failure reason.
  final PendingUpdateParseErrorReason reason;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PendingUpdateParseError &&
          other.runtimeType == runtimeType &&
          other.reason == reason;

  @override
  int get hashCode => Object.hash(runtimeType, reason);

  @override
  String toString() => 'PendingUpdateParseError(${reason.name})';
}

/// Non-secret record of a downloaded, verified APK awaiting installation.
///
/// Persisted as JSON in `SharedPreferences` under
/// `brick.preferences.pending_update`; the stored path is validated again
/// against the app-private updates directory before any file operation.
@immutable
final class PendingUpdate {
  /// Creates a pending-update record.
  const PendingUpdate({
    required this.version,
    required this.tag,
    required this.assetKey,
    required this.path,
    required this.sha256,
    required this.size,
  });

  /// Builds a record from [info] and the final verified APK [path].
  factory PendingUpdate.fromUpdateInfo(
    UpdateInfo info, {
    required String path,
  }) {
    return PendingUpdate(
      version: info.version,
      tag: info.tag,
      assetKey: info.assetKey,
      path: path,
      sha256: info.sha256,
      size: info.size,
    );
  }

  /// Release version name (`X.Y.Z`).
  final String version;

  /// Release tag (`v<version>`).
  final String tag;

  /// Selected asset key.
  final String assetKey;

  /// Absolute path inside the app-private updates directory.
  final String path;

  /// Expected SHA-256 of the verified APK.
  final String sha256;

  /// Expected byte size of the verified APK.
  final int size;

  /// JSON representation persisted in preferences.
  Map<String, Object?> toJson() => <String, Object?>{
    'version': version,
    'tag': tag,
    'asset': assetKey,
    'path': path,
    'sha256': sha256,
    'size': size,
  };

  /// JSON string persisted in preferences.
  String toJsonString() => jsonEncode(toJson());

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PendingUpdate &&
          other.runtimeType == runtimeType &&
          other.version == version &&
          other.tag == tag &&
          other.assetKey == assetKey &&
          other.path == path &&
          other.sha256 == sha256 &&
          other.size == size;

  @override
  int get hashCode =>
      Object.hash(runtimeType, version, tag, assetKey, path, sha256, size);

  @override
  String toString() =>
      'PendingUpdate(version: $version, asset: $assetKey, size: $size)';
}

final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

/// Parses and validates a pending-update JSON record from preferences.
Result<PendingUpdate, PendingUpdateParseError> parsePendingUpdate(String json) {
  if (utf8.encode(json).length > kPendingUpdateMaxJsonBytes) {
    return const Err(
      PendingUpdateParseError(PendingUpdateParseErrorReason.tooLarge),
    );
  }

  if (_exceedsMaxJsonDepth(json, 16)) {
    return const Err(
      PendingUpdateParseError(PendingUpdateParseErrorReason.tooDeep),
    );
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    return const Err(
      PendingUpdateParseError(PendingUpdateParseErrorReason.invalidJson),
    );
  }
  if (decoded is! Map<String, Object?>) {
    return const Err(
      PendingUpdateParseError(PendingUpdateParseErrorReason.invalidShape),
    );
  }

  final version = decoded['version'];
  if (version is! String || Semver.parse(version).isErr) {
    return const Err(
      PendingUpdateParseError(PendingUpdateParseErrorReason.invalidVersion),
    );
  }

  final tag = decoded['tag'];
  if (tag is! String || tag != 'v$version') {
    return const Err(
      PendingUpdateParseError(PendingUpdateParseErrorReason.invalidTag),
    );
  }

  final assetKey = decoded['asset'];
  if (assetKey is! String || !kUpdateAssetKeys.contains(assetKey)) {
    return const Err(
      PendingUpdateParseError(PendingUpdateParseErrorReason.invalidAsset),
    );
  }

  final path = decoded['path'];
  if (path is! String || !_isSafeAbsolutePath(path)) {
    return const Err(
      PendingUpdateParseError(PendingUpdateParseErrorReason.invalidPath),
    );
  }

  final sha256 = decoded['sha256'];
  if (sha256 is! String || !_sha256Pattern.hasMatch(sha256)) {
    return const Err(
      PendingUpdateParseError(PendingUpdateParseErrorReason.invalidHash),
    );
  }

  final size = decoded['size'];
  if (size is! int || size <= 0 || size > kUpdateAssetMaxBytes) {
    return const Err(
      PendingUpdateParseError(PendingUpdateParseErrorReason.invalidSize),
    );
  }

  return Ok(
    PendingUpdate(
      version: version,
      tag: tag,
      assetKey: assetKey,
      path: path,
      sha256: sha256,
      size: size,
    ),
  );
}

bool _exceedsMaxJsonDepth(String json, int maxDepth) {
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (final code in json.codeUnits) {
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (code == 0x5c) {
        escaped = true;
      } else if (code == 0x22) {
        inString = false;
      }
      continue;
    }
    if (code == 0x22) {
      inString = true;
      continue;
    }
    if (code == 0x7b || code == 0x5b) {
      depth++;
      if (depth > maxDepth) return true;
    } else if (code == 0x7d || code == 0x5d) {
      if (depth > 0) depth--;
    }
  }
  return false;
}

bool _isSafeAbsolutePath(String path) {
  if (path.isEmpty || path.length > 4096) return false;
  if (!path.startsWith('/')) return false;
  if (path.endsWith('/')) return false;
  for (final rune in path.runes) {
    if (rune < 0x20 || rune == 0x7f) return false;
    if (rune == 0x5c) return false;
  }
  final segments = path.split('/');
  if (segments.length < 2) return false;
  for (final segment in segments.skip(1)) {
    if (segment.isEmpty || segment == '.' || segment == '..') return false;
  }
  return true;
}
