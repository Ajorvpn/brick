// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:app_updater_android/app_updater_android.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/data/services/apk_downloader.dart';
import 'package:mobile/features/updater/data/services/update_manifest_cache.dart';
import 'package:mobile/features/updater/domain/asset_selection.dart';
import 'package:mobile/features/updater/domain/pending_update.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:shared_utils/shared_utils.dart' show Ok;

import 'fake_updater_transport.dart';
import 'update_controller_test_support.dart';
import 'updater_test_fixtures.dart';

ApkVerificationResult _verification({
  bool archiveParsed = true,
  bool hashMatches = true,
  bool packageMatches = true,
  bool versionMatches = true,
  bool signerMatches = true,
  bool signerCheckSupported = true,
  String? detail,
}) {
  return ApkVerificationResult(
    hashMatches: hashMatches,
    packageMatches: packageMatches,
    versionMatches: versionMatches,
    signerMatches: signerMatches,
    signerCheckSupported: signerCheckSupported,
    archiveParsed: archiveParsed,
    detail: detail,
  );
}

UpdateFailed _expectFailed(UpdateState state) {
  expect(state, isA<UpdateFailed>());
  return state as UpdateFailed;
}

Future<void> _waitUntil(bool Function() condition) async {
  for (var i = 0; i < 500; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  fail('condition was not met');
}

PendingUpdate _readPending(UpdateTestHarness h) {
  final raw = h.prefs.getPendingUpdateJson();
  expect(raw, isNotNull);
  final parsed = parsePendingUpdate(raw!);
  expect(parsed.isOk, isTrue);
  return (parsed as Ok<PendingUpdate, PendingUpdateParseError>).value;
}

void main() {
  late UpdateTestHarness h;

  setUp(() async {
    h = await createUpdateTestHarness();
  });

  tearDown(() async {
    await h.dispose();
  });

  group('check throttling and offline behavior', () {
    test('auto check is throttled for 24 hours without network', () async {
      h.now = DateTime.utc(2026, 12, 30, 12);
      final last = h.now.subtract(const Duration(hours: 23));
      await h.prefs.setLastUpdateCheckAt(last);
      var calls = 0;
      h.transport.handler = (uri, headers) async {
        calls++;
        return fakeResponse(statusCode: 500);
      };

      await h.controller.check();

      expect(calls, 0);
      expect(h.transport.requests, isEmpty);
      expect(h.state, isA<UpdateIdle>());
      expect(h.prefs.getLastUpdateCheckAt(), equals(last));
    });

    test(
      'stale auto check fetches, caches manifest, and writes timestamp',
      () async {
        h.now = DateTime.utc(2026, 12, 30, 12);
        final last = h.now.subtract(const Duration(hours: 25));
        await h.prefs.setLastUpdateCheckAt(last);

        await h.controller.check();

        expect(h.state, isA<UpdateAvailable>());
        final available = h.state as UpdateAvailable;
        expect(available.info.version, equals(testVersion));
        expect(available.info.assetKey, equals('arm64-v8a'));
        expect(h.prefs.getLastUpdateCheckAt(), equals(h.now));
        expect(h.transport.requests, hasLength(1));
        final cached = await UpdateManifestCache(storage: h.storage).read();
        expect(cached, isNotNull);
        expect(cached!.version, equals(testVersion));
      },
    );

    test('failed check does not advance timestamp or cache', () async {
      h.transport.handler = (uri, headers) async {
        return fakeResponse(statusCode: 500);
      };

      await h.controller.check(force: true);

      final failed = _expectFailed(h.state);
      final failure = failed.failure;
      expect(failure, isA<UpdateCheckFailure>());
      expect(
        (failure as UpdateCheckFailure).reason,
        equals(UpdateCheckFailureReason.httpStatus),
      );
      expect(failure.statusCode, equals(500));
      expect(h.prefs.getLastUpdateCheckAt(), isNull);
      expect(h.transport.requests, hasLength(3));
      expect(await UpdateManifestCache(storage: h.storage).read(), isNull);
      expect(File(h.filePath('update.json')).existsSync(), isFalse);
    });

    test('force bypasses the 24-hour throttle', () async {
      h.now = DateTime.utc(2026, 12, 30, 12);
      final last = h.now.subtract(const Duration(hours: 1));
      await h.prefs.setLastUpdateCheckAt(last);

      await h.controller.check(force: true);

      expect(h.state, isA<UpdateAvailable>());
      expect(h.prefs.getLastUpdateCheckAt(), equals(h.now));
      expect(h.transport.requests, hasLength(1));
    });

    test('auto check offline is a silent no-op', () async {
      h.online = false;

      await h.controller.check();

      expect(h.state, isA<UpdateIdle>());
      expect(h.transport.requests, isEmpty);
      expect(h.prefs.getLastUpdateCheckAt(), isNull);
    });

    test('manual check offline reports a typed offline failure', () async {
      h.online = false;

      await h.controller.check(force: true);

      final failed = _expectFailed(h.state);
      expect(failed.failure, isA<UpdateOfflineFailure>());
      expect(failed.failure.kind, equals(UpdateFailureKind.offline));
      expect(failed.failure.messageKey, equals('updater.offline'));
      expect(h.transport.requests, isEmpty);
      expect(h.prefs.getLastUpdateCheckAt(), isNull);
    });

    test('installed version equal to manifest reports up to date', () async {
      h.hostApi.version = AppVersionInfo(
        versionName: testVersion,
        versionCode: 2006,
      );

      await h.controller.check(force: true);

      expect(h.state, isA<UpdateUpToDate>());
      expect(h.prefs.getLastUpdateCheckAt(), equals(h.now));
    });

    test('no supported ABI maps to unsupportedDevice failure', () async {
      h.hostApi.abis = <String>['mips'];

      await h.controller.check(force: true);

      final failed = _expectFailed(h.state);
      final failure = failed.failure;
      expect(failure, isA<UpdateUnsupportedDeviceFailure>());
      expect(failure.kind, equals(UpdateFailureKind.unsupportedDevice));
      expect(
        (failure as UpdateUnsupportedDeviceFailure).reason,
        equals(UpdateAssetSelectionFailureReason.unsupportedDevice),
      );
      expect(failure.messageKey, equals('updater.unsupported_device'));
      expect(h.prefs.getLastUpdateCheckAt(), equals(h.now));
    });

    test('versionCode not newer maps to up to date', () async {
      h.hostApi.version = AppVersionInfo(
        versionName: '0.4.2',
        versionCode: 2006,
      );

      await h.controller.check(force: true);

      expect(h.state, isA<UpdateUpToDate>());
    });

    test('universal install selects the universal asset', () async {
      h.hostApi.version = AppVersionInfo(versionName: '0.4.2', versionCode: 5);

      await h.controller.check(force: true);

      expect(h.state, isA<UpdateAvailable>());
      expect((h.state as UpdateAvailable).info.assetKey, equals('universal'));
    });

    test('native device info failure is typed and leaks nothing', () async {
      h.hostApi.versionError = StateError('boom /secret/path');

      await h.controller.check(force: true);

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateCheckFailure;
      expect(
        failure.reason,
        equals(UpdateCheckFailureReason.deviceInfoUnavailable),
      );
      expect(failure.messageKey, equals('updater.check_failed'));
      expect(failure.toString(), isNot(contains('/secret/path')));
      expect(failed.toString(), isNot(contains('/secret/path')));
      expect(h.prefs.getLastUpdateCheckAt(), equals(h.now));
      expect(await UpdateManifestCache(storage: h.storage).read(), isNotNull);
    });
  });

  group('skip and later', () {
    test(
      'skip persists the version, suppresses it, and allows newer versions',
      () async {
        await h.driveToAvailable();
        final requestsBeforeSkip = h.transport.requests.length;

        await h.controller.skip();

        expect(h.state, isA<UpdateUpToDate>());
        expect(h.prefs.getSkippedUpdateVersion(), equals(testVersion));
        expect(h.transport.requests, hasLength(requestsBeforeSkip));

        await h.controller.check(force: true);
        expect(h.state, isA<UpdateUpToDate>());
        expect(h.prefs.getSkippedUpdateVersion(), equals(testVersion));
        expect(h.transport.requests.length, greaterThan(requestsBeforeSkip));

        const nextVersion = '0.4.4';
        final nextManifest = manifestJsonFor(
          sha256: h.payloadSha,
          size: h.payload.length,
          version: nextVersion,
          build: 7,
        );
        h.transport.handler = (uri, headers) async {
          if (uri.path.endsWith('update.json')) {
            return fakeResponse(body: nextManifest);
          }
          return fakeResponse(statusCode: 404);
        };

        await h.controller.check(force: true);
        expect(h.state, isA<UpdateAvailable>());
        expect((h.state as UpdateAvailable).info.version, equals(nextVersion));
        expect(h.prefs.getSkippedUpdateVersion(), equals(testVersion));
      },
    );

    test('malformed stored skipped version is cleared and ignored', () async {
      await h.prefs.setSkippedUpdateVersion('not-a-version');

      await h.driveToAvailable();

      expect(h.prefs.getSkippedUpdateVersion(), isNull);
      expect(h.state, isA<UpdateAvailable>());
    });

    test(
      'later only dismisses UI for the session and resets on newer',
      () async {
        await h.driveToAvailable();
        final skippedBefore = h.prefs.getSkippedUpdateVersion();
        final pendingBefore = h.prefs.getPendingUpdateJson();
        final checkedBefore = h.prefs.getLastUpdateCheckAt();
        final requestsBefore = h.transport.requests.length;

        await h.controller.later();

        expect(h.state, isA<UpdateAvailable>());
        expect(h.controller.dismissedVersion, equals(testVersion));
        expect(h.prefs.getSkippedUpdateVersion(), equals(skippedBefore));
        expect(h.prefs.getPendingUpdateJson(), equals(pendingBefore));
        expect(h.prefs.getLastUpdateCheckAt(), equals(checkedBefore));
        expect(h.transport.requests, hasLength(requestsBefore));

        const nextVersion = '0.4.4';
        final nextManifest = manifestJsonFor(
          sha256: h.payloadSha,
          size: h.payload.length,
          version: nextVersion,
          build: 7,
        );
        h.transport.handler = (uri, headers) async {
          return fakeResponse(body: nextManifest);
        };
        await h.controller.check(force: true);
        expect(h.state, isA<UpdateAvailable>());
        expect(h.controller.dismissedVersion, isNull);
      },
    );

    test('later dismisses a ready-to-install banner without changing state or '
        'deleting the APK', () async {
      await h.driveToReady();
      final pendingBefore = h.prefs.getPendingUpdateJson();

      await h.controller.later();

      expect(h.state, isA<UpdateReadyToInstall>());
      expect(h.controller.dismissedVersion, equals(testVersion));
      expect(h.prefs.getPendingUpdateJson(), equals(pendingBefore));
      expect(File(h.selectedApkPath).existsSync(), isTrue);
      expect(h.hostApi.installCalls, equals(0));
    });

    test('skip from a failed download persists and clears state', () async {
      await h.driveToAvailable();
      h.transport.handler = (uri, headers) async {
        return fakeResponse(statusCode: 500);
      };
      await h.controller.download();
      expect(_expectFailed(h.state).failure, isA<UpdateDownloadFailure>());

      await h.controller.skip();

      expect(h.state, isA<UpdateUpToDate>());
      expect(h.prefs.getSkippedUpdateVersion(), equals(testVersion));
      expect(h.prefs.getPendingUpdateJson(), isNull);
    });
  });

  group('download and verification', () {
    test(
      'download transitions through states, verifies, persists pending, ready',
      () async {
        final states = <UpdateState>[];
        final sub = h.container.listen(updateControllerProvider, (_, next) {
          states.add(next);
        });
        addTearDown(sub.close);

        await h.driveToReady();

        expect(states.whereType<UpdateChecking>(), isNotEmpty);
        expect(states.whereType<UpdateAvailable>(), isNotEmpty);
        expect(states.whereType<UpdateDownloading>(), isNotEmpty);
        expect(states.whereType<UpdateVerifying>(), isNotEmpty);
        expect(states.whereType<UpdateReadyToInstall>(), isNotEmpty);

        final ready = h.state as UpdateReadyToInstall;
        expect(ready.info.version, equals(testVersion));
        expect(ready.apkPath, equals(h.selectedApkPath));
        expect(File(ready.apkPath).existsSync(), isTrue);
        expect(await File(ready.apkPath).readAsBytes(), equals(h.payload));
        expect(File('${ready.apkPath}.part').existsSync(), isFalse);
        expect(h.hostApi.verifyCalls, equals(1));
        expect(
          h.hostApi.lastVerifyArgs,
          equals(<Object?>[
            h.selectedApkPath,
            h.payloadSha,
            kUpdaterPackageName,
            testVersion,
          ]),
        );
        final pending = _readPending(h);
        expect(pending.version, equals(testVersion));
        expect(pending.tag, equals(testTag));
        expect(pending.assetKey, equals('arm64-v8a'));
        expect(pending.path, equals(h.selectedApkPath));
        expect(pending.sha256, equals(h.payloadSha));
        expect(pending.size, equals(h.payload.length));
        expect(h.prefs.getLastUpdateCheckAt(), equals(h.now));
      },
    );

    test('download progress is reported while streaming', () async {
      ControllableBody? body;
      h.transport.handler = (uri, headers) async {
        if (uri.path.endsWith('update.json')) {
          return fakeResponse(body: h.manifestJson);
        }
        final next = ControllableBody();
        body = next;
        return fakeResponse(stream: next.stream);
      };
      await h.driveToAvailable();
      final future = h.controller.download();
      await _waitUntil(() => body != null);
      final streaming = body!;
      await streaming.listened.future;
      await Future<void>.delayed(const Duration(milliseconds: 300));

      final half = h.payload.length ~/ 2;
      streaming.add(h.payload.sublist(0, half));
      await _waitUntil(() {
        final current = h.state;
        return current is UpdateDownloading &&
            current.progress.receivedBytes > 0;
      });
      final downloading = h.state as UpdateDownloading;
      expect(downloading.progress.receivedBytes, greaterThan(0));
      expect(downloading.progress.totalBytes, equals(h.payload.length));
      expect(downloading.progress.fraction, greaterThan(0));
      expect(downloading.progress.fraction, lessThan(1));
      expect(downloading.progress.percent, greaterThan(0));
      expect(downloading.progress.percent, lessThan(100));

      streaming.add(h.payload.sublist(half));
      await streaming.close();
      await future;
      expect(h.state, isA<UpdateReadyToInstall>());
    });

    test('download failure maps typed failure and allows retry', () async {
      await h.driveToAvailable();
      h.transport.handler = (uri, headers) async {
        return fakeResponse(statusCode: 500);
      };

      await h.controller.download();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateDownloadFailure;
      expect(failure.reason, equals(ApkDownloadFailureReason.httpStatus));
      expect(failure.statusCode, equals(500));
      expect(failure.messageKey, equals('updater.download_failed'));
      expect(h.prefs.getPendingUpdateJson(), isNull);
      expect(File(h.selectedApkPath).existsSync(), isFalse);
      expect(File('${h.selectedApkPath}.part').existsSync(), isFalse);
      expect(h.hostApi.verifyCalls, equals(0));

      h.transport.handler = (uri, headers) async {
        return fakeResponse(stream: Stream<List<int>>.value(h.payload));
      };
      await h.controller.download();
      expect(h.state, isA<UpdateReadyToInstall>());
      expect(File(h.selectedApkPath).existsSync(), isTrue);
      expect(h.hostApi.verifyCalls, equals(1));
    });

    test('download hash mismatch fails and leaves no APK', () async {
      final badManifest = manifestJsonFor(
        sha256: testSha256(9),
        size: h.payload.length,
      );
      h.transport.handler = (uri, headers) async {
        if (uri.path.endsWith('update.json')) {
          return fakeResponse(body: badManifest);
        }
        return fakeResponse(stream: Stream<List<int>>.value(h.payload));
      };
      await h.driveToAvailable();

      await h.controller.download();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateDownloadFailure;
      expect(failure.reason, equals(ApkDownloadFailureReason.hashMismatch));
      expect(File(h.selectedApkPath).existsSync(), isFalse);
      expect(File('${h.selectedApkPath}.part').existsSync(), isFalse);
      expect(h.prefs.getPendingUpdateJson(), isNull);
      expect(h.hostApi.verifyCalls, equals(0));
    });

    test('insufficient storage fails download before writing', () async {
      h.hostApi.freeStorageBytes = 0;
      await h.driveToAvailable();

      await h.controller.download();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateDownloadFailure;
      expect(
        failure.reason,
        equals(ApkDownloadFailureReason.insufficientStorage),
      );
      expect(File(h.selectedApkPath).existsSync(), isFalse);
      expect(h.prefs.getPendingUpdateJson(), isNull);
    });

    test('pending persistence failure deletes the verified APK', () async {
      final custom = await createUpdateTestHarness(
        prefs: ThrowingPendingPrefs(),
      );
      addTearDown(custom.dispose);
      await custom.driveToAvailable();

      await custom.controller.download();

      final failed = _expectFailed(custom.state);
      final failure = failed.failure as UpdateStorageFailure;
      expect(failure.stage, equals(UpdateStorageStage.download));
      expect(failure.messageKey, equals('updater.download_failed'));
      expect(custom.hostApi.verifyCalls, equals(1));
      expect(File(custom.selectedApkPath).existsSync(), isFalse);
      expect(custom.prefs.getPendingUpdateJson(), isNull);
    });

    test('verification failures delete APK and allow retry', () async {
      await h.driveToAvailable();
      final cases = <({ApkVerificationResult result, String detail})>[
        (result: _verification(archiveParsed: false), detail: 'parse_failed'),
        (result: _verification(hashMatches: false), detail: 'hash_mismatch'),
        (
          result: _verification(packageMatches: false),
          detail: 'package_mismatch',
        ),
        (
          result: _verification(versionMatches: false),
          detail: 'version_mismatch',
        ),
        (
          result: _verification(signerMatches: false),
          detail: 'signer_mismatch',
        ),
        (
          result: _verification(
            hashMatches: false,
            signerMatches: false,
            signerCheckSupported: false,
          ),
          detail: 'hash_mismatch',
        ),
      ];

      for (final entry in cases) {
        h.hostApi.verifyHandler = (_, _, _, _) => entry.result;
        await h.controller.download();
        final failed = _expectFailed(h.state);
        final failure = failed.failure as UpdateVerifyFailure;
        expect(failure.detail, equals(entry.detail));
        expect(failure.kind, equals(UpdateFailureKind.verifyFailed));
        expect(failure.messageKey, equals('updater.verify_failed'));
        expect(File(h.selectedApkPath).existsSync(), isFalse);
        expect(File('${h.selectedApkPath}.part').existsSync(), isFalse);
        expect(h.prefs.getPendingUpdateJson(), isNull);
      }

      h.hostApi.verifyHandler = null;
      await h.controller.download();
      expect(h.state, isA<UpdateReadyToInstall>());
      expect(File(h.selectedApkPath).existsSync(), isTrue);
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
    });

    test('API 24-27 without signer support accepts core matches', () async {
      await h.driveToAvailable();
      h.hostApi.verifyHandler = (_, _, _, _) =>
          _verification(signerMatches: false, signerCheckSupported: false);

      await h.controller.download();

      expect(h.state, isA<UpdateReadyToInstall>());
      expect(File(h.selectedApkPath).existsSync(), isTrue);
      expect(_readPending(h).version, equals(testVersion));
    });

    test('verification exception deletes APK and leaks no detail', () async {
      await h.driveToAvailable();
      h.hostApi.verifyError = StateError('native boom /secret/path');

      await h.controller.download();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateVerifyFailure;
      expect(failure.detail, equals('platform_error'));
      expect(failure.toString(), isNot(contains('/secret/path')));
      expect(failed.toString(), isNot(contains('/secret/path')));
      expect(File(h.selectedApkPath).existsSync(), isFalse);
      expect(h.prefs.getPendingUpdateJson(), isNull);

      h.hostApi.verifyError = null;
      await h.controller.download();
      expect(h.state, isA<UpdateReadyToInstall>());
    });

    test('cancelling a download cleans up and returns to available', () async {
      ControllableBody? body;
      h.transport.handler = (uri, headers) async {
        if (uri.path.endsWith('update.json')) {
          return fakeResponse(body: h.manifestJson);
        }
        final next = ControllableBody();
        body = next;
        return fakeResponse(stream: next.stream);
      };
      await h.driveToAvailable();
      final downloadFuture = h.controller.download();
      await _waitUntil(() => body != null);
      final streaming = body!;
      await streaming.listened.future;
      streaming.add(h.payload.sublist(0, 100));
      await _waitUntil(() => h.state is UpdateDownloading);

      await h.controller.cancelDownload();
      await downloadFuture;
      await h.controller.cancelDownload();

      expect(h.state, isA<UpdateAvailable>());
      expect(streaming.cancelled, isTrue);
      expect(File(h.selectedApkPath).existsSync(), isFalse);
      expect(File('${h.selectedApkPath}.part').existsSync(), isFalse);
      expect(h.prefs.getPendingUpdateJson(), isNull);
      await streaming.close();

      h.transport.handler = (uri, headers) async {
        return fakeResponse(stream: Stream<List<int>>.value(h.payload));
      };
      await h.controller.download();
      expect(h.state, isA<UpdateReadyToInstall>());
    });
  });

  group('install flow', () {
    test('pending confirmation install succeeds and cleans up', () async {
      await h.driveToReady();
      final states = <UpdateState>[];
      final sub = h.container.listen(updateControllerProvider, (_, next) {
        states.add(next);
      });
      addTearDown(sub.close);

      await h.controller.install();

      expect(h.state, isA<UpdateUpToDate>());
      expect(states.whereType<UpdateInstalling>(), isNotEmpty);
      expect(states.whereType<UpdateAwaitingUserConfirmation>(), isNotEmpty);
      expect(h.hostApi.installCalls, equals(1));
      expect(h.hostApi.awaitCalls, equals(1));
      expect(h.hostApi.lastInstallPath, equals(h.selectedApkPath));
      expect(h.prefs.getPendingUpdateJson(), isNull);
      expect(File(h.selectedApkPath).existsSync(), isFalse);
    });

    test('direct success does not await confirmation', () async {
      await h.driveToReady();
      h.hostApi.installHandler = (_) async =>
          InstallResult(outcome: InstallOutcome.success, statusCode: 0);

      await h.controller.install();

      expect(h.state, isA<UpdateUpToDate>());
      expect(h.hostApi.awaitCalls, equals(0));
      expect(h.prefs.getPendingUpdateJson(), isNull);
      expect(File(h.selectedApkPath).existsSync(), isFalse);
    });

    test(
      'missing permission awaits permission and retries after grant',
      () async {
        await h.driveToReady();
        h.hostApi.canInstall = false;

        await h.controller.install();

        expect(h.state, isA<UpdateAwaitingPermission>());
        final awaiting = h.state as UpdateAwaitingPermission;
        expect(awaiting.info.version, equals(testVersion));
        expect(awaiting.apkPath, equals(h.selectedApkPath));
        expect(h.hostApi.canInstallCalls, equals(1));
        expect(h.hostApi.openSettingsCalls, equals(1));
        expect(h.hostApi.installCalls, equals(0));
        expect(h.prefs.getPendingUpdateJson(), isNotNull);
        expect(File(h.selectedApkPath).existsSync(), isTrue);

        h.hostApi.canInstall = true;
        await h.controller.install();

        expect(h.state, isA<UpdateUpToDate>());
        expect(h.hostApi.canInstallCalls, equals(2));
        expect(h.hostApi.openSettingsCalls, equals(1));
        expect(h.hostApi.installCalls, equals(1));
        expect(h.hostApi.awaitCalls, equals(1));
        expect(h.prefs.getPendingUpdateJson(), isNull);
        expect(File(h.selectedApkPath).existsSync(), isFalse);
      },
    );

    test('install with openSettingsIfMissing false awaits permission without '
        'reopening settings and installs once granted', () async {
      await h.driveToReady();
      h.hostApi.canInstall = false;

      await h.controller.install(openSettingsIfMissing: false);

      expect(h.state, isA<UpdateAwaitingPermission>());
      expect(h.hostApi.canInstallCalls, equals(1));
      expect(h.hostApi.openSettingsCalls, equals(0));
      expect(h.hostApi.installCalls, equals(0));
      expect(File(h.selectedApkPath).existsSync(), isTrue);

      await h.controller.install(openSettingsIfMissing: false);

      expect(h.state, isA<UpdateAwaitingPermission>());
      expect(h.hostApi.canInstallCalls, equals(2));
      expect(h.hostApi.openSettingsCalls, equals(0));
      expect(h.hostApi.installCalls, equals(0));

      h.hostApi.canInstall = true;
      await h.controller.install(openSettingsIfMissing: false);

      expect(h.state, isA<UpdateUpToDate>());
      expect(h.hostApi.canInstallCalls, equals(3));
      expect(h.hostApi.openSettingsCalls, equals(0));
      expect(h.hostApi.installCalls, equals(1));
      expect(h.hostApi.awaitCalls, equals(1));
      expect(h.prefs.getPendingUpdateJson(), isNull);
      expect(File(h.selectedApkPath).existsSync(), isFalse);
    });

    test('openInstallPermissionSettings is best effort', () async {
      h.hostApi.openSettingsError = StateError('settings unavailable');

      await h.controller.openInstallPermissionSettings();

      expect(h.hostApi.openSettingsCalls, equals(1));
    });

    test('blocked outcome keeps APK and allows retry', () async {
      await h.driveToReady();
      h.hostApi.installHandler = (_) async =>
          InstallResult(outcome: InstallOutcome.blocked, statusCode: -2);

      await h.controller.install();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateBlockedFailure;
      expect(failure.kind, equals(UpdateFailureKind.blocked));
      expect(failure.statusCode, equals(-2));
      expect(failure.messageKey, equals('updater.install_blocked'));
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
      expect(File(h.selectedApkPath).existsSync(), isTrue);

      h.hostApi.installHandler = (_) async =>
          InstallResult(outcome: InstallOutcome.success, statusCode: 0);
      await h.controller.install();
      expect(h.state, isA<UpdateUpToDate>());
      expect(h.hostApi.installCalls, equals(2));
      expect(h.prefs.getPendingUpdateJson(), isNull);
      expect(File(h.selectedApkPath).existsSync(), isFalse);
    });

    test('developer verification failure keeps reason and APK', () async {
      await h.driveToReady();
      final states = <UpdateState>[];
      final sub = h.container.listen(updateControllerProvider, (_, next) {
        states.add(next);
      });
      addTearDown(sub.close);
      h.hostApi.awaitHandler = () async => InstallResult(
        outcome: InstallOutcome.developerVerificationFailed,
        statusCode: 3,
        reasonCode: '7',
      );

      await h.controller.install();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateDeveloperVerificationFailure;
      expect(
        failure.kind,
        equals(UpdateFailureKind.developerVerificationFailed),
      );
      expect(failure.statusCode, equals(3));
      expect(failure.reasonCode, equals('7'));
      expect(
        failure.messageKey,
        equals('updater.install_blocked_verification'),
      );
      expect(states.whereType<UpdateAwaitingUserConfirmation>(), isNotEmpty);
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
      expect(File(h.selectedApkPath).existsSync(), isTrue);
    });

    test('unsafe developer verification reason is sanitized', () async {
      await h.driveToReady();
      h.hostApi.awaitHandler = () async => InstallResult(
        outcome: InstallOutcome.developerVerificationFailed,
        statusCode: 3,
        reasonCode: 'bad /secret/path',
      );

      await h.controller.install();

      final failure =
          _expectFailed(h.state).failure as UpdateDeveloperVerificationFailure;
      expect(failure.reasonCode, isNull);
      expect(failure.toString(), isNot(contains('/secret/path')));
    });

    test('cancelled outcome keeps APK and maps cancelled', () async {
      await h.driveToReady();
      h.hostApi.awaitHandler = () async =>
          InstallResult(outcome: InstallOutcome.cancelled, statusCode: 3);

      await h.controller.install();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateCancelledFailure;
      expect(failure.kind, equals(UpdateFailureKind.cancelled));
      expect(failure.statusCode, equals(3));
      expect(failure.messageKey, equals('updater.install_cancelled'));
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
      expect(File(h.selectedApkPath).existsSync(), isTrue);
    });

    test('generic install failure keeps APK and allows retry', () async {
      await h.driveToReady();
      h.hostApi.installHandler = (_) async =>
          InstallResult(outcome: InstallOutcome.failed, statusCode: 1);

      await h.controller.install();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateInstallFailure;
      expect(failure.kind, equals(UpdateFailureKind.installFailed));
      expect(failure.statusCode, equals(1));
      expect(failure.messageKey, equals('updater.install_failed'));
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
      expect(File(h.selectedApkPath).existsSync(), isTrue);

      h.hostApi.installHandler = null;
      await h.controller.install();
      expect(h.state, isA<UpdateUpToDate>());
      expect(h.hostApi.installCalls, equals(2));
    });

    test('native install exception is typed and leaks nothing', () async {
      await h.driveToReady();
      h.hostApi.installError = StateError('native /secret/path');

      await h.controller.install();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateInstallFailure;
      expect(failure.statusCode, equals(0));
      expect(failure.toString(), isNot(contains('/secret/path')));
      expect(failed.toString(), isNot(contains('/secret/path')));
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
      expect(File(h.selectedApkPath).existsSync(), isTrue);

      h.hostApi.installError = null;
      await h.controller.install();
      expect(h.state, isA<UpdateUpToDate>());
    });

    test('awaitInstallResult exception maps install failure', () async {
      await h.driveToReady();
      h.hostApi.awaitError = StateError('lost /secret/path');

      await h.controller.install();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateInstallFailure;
      expect(failure.statusCode, equals(0));
      expect(failed.toString(), isNot(contains('/secret/path')));
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
      expect(File(h.selectedApkPath).existsSync(), isTrue);
    });

    test('missing pending APK clears pending record and fails', () async {
      await h.driveToReady();
      await File(h.selectedApkPath).delete();

      await h.controller.install();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateVerifyFailure;
      expect(failure.detail, equals('pending_missing'));
      expect(h.prefs.getPendingUpdateJson(), isNull);
      expect(h.hostApi.installCalls, equals(0));
    });

    test('APK tampered after permission grant is rejected', () async {
      await h.driveToReady();
      h.hostApi.canInstall = false;
      await h.controller.install();
      expect(h.state, isA<UpdateAwaitingPermission>());

      await File(h.selectedApkPath).writeAsBytes(h.payload.sublist(0, 10));
      h.hostApi.canInstall = true;
      await h.controller.install();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateVerifyFailure;
      expect(failure.detail, equals('pending_missing'));
      expect(h.prefs.getPendingUpdateJson(), isNull);
      expect(h.hostApi.installCalls, equals(0));
    });

    test('permission probe exception is typed and retryable', () async {
      await h.driveToReady();
      h.hostApi.canInstallError = StateError('native /secret/path');

      await h.controller.install();

      final failed = _expectFailed(h.state);
      final failure = failed.failure as UpdateInstallFailure;
      expect(failure.statusCode, equals(0));
      expect(failed.toString(), isNot(contains('/secret/path')));
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
      expect(File(h.selectedApkPath).existsSync(), isTrue);

      h.hostApi.canInstallError = null;
      await h.controller.install();
      expect(h.state, isA<UpdateUpToDate>());
    });
  });

  group('single-flight and serialization', () {
    test('concurrent checks share one fetch', () async {
      final gate = Completer<void>();
      var manifestCalls = 0;
      h.transport.handler = (uri, headers) async {
        if (uri.path.endsWith('update.json')) {
          manifestCalls++;
          await gate.future;
          return fakeResponse(body: h.manifestJson);
        }
        return fakeResponse(statusCode: 404);
      };

      final first = h.controller.check(force: true);
      final second = h.controller.check(force: true);
      expect(identical(first, second), isTrue);
      await _waitUntil(() => manifestCalls == 1);
      expect(h.state, isA<UpdateChecking>());

      gate.complete();
      await Future.wait(<Future<void>>[first, second]);
      expect(manifestCalls, equals(1));
      expect(h.transport.requests, hasLength(1));
      expect(h.state, isA<UpdateAvailable>());
    });

    test('concurrent downloads share one transfer', () async {
      final gate = Completer<void>();
      var assetCalls = 0;
      h.transport.handler = (uri, headers) async {
        if (uri.path.endsWith('update.json')) {
          return fakeResponse(body: h.manifestJson);
        }
        assetCalls++;
        await gate.future;
        return fakeResponse(stream: Stream<List<int>>.value(h.payload));
      };
      await h.driveToAvailable();

      final first = h.controller.download();
      final second = h.controller.download();
      expect(identical(first, second), isTrue);
      await _waitUntil(() => assetCalls == 1);
      expect(h.state, isA<UpdateDownloading>());

      gate.complete();
      await Future.wait(<Future<void>>[first, second]);
      expect(assetCalls, equals(1));
      expect(h.state, isA<UpdateReadyToInstall>());
    });

    test('concurrent installs share one session', () async {
      await h.driveToReady();
      final firstGate = Completer<InstallResult>();
      final finalGate = Completer<InstallResult>();
      var installCalls = 0;
      var awaitCalls = 0;
      h.hostApi.installHandler = (_) {
        installCalls++;
        return firstGate.future;
      };
      h.hostApi.awaitHandler = () {
        awaitCalls++;
        return finalGate.future;
      };

      final first = h.controller.install();
      final second = h.controller.install();
      expect(identical(first, second), isTrue);
      await _waitUntil(() => installCalls == 1);
      expect(h.state, isA<UpdateInstalling>());

      firstGate.complete(
        InstallResult(
          outcome: InstallOutcome.pendingUserAction,
          statusCode: -1,
        ),
      );
      await _waitUntil(() => h.state is UpdateAwaitingUserConfirmation);
      expect(awaitCalls, equals(1));

      finalGate.complete(
        InstallResult(outcome: InstallOutcome.success, statusCode: 0),
      );
      await Future.wait(<Future<void>>[first, second]);
      expect(installCalls, equals(1));
      expect(awaitCalls, equals(1));
      expect(h.state, isA<UpdateUpToDate>());
    });

    test('cleanup waits for active download and keeps pending APK', () async {
      await h.writeStaleFiles();
      ControllableBody? body;
      h.transport.handler = (uri, headers) async {
        if (uri.path.endsWith('update.json')) {
          return fakeResponse(body: h.manifestJson);
        }
        final next = ControllableBody();
        body = next;
        return fakeResponse(stream: next.stream);
      };
      await h.driveToAvailable();
      final downloadFuture = h.controller.download();
      await _waitUntil(() => body != null);
      final streaming = body!;
      await streaming.listened.future;
      streaming.add(h.payload.sublist(0, 100));
      await _waitUntil(() => h.state is UpdateDownloading);
      expect(File('${h.selectedApkPath}.part').existsSync(), isTrue);

      var cleanupDone = false;
      final cleanupFuture = h.controller.cleanup().whenComplete(() {
        cleanupDone = true;
      });
      final queuedCheck = h.controller.check(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(cleanupDone, isFalse);
      expect(File(h.filePath('stale.apk.part')).existsSync(), isTrue);

      streaming.add(h.payload.sublist(100));
      await streaming.close();
      await downloadFuture;
      await cleanupFuture;
      await queuedCheck;

      expect(cleanupDone, isTrue);
      expect(h.state, isA<UpdateReadyToInstall>());
      expect(File(h.selectedApkPath).existsSync(), isTrue);
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
      expect(File(h.filePath('stale.apk.part')).existsSync(), isFalse);
      expect(
        File(h.filePath('brick-0.1.0-arm64-v8a.apk')).existsSync(),
        isFalse,
      );
      expect(File(h.filePath('update.json')).existsSync(), isTrue);
    });

    test('cleanup protects pending APK without reconciliation', () async {
      await h.seedReadyOnDisk();
      await h.writeStaleFiles();

      await h.controller.cleanup();

      expect(File(h.selectedApkPath).existsSync(), isTrue);
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
      expect(File(h.filePath('update.json')).existsSync(), isTrue);
      expect(File(h.filePath('stale.apk.part')).existsSync(), isFalse);
      expect(
        File(h.filePath('brick-0.1.0-arm64-v8a.apk')).existsSync(),
        isFalse,
      );
    });

    test('check while ready is a no-op and preserves ready state', () async {
      await h.driveToReady();
      final requestsBefore = h.transport.requests.length;

      await h.controller.check(force: true);

      expect(h.state, isA<UpdateReadyToInstall>());
      expect(h.transport.requests, hasLength(requestsBefore));
    });

    test('download, install, skip, and later no-op in idle state', () async {
      await h.controller.download();
      expect(h.state, isA<UpdateIdle>());
      await h.controller.install();
      expect(h.state, isA<UpdateIdle>());
      await h.controller.skip();
      expect(h.state, isA<UpdateIdle>());
      await h.controller.later();
      expect(h.controller.dismissedVersion, isNull);
      expect(h.prefs.getSkippedUpdateVersion(), isNull);
      expect(h.transport.requests, isEmpty);
    });

    test('skip while ready is a no-op and keeps pending APK', () async {
      await h.driveToReady();

      await h.controller.skip();

      expect(h.state, isA<UpdateReadyToInstall>());
      expect(h.prefs.getSkippedUpdateVersion(), isNull);
      expect(h.prefs.getPendingUpdateJson(), isNotNull);
      expect(File(h.selectedApkPath).existsSync(), isTrue);
    });
  });
}
