// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:meta/meta.dart' show immutable;
import 'package:mobile/features/updater/domain/semver.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

/// Machine-readable reasons the manifest parser rejects a payload.
enum UpdateManifestParseErrorCode {
  /// The repository configuration is not a safe `owner/name` value.
  invalidRepository,

  /// The manifest exceeded [kUpdateManifestMaxBytes].
  tooLarge,

  /// The payload was not valid JSON.
  invalidJson,

  /// The JSON nesting exceeded the parser's defensive depth cap.
  tooDeep,

  /// The root JSON value was not an object.
  invalidShape,

  /// `schema` was missing, not an integer, or not `1`.
  invalidSchema,

  /// `channel` was missing or not `stable`.
  invalidChannel,

  /// `version` was missing or not `X.Y.Z`.
  invalidVersion,

  /// `build` was missing, negative, non-integer, or too large.
  invalidBuild,

  /// `tag` was missing or did not equal `v<version>`.
  invalidTag,

  /// `published_at` was missing or not a valid UTC ISO-8601 timestamp.
  invalidPublishedAt,

  /// `notes` was not a string.
  invalidNotes,

  /// `assets` was missing, not an object, or lacked a required key.
  invalidAssets,

  /// An asset URL was not an allowed GitHub release URL.
  invalidAssetUrl,

  /// An asset SHA-256 was not exactly 64 lowercase hex characters.
  invalidAssetHash,

  /// An asset size was not an integer in `(0, 400 MiB]`.
  invalidAssetSize,
}

/// Typed failure returned by [parseUpdateManifest].
@immutable
final class UpdateManifestParseError {
  /// Creates a parse error with [code] and optional [field] path.
  const UpdateManifestParseError(this.code, {this.field});

  /// Machine-readable failure reason.
  final UpdateManifestParseErrorCode code;

  /// Optional dotted field name (never contains untrusted values).
  final String? field;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UpdateManifestParseError &&
          other.runtimeType == runtimeType &&
          other.code == code &&
          other.field == field;

  @override
  int get hashCode => Object.hash(runtimeType, code, field);

  @override
  String toString() =>
      'UpdateManifestParseError(${code.name}'
      '${field == null ? '' : ', field: $field'})';
}

/// One downloadable APK asset described by a manifest.
@immutable
final class UpdateAsset {
  /// Creates an asset with its validated [url], byte [size], and [sha256].
  const UpdateAsset({
    required this.url,
    required this.size,
    required this.sha256,
  });

  /// HTTPS GitHub release asset URL.
  final Uri url;

  /// Exact expected byte size.
  final int size;

  /// Lowercase hex SHA-256 digest.
  final String sha256;

  /// JSON representation accepted by [parseUpdateManifest].
  Map<String, Object?> toJson() => <String, Object?>{
    'url': url.toString(),
    'size': size,
    'sha256': sha256,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UpdateAsset &&
          other.runtimeType == runtimeType &&
          other.url == url &&
          other.size == size &&
          other.sha256 == sha256;

  @override
  int get hashCode => Object.hash(runtimeType, url, size, sha256);

  @override
  String toString() => 'UpdateAsset(url: $url, size: $size, sha256: $sha256)';
}

/// A validated schema-v1 update manifest.
final class UpdateManifest {
  /// Creates a manifest value.
  UpdateManifest({
    required this.schema,
    required this.channel,
    required this.version,
    required this.build,
    required this.tag,
    required this.publishedAt,
    required this.notes,
    required Map<String, UpdateAsset> assets,
  }) : assets = Map<String, UpdateAsset>.unmodifiable(assets);

  /// Manifest schema version (always `1`).
  final int schema;

  /// Release channel (always `stable`).
  final String channel;

  /// Release version name (`X.Y.Z`).
  final String version;

  /// Build number used to compute Android `versionCode`.
  final int build;

  /// Release tag (always `v<version>`).
  final String tag;

  /// Release publication time in UTC.
  final DateTime publishedAt;

  /// Sanitized, UTF-8 byte-capped plain-text release notes.
  final String notes;

  /// Validated assets keyed by ABI (`arm64-v8a`, `armeabi-v7a`, `x86_64`,
  /// `universal`). All four keys are present.
  final Map<String, UpdateAsset> assets;

  /// Returns the asset for [assetKey], or `null` when absent.
  UpdateAsset? assetFor(String assetKey) => assets[assetKey];

