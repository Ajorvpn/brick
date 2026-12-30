// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/data/services/update_manifest_cache.dart';
import 'package:mobile/features/updater/data/services/updater_storage.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Ok;

import 'updater_test_fixtures.dart';

void main() {
  late Directory tempDir;
  late UpdaterStorage storage;
  late UpdateManifestCache cache;
  late String cachePath;

  UpdateManifest parseFixture({String repo = testRepo}) {
    final result = parseUpdateManifest(
      testManifestString(repo: repo),
      repo: repo,
    );
    return (result as Ok<UpdateManifest, UpdateManifestParseError>).value;
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('brick_updater_cache_');
    storage = UpdaterStorage(supportDirectoryProvider: () async => tempDir);
    cache = UpdateManifestCache(storage: storage);
    cachePath =
        '${tempDir.path}${Platform.pathSeparator}'
        '$kUpdaterUpdatesDirectoryName${Platform.pathSeparator}'
        '$kUpdaterManifestFileName';
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('UpdateManifestCache', () {
    test('writes atomically and reads back a validated manifest', () async {
      final manifest = parseFixture();
      expect(await cache.write(manifest), isTrue);

      final cached = await cache.read();
      expect(cached, isNotNull);
      expect(cached!.version, manifest.version);
      expect(cached.build, manifest.build);
      expect(cached.notes, manifest.notes);
      expect(cached.assets, manifest.assets);
      expect(cached.publishedAt, manifest.publishedAt);

      final entries = Directory(
        '${tempDir.path}${Platform.pathSeparator}'
        '$kUpdaterUpdatesDirectoryName',
      ).listSync();
      expect(entries.length, 1);
      expect(entries.single.path, cachePath);
    });

    test('returns null for a missing cache without creating files', () async {
      expect(await cache.read(), isNull);
      expect(File(cachePath).existsSync(), isFalse);
    });

    test('deletes corrupt, tampered, and oversized cache files', () async {
      for (final corrupt in <String>[
        '{not json',
        '[]',
        testManifestString(schema: 2),
        testManifestString(channel: 'beta'),
        testManifestString().substring(1),
      ]) {
        await cache.write(parseFixture());
        await File(cachePath).writeAsString(corrupt);
        expect(await cache.read(), isNull, reason: corrupt);
        expect(File(cachePath).existsSync(), isFalse);
      }

      await File(cachePath)
          .writeAsBytes(List<int>.filled(kUpdateManifestMaxBytes + 1, 0x20));
      expect(await cache.read(), isNull);
      expect(File(cachePath).existsSync(), isFalse);
    });

    test(
      'deletes a symlinked cache without reading or deleting its target',
      () async {
        await storage.prepare();
        final outside = File(
          '${tempDir.path}${Platform.pathSeparator}outside.json',
        );
        await outside.writeAsString(testManifestString());
        await Link(cachePath).create(outside.path);

        expect(await cache.read(), isNull);
        expect(outside.existsSync(), isTrue);
        expect(
          FileSystemEntity.typeSync(cachePath, followLinks: false),
          FileSystemEntityType.notFound,
        );
      },
    );

    test('does not delete a directory at the cache path', () async {
      await storage.prepare();
      await Directory(cachePath).create();
      expect(await cache.read(), isNull);
      expect(Directory(cachePath).existsSync(), isTrue);
    });

    test('rejects cached assets for a different repository', () async {
      final production = parseFixture();
      expect(await cache.write(production), isTrue);
      final customRepoCache = UpdateManifestCache(
        storage: storage,
        repo: 'Ajorvpn/brick-updater-test',
      );
      expect(await customRepoCache.read(), isNull);
      expect(File(cachePath).existsSync(), isFalse);
    });

    test('write returns false when storage is unavailable', () async {
      final blocked = File('${tempDir.path}${Platform.pathSeparator}blocked');
      await blocked.writeAsString('file');
      final badStorage = UpdaterStorage(
        supportDirectoryProvider: () async => Directory(blocked.path),
      );
      final badCache = UpdateManifestCache(storage: badStorage);
      expect(await badCache.write(parseFixture()), isFalse);
      expect(await badCache.read(), isNull);
    });

    test('delete removes an existing cache', () async {
      expect(await cache.write(parseFixture()), isTrue);
      expect(File(cachePath).existsSync(), isTrue);
      await cache.delete();
      expect(File(cachePath).existsSync(), isFalse);
    });
  });
}
