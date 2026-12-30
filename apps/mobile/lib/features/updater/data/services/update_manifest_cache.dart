// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:mobile/features/updater/data/services/updater_storage.dart';
import 'package:mobile/features/updater/data/services/updater_utf8.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok;

/// Atomic app-private cache of the last successfully fetched manifest.
///
/// The cache is stored at `<appSupport>/updates/update.json`. Every read is
/// re-parsed and re-validated; a corrupt, oversized, or symlinked cache is
/// ignored and deleted so startup reconciliation never trusts stale bytes.
final class UpdateManifestCache {
  /// Creates a cache over [storage] for [repo].
  UpdateManifestCache({required this.storage, this.repo = kUpdaterRepo});

  /// Storage holding `update.json`.
  final UpdaterStorage storage;

  /// Repository whose asset paths are allowed during re-validation.
  final String repo;

  /// Reads and validates the cached manifest.
  ///
  /// Returns `null` when no cache exists or when the cached file is corrupt,
  /// oversized, unreadable, or unsafe; corrupt/unsafe entries are deleted.
  Future<UpdateManifest?> read() async {
    try {
      final bytes = await storage.readBytesBounded(
        kUpdaterManifestFileName,
        maxBytes: kUpdateManifestMaxBytes,
      );
      if (bytes == null) {
        await storage.deleteFile(kUpdaterManifestFileName);
        return null;
      }
      final text = decodeStrictUtf8(bytes);
      if (text == null) {
        await storage.deleteFile(kUpdaterManifestFileName);
        return null;
      }
      final parsed = parseUpdateManifest(text, repo: repo);
      if (parsed case Err()) {
        await storage.deleteFile(kUpdaterManifestFileName);
        return null;
      }
      return (parsed as Ok<UpdateManifest, UpdateManifestParseError>).value;
    } on Object {
      return null;
    }
  }

  /// Atomically writes [manifest] as canonical JSON.
  ///
  /// Returns `true` only after the temp file was fsynced and renamed over
  /// `update.json`; on failure the previous cache file is left untouched.
  Future<bool> write(UpdateManifest manifest) async {
    try {
      final bytes = utf8.encode(manifest.toJsonString());
      if (bytes.length > kUpdateManifestMaxBytes) return false;
      return await storage.writeBytesAtomically(
        kUpdaterManifestFileName,
        bytes,
      );
    } on Object {
      return false;
    }
  }

  /// Deletes the cached manifest, if present.
  Future<void> delete() async {
    try {
      await storage.deleteFile(kUpdaterManifestFileName);
    } on Object {
      return;
    }
  }
}
