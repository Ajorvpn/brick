// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

/// Supplies the app-private support directory (overridden in tests).
typedef UpdaterSupportDirectoryProvider = Future<Directory> Function();

/// Failure modes of [UpdaterStorage.prepare].
enum UpdaterStorageError {
  /// The app support directory could not be resolved or created.
  unavailable,

  /// The updates path is a symlink or an unexpected file type.
  unsafeLocation,

  /// A filesystem operation failed.
  ioFailure,
}

/// Canonical, symlink-resolved updater storage locations.
final class UpdaterStoragePaths {
  /// Creates validated paths.
  const UpdaterStoragePaths({
    required this.supportDirectory,
    required this.updatesDirectory,
  });

  /// Canonical app-private support directory.
  final String supportDirectory;

  /// Canonical `<appSupport>/updates` directory (never a symlink).
  final String updatesDirectory;

  /// Builds the absolute path of a direct child of [updatesDirectory].
  String filePath(String fileName) =>
      '$updatesDirectory${Platform.pathSeparator}$fileName';
}

/// Whether [fileName] is a safe direct child name for updater files.
///
/// Rejects separators, traversal segments, hidden names, and overlong names.
bool isSafeUpdaterFileName(String fileName) {
  if (fileName.isEmpty || fileName.length > 128) return false;
  if (fileName == '.' || fileName == '..' || fileName.contains('..')) {
    return false;
  }
  return _safeFileNamePattern.hasMatch(fileName);
}

final RegExp _safeFileNamePattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

/// App-private storage for the manifest cache and downloaded APKs.
///
/// All operations stay inside `<appSupport>/updates`, reject symlinks, and
/// never follow a link outside that directory. Expected filesystem failures
/// are returned as `null`/`false`/`Err`; nothing here throws.
final class UpdaterStorage {
  /// Creates storage over [supportDirectoryProvider] (defaults to
  /// `path_provider`'s `getApplicationSupportDirectory`).
  UpdaterStorage({UpdaterSupportDirectoryProvider? supportDirectoryProvider})
    : _supportDirectoryProvider =
          supportDirectoryProvider ?? getApplicationSupportDirectory;

  final UpdaterSupportDirectoryProvider _supportDirectoryProvider;

  Future<Result<UpdaterStoragePaths, UpdaterStorageError>>? _prepared;

  /// Resolves and validates the app-private updates directory.
  Future<Result<UpdaterStoragePaths, UpdaterStorageError>> prepare() {
    final existing = _prepared;
    if (existing != null) return existing;
    final future = _prepare();
    _prepared = future;
    return future.then((result) {
      if (result.isErr) _prepared = null;
      return result;
    });
  }

  Future<Result<UpdaterStoragePaths, UpdaterStorageError>> _prepare() async {
    try {
      final support = await _supportDirectoryProvider();
      if (!support.existsSync()) {
        await support.create(recursive: true);
      }
      final supportPath = support.resolveSymbolicLinksSync();
      final supportType = FileSystemEntity.typeSync(
        supportPath,
        followLinks: false,
      );
      if (supportType != FileSystemEntityType.directory) {
        return const Err(UpdaterStorageError.unsafeLocation);
      }

      final separator = Platform.pathSeparator;
      final updatesPath =
          '$supportPath$separator'
          '$kUpdaterUpdatesDirectoryName';
      final updatesType = FileSystemEntity.typeSync(
        updatesPath,
        followLinks: false,
      );
      if (updatesType == FileSystemEntityType.notFound) {
        await Directory(updatesPath).create();
      } else if (updatesType != FileSystemEntityType.directory) {
        return const Err(UpdaterStorageError.unsafeLocation);
      }

      final canonicalUpdates = Directory(updatesPath)
          .resolveSymbolicLinksSync();
      if (canonicalUpdates != updatesPath) {
        return const Err(UpdaterStorageError.unsafeLocation);
      }
      return Ok(
        UpdaterStoragePaths(
          supportDirectory: supportPath,
          updatesDirectory: canonicalUpdates,
        ),
      );
    } on Object {
      return const Err(UpdaterStorageError.ioFailure);
    }
  }