  /// Canonical JSON representation used for the on-disk cache.
  Map<String, Object?> toJson() => <String, Object?>{
    'schema': schema,
    'channel': channel,
    'version': version,
    'build': build,
    'tag': tag,
    'published_at': publishedAt.toUtc().toIso8601String(),
    'notes': notes,
    'assets': <String, Object?>{
      for (final entry in assets.entries) entry.key: entry.value.toJson(),
    },
  };

  /// Canonical JSON string written atomically to `update.json`.
  String toJsonString() => jsonEncode(toJson());
}

final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');
final RegExp _publishedAtPattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})'
  r'(?:\.(\d{1,6}))?(?:Z|\+00:00)$',
);

/// Parses and validates an untrusted update manifest JSON payload.
///
/// The parser is pure and bounded: it rejects oversized input, unknown schema
/// versions, non-stable channels, malformed versions/tags/timestamps, any
/// missing asset, and any URL that is not an allowed GitHub release asset URL
/// for [repo]. Unknown extra keys are ignored; `notes` is sanitized and capped
/// to [kUpdateNotesMaxBytes] UTF-8 bytes.
Result<UpdateManifest, UpdateManifestParseError> parseUpdateManifest(
  String json, {
  String repo = kUpdaterRepo,
}) {
  if (!isValidUpdaterRepo(repo)) {
    return const Err(
      UpdateManifestParseError(
        UpdateManifestParseErrorCode.invalidRepository,
        field: 'repo',
      ),
    );
  }
  if (utf8.encode(json).length > kUpdateManifestMaxBytes) {
    return const Err(
      UpdateManifestParseError(UpdateManifestParseErrorCode.tooLarge),
    );
  }

  if (_exceedsMaxJsonDepth(json, 32)) {
    return const Err(
      UpdateManifestParseError(UpdateManifestParseErrorCode.tooDeep),
    );
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    return const Err(
      UpdateManifestParseError(UpdateManifestParseErrorCode.invalidJson),
    );
  }
  if (decoded is! Map<String, Object?>) {
    return const Err(
      UpdateManifestParseError(UpdateManifestParseErrorCode.invalidShape),
    );
  }

  final schema = decoded['schema'];
  if (schema is! int || schema != 1) {
    return const Err(
      UpdateManifestParseError(
        UpdateManifestParseErrorCode.invalidSchema,
        field: 'schema',
      ),
    );
  }

  final channel = decoded['channel'];
  if (channel is! String || channel != 'stable') {
    return const Err(
      UpdateManifestParseError(
        UpdateManifestParseErrorCode.invalidChannel,
        field: 'channel',
      ),
    );
  }

  final version = decoded['version'];
  if (version is! String || Semver.parse(version).isErr) {
    return const Err(
      UpdateManifestParseError(
        UpdateManifestParseErrorCode.invalidVersion,
        field: 'version',
      ),
    );
  }

  final build = decoded['build'];
  if (build is! int || build < 0 || build > kMaxAndroidVersionCode) {
    return const Err(
      UpdateManifestParseError(
        UpdateManifestParseErrorCode.invalidBuild,
        field: 'build',
      ),
    );
  }

  final tag = decoded['tag'];
  if (tag is! String || tag != 'v$version') {
    return const Err(
      UpdateManifestParseError(
        UpdateManifestParseErrorCode.invalidTag,
        field: 'tag',
      ),
    );
  }

  final publishedAtRaw = decoded['published_at'];
  final publishedAt = publishedAtRaw is String
      ? _parseUtcIso8601(publishedAtRaw)
      : null;
  if (publishedAt == null) {
    return const Err(
      UpdateManifestParseError(
        UpdateManifestParseErrorCode.invalidPublishedAt,
        field: 'published_at',
      ),
    );
  }

  final notesRaw = decoded['notes'];
  final String notes;
  if (notesRaw == null) {
    notes = '';
  } else if (notesRaw is String) {
    notes = _sanitizeNotes(notesRaw);
  } else {
    return const Err(
      UpdateManifestParseError(
        UpdateManifestParseErrorCode.invalidNotes,
        field: 'notes',
      ),
    );
  }

  final assetsRaw = decoded['assets'];
  if (assetsRaw is! Map<String, Object?>) {
    return const Err(
      UpdateManifestParseError(
        UpdateManifestParseErrorCode.invalidAssets,
        field: 'assets',
      ),
    );
  }

  final assets = <String, UpdateAsset>{};
  for (final assetKey in kUpdateAssetKeys) {
    final rawAsset = assetsRaw[assetKey];
    if (rawAsset is! Map<String, Object?>) {
      return Err(
        UpdateManifestParseError(
          UpdateManifestParseErrorCode.invalidAssets,
          field: 'assets.$assetKey',
        ),
      );
    }

    final urlRaw = rawAsset['url'];
    if (urlRaw is! String ||
        urlRaw.isEmpty ||
        urlRaw.length > 2048 ||
        _containsControl(urlRaw)) {
      return Err(
        UpdateManifestParseError(
          UpdateManifestParseErrorCode.invalidAssetUrl,
          field: 'assets.$assetKey.url',
        ),
      );
    }
    final url = Uri.tryParse(urlRaw);
    if (url == null || !isAllowedAssetUrl(url, repo: repo)) {
      return Err(
        UpdateManifestParseError(
          UpdateManifestParseErrorCode.invalidAssetUrl,
          field: 'assets.$assetKey.url',
        ),
      );
    }

    final sha256Raw = rawAsset['sha256'];
    if (sha256Raw is! String || !_sha256Pattern.hasMatch(sha256Raw)) {
      return Err(
        UpdateManifestParseError(
          UpdateManifestParseErrorCode.invalidAssetHash,
          field: 'assets.$assetKey.sha256',
        ),
      );
    }

    final sizeRaw = rawAsset['size'];
    if (sizeRaw is! int || sizeRaw <= 0 || sizeRaw > kUpdateAssetMaxBytes) {
      return Err(
        UpdateManifestParseError(
          UpdateManifestParseErrorCode.invalidAssetSize,
          field: 'assets.$assetKey.size',
        ),
      );
    }

    assets[assetKey] = UpdateAsset(url: url, size: sizeRaw, sha256: sha256Raw);
  }

  return Ok(
    UpdateManifest(
      schema: 1,
      channel: 'stable',
      version: version,
      build: build,
      tag: tag,
      publishedAt: publishedAt,
      notes: notes,
      assets: assets,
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

DateTime? _parseUtcIso8601(String raw) {
  final match = _publishedAtPattern.firstMatch(raw);
  if (match == null) return null;
  final year = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2)!);
  final day = int.tryParse(match.group(3)!);
  final hour = int.tryParse(match.group(4)!);
  final minute = int.tryParse(match.group(5)!);
  final second = int.tryParse(match.group(6)!);
  if (year == null ||
      month == null ||
      day == null ||
      hour == null ||
      minute == null ||
      second == null) {
    return null;
  }
  final fraction = match.group(7)?.padRight(6, '0');
  final millisecond = fraction == null
      ? 0
      : int.tryParse(fraction.substring(0, 3));
  final microsecond = fraction == null
      ? 0
      : int.tryParse(fraction.substring(3, 6));
  if (millisecond == null || microsecond == null) return null;

  final parsed = DateTime.utc(
    year,
    month,
    day,
    hour,
    minute,
    second,
    millisecond,
    microsecond,
  );
  if (parsed.year != year ||
      parsed.month != month ||
      parsed.day != day ||
      parsed.hour != hour ||
      parsed.minute != minute ||
      parsed.second != second ||
      parsed.millisecond != millisecond ||
      parsed.microsecond != microsecond) {
    return null;
  }
  return parsed;
}

String _sanitizeNotes(String raw) {
  final cleaned = StringBuffer();
  for (final rune in raw.runes) {
    if (rune == 0x09 || rune == 0x0a || rune == 0x0d) {
      cleaned.writeCharCode(rune);
      continue;
    }
    if (rune < 0x20 || rune == 0x7f) continue;
    cleaned.writeCharCode(rune);
  }
  return _capUtf8(cleaned.toString(), kUpdateNotesMaxBytes);
}

bool _containsControl(String value) {
  for (final rune in value.runes) {
    if (rune < 0x20 || rune == 0x7f) return true;
  }
  return false;
}

String _capUtf8(String value, int maxBytes) {
  if (utf8.encode(value).length <= maxBytes) return value;
  final capped = StringBuffer();
  var used = 0;
  for (final rune in value.runes) {
    final character = String.fromCharCode(rune);
    final byteLength = utf8.encode(character).length;
    if (used + byteLength > maxBytes) break;
    capped.write(character);
    used += byteLength;
  }
  return capped.toString();
}
