// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:app_updater_android/app_updater_android.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/domain/pending_update.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';

import 'update_controller_test_support.dart';
import 'updater_test_fixtures.dart';

void main() {
  late UpdateTestHarness h;

  setUp(() async {
    h = await createUpdateTestHarness();
  });

  tearDown(() async {
    await h.dispose();
  });

  test(
    'reconstructs readyToInstall from surviving verified APK after restart',
    () async {
      await h.driveToReady();
      final pendingBefore = h.prefs.getPendingUpdateJson();
      expect(pendingBefore, isNotNull);
      await h.writeStaleFiles();

      h.restartControllerContainer();
      expect(h.state, isA<UpdateIdle>());
      final verifiesBefore = h.hostApi.verifyCalls;

      await h.controller.reconcileOnStartup();

      expect(h.state, isA<UpdateReadyToInstall>());
      final ready = h.state as UpdateReadyToInstall;
      expect(ready.info.version, equals(testVersion));
      expect(ready.apkPath, equals(h.selectedApkPath));
      expect(h.hostApi.verifyCalls, equals(verifiesBefore + 1));
      expect(
        h.hostApi.lastVerifyArgs,
        equals(<Object?>[
          h.selectedApkPath,
          h.payloadSha,
          'dev.brickvpn.mobile',
          testVersion,
        ]),
      );
      expect(h.prefs.getPendingUpdateJson(), equals(pendingBefore));
      expect(File(h.selectedApkPath).existsSync(), isTrue);
      expect(File(h.filePath('update.json')).existsSync(), isTrue);
      expect(File(h.filePath('stale.apk.part')).existsSync(), isFalse);
      expect(
        File(h.filePath('brick-0.1.0-arm64-v8a.apk')).existsSync(),
        isFalse,
      );
    },
  );

  test('installed version caught up clears pending and deletes APK', () async {
    await h.seedReadyOnDisk();
    await h.writeStaleFiles();
    h.hostApi.version = AppVersionInfo(
      versionName: testVersion,
      versionCode: 2006,
    );

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateUpToDate>());
    expect(h.prefs.getPendingUpdateJson(), isNull);
    expect(File(h.selectedApkPath).existsSync(), isFalse);
    expect(h.hostApi.verifyCalls, equals(0));
    expect(File(h.filePath('stale.apk.part')).existsSync(), isFalse);
    expect(File(h.filePath('brick-0.1.0-arm64-v8a.apk')).existsSync(), isFalse);
  });

  test('pending clears to idle when cached manifest is missing', () async {
    await h.seedReadyOnDisk(writeCache: false);
    await h.writeStaleFiles();

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateIdle>());
    expect(h.prefs.getPendingUpdateJson(), isNull);
    expect(File(h.selectedApkPath).existsSync(), isFalse);
    expect(h.hostApi.verifyCalls, equals(0));
    expect(File(h.filePath('stale.apk.part')).existsSync(), isFalse);
  });

  test(
    'cached manifest yields available offline and cleanup runs after',
    () async {
      h.online = false;
      await h.writeCache(h.manifestJson);
      await h.writeStaleFiles();

      await h.controller.reconcileOnStartup();

      expect(h.state, isA<UpdateAvailable>());
      expect((h.state as UpdateAvailable).info.version, equals(testVersion));
      expect(h.transport.requests, isEmpty);
      expect(File(h.filePath('stale.apk.part')).existsSync(), isFalse);
      expect(
        File(h.filePath('brick-0.1.0-arm64-v8a.apk')).existsSync(),
        isFalse,
      );
      expect(File(h.filePath('update.json')).existsSync(), isTrue);
    },
  );

  test('skipped cached version is suppressed on startup', () async {
    await h.writeCache(h.manifestJson);
    await h.prefs.setSkippedUpdateVersion(testVersion);

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateUpToDate>());
    expect(h.transport.requests, isEmpty);
  });

  test('installed caught up with cached manifest reports up to date', () async {
    await h.writeCache(h.manifestJson);
    await h.writeStaleFiles();
    h.hostApi.version = AppVersionInfo(versionName: '0.5.0', versionCode: 2008);

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateUpToDate>());
    expect(h.hostApi.verifyCalls, equals(0));
    expect(File(h.filePath('stale.apk.part')).existsSync(), isFalse);
  });

  test('pending caught up but cached newer offers the newer version', () async {
    await h.seedReadyOnDisk();
    const newerVersion = '0.4.4';
    final newerManifest = manifestJsonFor(
      sha256: h.payloadSha,
      size: h.payload.length,
      version: newerVersion,
      build: 7,
    );
    await h.writeCache(newerManifest);
    h.hostApi.version = AppVersionInfo(
      versionName: testVersion,
      versionCode: 2006,
    );

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateAvailable>());
    expect((h.state as UpdateAvailable).info.version, equals(newerVersion));
    expect(h.prefs.getPendingUpdateJson(), isNull);
    expect(File(h.selectedApkPath).existsSync(), isFalse);
  });

  test(
    'corrupt pending record is ignored and unreferenced APK cleaned',
    () async {
      await h.seedReadyOnDisk(writePending: false);
      await h.prefs.setPendingUpdateJson('{corrupt');
      await h.writeStaleFiles();

      await h.controller.reconcileOnStartup();

      expect(h.state, isA<UpdateAvailable>());
      expect(h.prefs.getPendingUpdateJson(), isNull);
      expect(File(h.selectedApkPath).existsSync(), isFalse);
      expect(h.hostApi.verifyCalls, equals(0));
      expect(File(h.filePath('stale.apk.part')).existsSync(), isFalse);
    },
  );

  test('pending with mismatched cache is cleared and cache offered', () async {
    await h.seedReadyOnDisk(writeCache: false);
    const newerVersion = '0.4.4';
    final newerManifest = manifestJsonFor(
      sha256: h.payloadSha,
      size: h.payload.length,
      version: newerVersion,
      build: 7,
    );
    await h.writeCache(newerManifest);

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateAvailable>());
    expect((h.state as UpdateAvailable).info.version, equals(newerVersion));
    expect(h.prefs.getPendingUpdateJson(), isNull);
    expect(File(h.selectedApkPath).existsSync(), isFalse);
    expect(h.hostApi.verifyCalls, equals(0));
  });

  test('pending failing verification is deleted and cache offered', () async {
    await h.seedReadyOnDisk();
    await h.writeStaleFiles();
    h.hostApi.verifyHandler = (_, _, _, _) => ApkVerificationResult(
      hashMatches: true,
      packageMatches: true,
      versionMatches: true,
      signerMatches: false,
      signerCheckSupported: true,
      archiveParsed: true,
    );

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateAvailable>());
    expect(h.hostApi.verifyCalls, equals(1));
    expect(h.prefs.getPendingUpdateJson(), isNull);
    expect(File(h.selectedApkPath).existsSync(), isFalse);
    expect(File(h.filePath('stale.apk.part')).existsSync(), isFalse);
  });

  test('pending with wrong file size is deleted', () async {
    await h.seedReadyOnDisk();
    await File(h.selectedApkPath).writeAsBytes(h.payload.sublist(0, 10));

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateAvailable>());
    expect(h.hostApi.verifyCalls, equals(0));
    expect(h.prefs.getPendingUpdateJson(), isNull);
    expect(File(h.selectedApkPath).existsSync(), isFalse);
  });

  test('pending with missing file is cleared', () async {
    await h.seedReadyOnDisk();
    await File(h.selectedApkPath).delete();

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateAvailable>());
    expect(h.hostApi.verifyCalls, equals(0));
    expect(h.prefs.getPendingUpdateJson(), isNull);
    expect(File(h.selectedApkPath).existsSync(), isFalse);
  });

  test('pending native verification exception is deleted safely', () async {
    await h.seedReadyOnDisk();
    h.hostApi.verifyError = StateError('native boom /secret/path');

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateAvailable>());
    expect(h.hostApi.verifyCalls, equals(1));
    expect(h.prefs.getPendingUpdateJson(), isNull);
    expect(File(h.selectedApkPath).existsSync(), isFalse);
    expect(h.state.toString(), isNot(contains('/secret/path')));
  });

  test('native version failure aborts reconciliation before cleanup', () async {
    await h.seedReadyOnDisk();
    await h.writeStaleFiles();
    h.hostApi.versionError = StateError('native boom /secret/path');

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateFailed>());
    final failed = h.state as UpdateFailed;
    final failure = failed.failure as UpdateCheckFailure;
    expect(
      failure.reason,
      equals(UpdateCheckFailureReason.deviceInfoUnavailable),
    );
    expect(failure.toString(), isNot(contains('/secret/path')));
    expect(h.prefs.getPendingUpdateJson(), isNotNull);
    expect(File(h.selectedApkPath).existsSync(), isTrue);
    expect(File(h.filePath('stale.apk.part')).existsSync(), isTrue);
    expect(File(h.filePath('brick-0.1.0-arm64-v8a.apk')).existsSync(), isTrue);
    expect(h.hostApi.verifyCalls, equals(0));
  });

  test(
    'storage prepare failure aborts reconciliation without cleanup',
    () async {
      final custom = await createUpdateTestHarness(
        supportDirectoryProvider: () async {
          throw StateError('storage /secret/path');
        },
      );
      addTearDown(custom.dispose);

      await custom.controller.reconcileOnStartup();

      expect(custom.state, isA<UpdateFailed>());
      final failed = custom.state as UpdateFailed;
      final failure = failed.failure as UpdateStorageFailure;
      expect(failure.stage, equals(UpdateStorageStage.check));
      expect(failure.messageKey, equals('updater.check_failed'));
      expect(failure.toString(), isNot(contains('/secret/path')));
      expect(custom.hostApi.getVersionCalls, equals(0));
    },
  );

  test(
    'cached manifest for unsupported device fails and cleans stale',
    () async {
      await h.writeCache(h.manifestJson);
      await h.writeStaleFiles();
      h.hostApi.abis = <String>['mips'];

      await h.controller.reconcileOnStartup();

      expect(h.state, isA<UpdateFailed>());
      final failure = (h.state as UpdateFailed).failure;
      expect(failure, isA<UpdateUnsupportedDeviceFailure>());
      expect(failure.kind, equals(UpdateFailureKind.unsupportedDevice));
      expect(File(h.filePath('stale.apk.part')).existsSync(), isFalse);
    },
  );

  test('pending path outside storage never deletes the outside file', () async {
    final outside = File(
      '${h.tempDir.path}${Platform.pathSeparator}outside.apk',
    );
    await outside.writeAsBytes(h.payload, flush: true);
    await h.writeCache(h.manifestJson);
    final pending = PendingUpdate(
      version: testVersion,
      tag: testTag,
      assetKey: 'arm64-v8a',
      path: outside.path,
      sha256: h.payloadSha,
      size: h.payload.length,
    );
    await h.prefs.setPendingUpdateJson(pending.toJsonString());

    await h.controller.reconcileOnStartup();

    expect(h.state, isA<UpdateAvailable>());
    expect(h.prefs.getPendingUpdateJson(), isNull);
    expect(outside.existsSync(), isTrue);
    expect(await outside.readAsBytes(), equals(h.payload));
  });

  test('semantically invalid pending record skips cleanup safely', () async {
    await h.writeStaleFiles();
    await h.prefs.setPendingUpdateJson(
      '{"version":"$testVersion","tag":"$testTag",'
      '"asset":"arm64-v8a","path":"${h.selectedApkPath}",'
      '"sha256":"abc","size":12}',
    );

    await h.controller.cleanup();

    expect(File(h.filePath('stale.apk.part')).existsSync(), isTrue);
    expect(File(h.filePath('brick-0.1.0-arm64-v8a.apk')).existsSync(), isTrue);
  });

  test('concurrent reconcile calls share one verification', () async {
    await h.seedReadyOnDisk();

    final first = h.controller.reconcileOnStartup();
    final second = h.controller.reconcileOnStartup();
    expect(identical(first, second), isTrue);
    await Future.wait(<Future<void>>[first, second]);

    expect(h.hostApi.verifyCalls, equals(1));
    expect(h.state, isA<UpdateReadyToInstall>());
  });
}