  /// Reads at most [maxBytes] from a regular, non-symlink [fileName].
  ///
  /// Returns `null` when the file is missing, a symlink, not a regular file,
  /// larger than [maxBytes], or unreadable.
  Future<Uint8List?> readBytesBounded(
    String fileName, {
    required int maxBytes,
  }) async {
    if (!isSafeUpdaterFileName(fileName) || maxBytes < 0) return null;
    final pathsResult = await prepare();
    if (pathsResult case Err()) return null;
    final paths =
        (pathsResult as Ok<UpdaterStoragePaths, UpdaterStorageError>).value;
    final targetPath = paths.filePath(fileName);
    try {
      final type = FileSystemEntity.typeSync(targetPath, followLinks: false);
      if (type != FileSystemEntityType.file) return null;
      final canonical = File(targetPath).resolveSymbolicLinksSync();
      if (canonical != targetPath) return null;

      final builder = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in File(targetPath).openRead()) {
        total += chunk.length;
        if (total > maxBytes) return null;
        builder.add(chunk);
      }
      return builder.takeBytes();
    } on Object {
      return null;
    }
  }

  /// Atomically replaces [fileName] with [bytes] via exclusive temp + fsync +
  /// rename inside the same directory.
  Future<bool> writeBytesAtomically(String fileName, List<int> bytes) async {
    if (!isSafeUpdaterFileName(fileName)) return false;
    final pathsResult = await prepare();
    if (pathsResult case Err()) return false;
    final paths =
        (pathsResult as Ok<UpdaterStoragePaths, UpdaterStorageError>).value;
    final targetPath = paths.filePath(fileName);
    String? tempPath;
    RandomAccessFile? handle;
    try {
      final targetType = FileSystemEntity.typeSync(
        targetPath,
        followLinks: false,
      );
      if (targetType == FileSystemEntityType.link) {
        await Link(targetPath).delete();
      } else if (targetType != FileSystemEntityType.notFound &&
          targetType != FileSystemEntityType.file) {
        return false;
      }

      tempPath = await _createExclusiveTemp(paths.updatesDirectory, fileName);
      if (tempPath == null) return false;
      handle = await File(tempPath).open(mode: FileMode.writeOnly);
      await handle.writeFrom(bytes);
      await handle.flush();
      await handle.close();
      handle = null;
      await File(tempPath).rename(targetPath);
      tempPath = null;
      return true;
    } on Object {
      try {
        await handle?.close();
      } on Object {
        // Best-effort cleanup only.
      }
      if (tempPath != null) {
        try {
          await File(tempPath).delete();
        } on Object {
          // Best-effort cleanup only.
        }
      }
      return false;
    }
  }

  /// Deletes a direct child file or symlink (never a directory).
  Future<bool> deleteFile(String fileName) async {
    if (!isSafeUpdaterFileName(fileName)) return false;
    final pathsResult = await prepare();
    if (pathsResult case Err()) return false;
    final paths =
        (pathsResult as Ok<UpdaterStoragePaths, UpdaterStorageError>).value;
    final targetPath = paths.filePath(fileName);
    try {
      final type = FileSystemEntity.typeSync(targetPath, followLinks: false);
      if (type == FileSystemEntityType.notFound) return true;
      if (type == FileSystemEntityType.link) {
        await Link(targetPath).delete();
        return true;
      }
      if (type == FileSystemEntityType.file) {
        await File(targetPath).delete();
        return true;
      }
      return false;
    } on Object {
      return false;
    }
  }

  /// Validates a stored APK path against the canonical updates directory.
  ///
  /// Returns the canonical path only when [storedPath] is an exact direct
  /// child of `<appSupport>/updates`, is a regular non-symlink file, and — if
  /// [expectedSize] is given — has that exact byte length.
  Future<String?> resolveSafeApkPath(
    String storedPath, {
    int? expectedSize,
  }) async {
    final pathsResult = await prepare();
    if (pathsResult case Err()) return null;
    final paths =
        (pathsResult as Ok<UpdaterStoragePaths, UpdaterStorageError>).value;
    final prefix = '${paths.updatesDirectory}${Platform.pathSeparator}';
    if (!storedPath.startsWith(prefix)) return null;
    final fileName = storedPath.substring(prefix.length);
    if (!isSafeUpdaterFileName(fileName)) return null;
    final expectedPath = '$prefix$fileName';
    if (storedPath != expectedPath) return null;
    try {
      final type = FileSystemEntity.typeSync(expectedPath, followLinks: false);
      if (type != FileSystemEntityType.file) return null;
      final canonical = File(expectedPath).resolveSymbolicLinksSync();
      if (canonical != expectedPath) return null;
      if (expectedSize != null) {
        final length = await File(expectedPath).length();
        if (length != expectedSize) return null;
      }
      return expectedPath;
    } on Object {
      return null;
    }
  }

  /// Creates or truncates a direct child writable file and returns its handle.
  ///
  /// Any existing symlink/file at the target is removed first; a directory or
  /// other special file causes `null`. The caller must close the returned
  /// [RandomAccessFile].
  Future<RandomAccessFile?> createFreshWritableFile(String fileName) async {
    if (!isSafeUpdaterFileName(fileName)) return null;
    final pathsResult = await prepare();
    if (pathsResult case Err()) return null;
    final paths =
        (pathsResult as Ok<UpdaterStoragePaths, UpdaterStorageError>).value;
    final targetPath = paths.filePath(fileName);
    var created = false;
    try {
      final type = FileSystemEntity.typeSync(targetPath, followLinks: false);
      if (type == FileSystemEntityType.link) {
        await Link(targetPath).delete();
      } else if (type == FileSystemEntityType.file) {
        await File(targetPath).delete();
      } else if (type != FileSystemEntityType.notFound) {
        return null;
      }
      await File(targetPath).create(exclusive: true);
      created = true;
      return await File(targetPath).open(mode: FileMode.writeOnly);
    } on Object {
      if (created) {
        try {
          await File(targetPath).delete();
        } on Object {
          // Best-effort cleanup only.
        }
      }
      return null;
    }
  }

  /// Atomically renames a regular `.part` file onto [finalFileName].
  ///
  /// Returns the final canonical path on success, or `null` on any failure.
  Future<String?> commitPartFile({
    required String partFileName,
    required String finalFileName,
  }) async {
    if (!isSafeUpdaterFileName(partFileName) ||
        !isSafeUpdaterFileName(finalFileName)) {
      return null;
    }
    final pathsResult = await prepare();
    if (pathsResult case Err()) return null;
    final paths =
        (pathsResult as Ok<UpdaterStoragePaths, UpdaterStorageError>).value;
    final partPath = paths.filePath(partFileName);
    final finalPath = paths.filePath(finalFileName);
    try {
      final partType = FileSystemEntity.typeSync(partPath, followLinks: false);
      if (partType != FileSystemEntityType.file) return null;
      final canonicalPart = File(partPath).resolveSymbolicLinksSync();
      if (canonicalPart != partPath) return null;

      final finalType = FileSystemEntity.typeSync(
        finalPath,
        followLinks: false,
      );
      if (finalType == FileSystemEntityType.link) {
        await Link(finalPath).delete();
      } else if (finalType != FileSystemEntityType.notFound &&
          finalType != FileSystemEntityType.file) {
        return null;
      }

      await File(partPath).rename(finalPath);
      final canonicalFinal = File(finalPath).resolveSymbolicLinksSync();
      if (canonicalFinal != finalPath) return null;
      return finalPath;
    } on Object {
      return null;
    }
  }

  /// Deletes `.part`, temporary, and unreferenced `brick-*.apk` files.
  ///
  /// Never deletes directories, the cache `update.json`, or any name in
  /// [keepFileNames]; symlinks are unlinked (never followed).
  Future<void> cleanup({required Set<String> keepFileNames}) async {
    final pathsResult = await prepare();
    if (pathsResult case Err()) return;
    final paths =
        (pathsResult as Ok<UpdaterStoragePaths, UpdaterStorageError>).value;
    try {
      await for (final entity in Directory(
        paths.updatesDirectory,
      ).list(followLinks: false)) {
        final separatorIndex = entity.path.lastIndexOf(Platform.pathSeparator);
        if (separatorIndex < 0) continue;
        final name = entity.path.substring(separatorIndex + 1);
        if (keepFileNames.contains(name) || name == kUpdaterManifestFileName) {
          continue;
        }
        if (entity is Link) {
          try {
            await entity.delete();
          } on Object {
            // Best-effort cleanup only.
          }
          continue;
        }
        if (entity is! File || !_isManagedFileName(name)) continue;
        try {
          await entity.delete();
        } on Object {
          // Best-effort cleanup only.
        }
      }
    } on Object {
      return;
    }
  }

  Future<String?> _createExclusiveTemp(
    String directoryPath,
    String baseName,
  ) async {
    final random = Random.secure();
    for (var attempt = 0; attempt < 3; attempt++) {
      final suffix = List<String>.generate(8, (_) {
        return random.nextInt(256).toRadixString(16).padLeft(2, '0');
      }).join();
      final name = '$baseName.tmp-$suffix';
      if (!isSafeUpdaterFileName(name)) return null;
      final path = '$directoryPath${Platform.pathSeparator}$name';
      try {
        await File(path).create(exclusive: true);
        return path;
      } on FileSystemException {
        continue;
      }
    }
    return null;
  }
}

bool _isManagedFileName(String name) {
  if (name.endsWith('.part')) return true;
  if (name.contains('.tmp-')) return true;
  if (name.startsWith('brick-') && name.endsWith('.apk')) return true;
  return false;
}
