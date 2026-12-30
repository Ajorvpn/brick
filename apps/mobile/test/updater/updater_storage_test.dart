// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/data/services/updater_storage.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok;

void main() {
  late Directory tempDir;
  late UpdaterStorage storage;
  late String updatesDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('brick_updater_storage_');
    storage = UpdaterStorage(supportDirectoryProvider: () async => tempDir);
    updatesDir =
        '${tempDir.path}${Platform.pathSeparator}'
        '$kUpdaterUpdatesDirectoryName';
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('prepare', () {
    test('creates and resolves the app-private updates directory', () async {
      final result = await storage.prepare();
      expect(result, isA<Ok<UpdaterStoragePaths, UpdaterStorageError>>());
      final paths =
          (result as Ok<UpdaterStoragePaths, UpdaterStorageError>).value;
      expect(paths.updatesDirectory, updatesDir);
      expect(Directory(updatesDir).existsSync(), isTrue);
      expect(await storage.prepare(), equals(result));
    });

    test('creates a missing support directory', () async {
      final nested = Directory('${tempDir.path}${Platform.pathSeparator}sub');
      final nestedStorage = UpdaterStorage(
        supportDirectoryProvider: () async => nested,
      );
      final result = await nestedStorage.prepare();
      expect(result.isOk, isTrue);
      expect(
        Directory(
          '${nested.path}${Platform.pathSeparator}'
          '$kUpdaterUpdatesDirectoryName',
        ).existsSync(),
        isTrue,
      );
    });

    test('rejects a symlinked or non-directory updates path', () async {
      final outside = await Directory.systemTemp.createTemp('brick_outside_');
      addTearDown(() async {
        if (outside.existsSync()) await outside.delete(recursive: true);
      });
      await Link(updatesDir).create(outside.path);
      final linkResult = await storage.prepare();
      expect(linkResult, isA<Err<UpdaterStoragePaths, UpdaterStorageError>>());
      expect(
        (linkResult as Err<UpdaterStoragePaths, UpdaterStorageError>).error,
        UpdaterStorageError.unsafeLocation,
      );

      await Link(updatesDir).delete();
      await File(updatesDir).writeAsString('not a directory');
      final fileResult = await storage.prepare();
      expect(fileResult.isErr, isTrue);
      expect(
        (fileResult as Err<UpdaterStoragePaths, UpdaterStorageError>).error,
        UpdaterStorageError.unsafeLocation,
      );
    });
  });

  group('atomic writes and bounded reads', () {
    test('writes atomically, overwrites, and leaves no temp files', () async {
      expect(
        await storage.writeBytesAtomically('update.json', [1, 2, 3]),
        isTrue,
      );
      expect(
        await storage.readBytesBounded('update.json', maxBytes: 10),
        equals(Uint8List.fromList([1, 2, 3])),
      );
      expect(await storage.writeBytesAtomically('update.json', [9, 8]), isTrue);
      expect(
        await storage.readBytesBounded('update.json', maxBytes: 10),
        equals(Uint8List.fromList([9, 8])),
      );
      final entries = Directory(updatesDir).listSync();
      expect(entries.length, 1);
      expect(entries.single.path, endsWith('update.json'));
    });

    test(
      'replaces a symlink target without touching the link target',
      () async {
        final outsideFile = File(
          '${tempDir.path}${Platform.pathSeparator}outside.txt',
        );
        await outsideFile.writeAsString('keep');
        final linkPath = '$updatesDir${Platform.pathSeparator}update.json';
        await storage.prepare();
        await Link(linkPath).create(outsideFile.path);

        expect(await storage.writeBytesAtomically('update.json', [7]), isTrue);
        expect(await outsideFile.readAsString(), 'keep');
        expect(
          FileSystemEntity.typeSync(linkPath, followLinks: false),
          FileSystemEntityType.file,
        );
        expect(
          await storage.readBytesBounded('update.json', maxBytes: 10),
          equals(Uint8List.fromList([7])),
        );
      },
    );

    test('reads reject symlinks, oversized files, and bad names', () async {
      await storage.prepare();
      final outsideFile = File(
        '${tempDir.path}${Platform.pathSeparator}outside.txt',
      );
      await outsideFile.writeAsString('secret');
      final linkPath = '$updatesDir${Platform.pathSeparator}update.json';
      await Link(linkPath).create(outsideFile.path);
      expect(
        await storage.readBytesBounded('update.json', maxBytes: 100),
        isNull,
      );
      expect(await outsideFile.readAsString(), 'secret');

      await Link(linkPath).delete();
      await File(linkPath).writeAsBytes(List<int>.filled(11, 1));
      expect(
        await storage.readBytesBounded('update.json', maxBytes: 10),
        isNull,
      );
      expect(
        await storage.readBytesBounded('../outside.txt', maxBytes: 100),
        isNull,
      );
      expect(
        await storage.readBytesBounded('missing.json', maxBytes: 100),
        isNull,
      );
    });

    test('write rejects invalid names and directory targets', () async {
      expect(await storage.writeBytesAtomically('../evil', [1]), isFalse);
      expect(await storage.writeBytesAtomically('', [1]), isFalse);
      await storage.prepare();
      await Directory('$updatesDir${Platform.pathSeparator}update.json')
          .create();
      expect(await storage.writeBytesAtomically('update.json', [1]), isFalse);
    });
  });

  group('APK file handling', () {
    test('creates fresh writable files and removes symlinks safely', () async {
      await storage.prepare();
      final outsideFile = File(
        '${tempDir.path}${Platform.pathSeparator}outside.apk',
      );
      await outsideFile.writeAsBytes([1, 2, 3]);
      final target = '$updatesDir${Platform.pathSeparator}app.apk.part';
      await Link(target).create(outsideFile.path);

      final handle = await storage.createFreshWritableFile('app.apk.part');
      expect(handle, isNotNull);
      await handle!.writeFrom([4, 5]);
      await handle.close();
      expect(await outsideFile.readAsBytes(), equals([1, 2, 3]));
      expect(await File(target).readAsBytes(), equals([4, 5]));

      await Directory('$updatesDir${Platform.pathSeparator}dir.apk.part')
          .create();
      expect(await storage.createFreshWritableFile('dir.apk.part'), isNull);
    });

    test('commits a part file atomically and validates both paths', () async {
      await storage.prepare();
      final partPath = '$updatesDir${Platform.pathSeparator}app.apk.part';
      await File(partPath).writeAsBytes([1, 2, 3]);
      final committed = await storage.commitPartFile(
        partFileName: 'app.apk.part',
        finalFileName: 'app.apk',
      );
      expect(committed, '$updatesDir${Platform.pathSeparator}app.apk');
      expect(File(partPath).existsSync(), isFalse);
      expect(
        await File('$updatesDir${Platform.pathSeparator}app.apk').readAsBytes(),
        equals([1, 2, 3]),
      );

      // Replace an existing symlink without touching its target.
      final outsideFile = File(
        '${tempDir.path}${Platform.pathSeparator}outside2.apk',
      );
      await outsideFile.writeAsBytes([9]);
      await File(partPath).writeAsBytes([7]);
      final finalPath = '$updatesDir${Platform.pathSeparator}app.apk';
      await File(finalPath).delete();
      await Link(finalPath).create(outsideFile.path);
      final replaced = await storage.commitPartFile(
        partFileName: 'app.apk.part',
        finalFileName: 'app.apk',
      );
      expect(replaced, finalPath);
      expect(await outsideFile.readAsBytes(), equals([9]));
      expect(await File(finalPath).readAsBytes(), equals([7]));

      expect(
        await storage.commitPartFile(
          partFileName: '../app.apk.part',
          finalFileName: 'app.apk',
        ),
        isNull,
      );
      expect(
        await storage.commitPartFile(
          partFileName: 'missing.apk.part',
          finalFileName: 'app.apk',
        ),
        isNull,
      );
    });

    test('resolves only exact, regular, non-symlink APK paths', () async {
      await storage.prepare();
      final finalPath = '$updatesDir${Platform.pathSeparator}app.apk';
      await File(finalPath).writeAsBytes([1, 2, 3]);
      expect(
        await storage.resolveSafeApkPath(finalPath, expectedSize: 3),
        finalPath,
      );
      expect(
        await storage.resolveSafeApkPath(finalPath, expectedSize: 4),
        isNull,
      );
      expect(await storage.resolveSafeApkPath('/tmp/outside/app.apk'), isNull);
      expect(
        await storage.resolveSafeApkPath(
          '$updatesDir${Platform.pathSeparator}../app.apk',
        ),
        isNull,
      );

      final outsideFile = File(
        '${tempDir.path}${Platform.pathSeparator}outside3.apk',
      );
      await outsideFile.writeAsBytes([1, 2, 3]);
      final linkPath = '$updatesDir${Platform.pathSeparator}link.apk';
      await Link(linkPath).create(outsideFile.path);
      expect(
        await storage.resolveSafeApkPath(linkPath, expectedSize: 3),
        isNull,
      );
    });
  });

  group('cleanup', () {
    test('removes only managed unreferenced files and symlinks', () async {
      await storage.prepare();
      final sep = Platform.pathSeparator;
      await File('$updatesDir${sep}update.json').writeAsString('{}');
      await File('$updatesDir${sep}brick-keep.apk').writeAsBytes([1]);
      await File('$updatesDir${sep}brick-old.apk').writeAsBytes([2]);
      await File('$updatesDir${sep}old.apk.part').writeAsBytes([3]);
      await File('$updatesDir${sep}update.json.tmp-abc').writeAsBytes([4]);
      await File('$updatesDir${sep}unknown.txt').writeAsString('stay');
      await Directory('$updatesDir${sep}subdir').create();

      final outsideFile = File('${tempDir.path}${sep}outside_cleanup.txt');
      await outsideFile.writeAsString('keep');
      final outsideDir = Directory('${tempDir.path}${sep}outside_dir');
      await outsideDir.create();
      await Link('$updatesDir${sep}evil-link').create(outsideFile.path);

      await storage.cleanup(keepFileNames: {'brick-keep.apk'});

      expect(File('$updatesDir${sep}update.json').existsSync(), isTrue);
      expect(File('$updatesDir${sep}brick-keep.apk').existsSync(), isTrue);
      expect(File('$updatesDir${sep}brick-old.apk').existsSync(), isFalse);
      expect(File('$updatesDir${sep}old.apk.part').existsSync(), isFalse);
      expect(
        File('$updatesDir${sep}update.json.tmp-abc').existsSync(),
        isFalse,
      );
      expect(File('$updatesDir${sep}unknown.txt').existsSync(), isTrue);
      expect(Directory('$updatesDir${sep}subdir').existsSync(), isTrue);
      expect(
        FileSystemEntity.typeSync(
          '$updatesDir${sep}evil-link',
          followLinks: false,
        ),
        FileSystemEntityType.notFound,
      );
      expect(await outsideFile.readAsString(), 'keep');
      expect(outsideDir.existsSync(), isTrue);
    });
  });

  test('validates safe updater file names', () {
    expect(isSafeUpdaterFileName('update.json'), isTrue);
    expect(isSafeUpdaterFileName('brick-0.4.3-arm64-v8a.apk.part'), isTrue);
    for (final name in <String>[
      '',
      '.',
      '..',
      '../x',
      'a/b',
      r'a\b',
      '.hidden',
      'bad name',
      'bad\u0000name',
      'a' * 129,
    ]) {
      expect(isSafeUpdaterFileName(name), isFalse, reason: name);
    }
  });
}
