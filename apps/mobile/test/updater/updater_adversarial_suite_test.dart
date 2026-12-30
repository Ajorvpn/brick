// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:app_updater_android/app_updater_android.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/data/services/apk_downloader.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';

import 'fake_updater_transport.dart';
import 'update_controller_test_support.dart';
import 'updater_test_fixtures.dart';

Map<String, Object?> _assets({
  String? arm64Sha256,
  int? arm64Size,
  String? arm64Url,
}) {
  return <String, Object?>{
    'arm64-v8a': testAssetJson(
      assetKey: 'arm64-v8a',
      sha256: arm64Sha256,
      size: arm64Size,
      url: arm64Url,
    ),
    'armeabi-v7a': testAssetJson(assetKey: 'armeabi-v7a'),
    'x86_64': testAssetJson(assetKey: 'x86_64'),
    'universal': testAssetJson(assetKey: 'universal'),
  };
}

ApkVerificationResult _verification({
  bool archiveParsed = true,
  bool hashMatches = true,
  bool packageMatches = true,
  bool versionMatches = true,
  bool signerMatches = true,
  bool signerCheckSupported = true,
}) {
  return ApkVerificationResult(
    hashMatches: hashMatches,
    packageMatches: packageMatches,
    versionMatches: versionMatches,
    signerMatches: signerMatches,
    signerCheckSupported: signerCheckSupported,
    archiveParsed: archiveParsed,
  );
}

void main() {
  test(
    'tampered manifests are rejected before any download or install',
    () async {
      final cases = <({String name, String json})>[
        (name: 'bad schema', json: testManifestString(schema: 2)),
        (name: 'bad channel', json: testManifestString(channel: 'beta')),
        (
          name: 'bad hash',
          json: testManifestString(
            assets: _assets(arm64Sha256: 'not-a-valid-sha256'),
          ),
        ),
        (
          name: 'bad size',
          json: testManifestString(assets: _assets(arm64Size: 0)),
        ),
      ];

      for (final entry in cases) {
        final h = await createUpdateTestHarness();
        addTearDown(h.dispose);
        h.transport.handler = (uri, headers) async =>
            fakeResponse(body: entry.json);

        await h.controller.check(force: true);

        final failed = h.state as UpdateFailed;
        final failure = failed.failure as UpdateCheckFailure;
        expect(
          failure.reason,
          equals(UpdateCheckFailureReason.invalidManifest),
          reason: 'Tampered manifest "${entry.name}" must fail validation',
        );
        expect(h.hostApi.verifyCalls, equals(0));
        expect(h.hostApi.installCalls, equals(0));
        expect(h.prefs.getPendingUpdateJson(), isNull);
        expect(
          h.transport.requests.every(
            (request) => !request.path.endsWith('.apk'),
          ),
          isTrue,
          reason: 'No APK may be fetched for "${entry.name}"',
        );
        await h.controller.download();
        await h.controller.install();
        expect(h.hostApi.installCalls, equals(0));
      }
    },
  );

  test(
    'malicious asset URLs are rejected before any download or install',
    () async {
      const base =
          'https://github.com/Ajorvpn/brick/releases/download/'
          'v0.4.3/app-arm64-v8a-release.apk';
      final cases = <({String name, String url})>[
        (name: 'http scheme', url: base.replaceFirst('https://', 'http://')),
        (
          name: 'other host',
          url:
              'https://evil.example/Ajorvpn/brick/releases/download/v0.4.3/'
              'app-arm64-v8a-release.apk',
        ),
        (
          name: 'path traversal',
          url:
              'https://github.com/Ajorvpn/brick/releases/download/'
              'v0.4.3/../../evil.apk',
        ),
        (
          name: 'encoded traversal',
          url:
              'https://github.com/Ajorvpn/brick/releases/download/'
              'v0.4.3/%2e%2e/evil.apk',
        ),
        (name: 'query string', url: '$base?token=secret'),
        (name: 'fragment', url: '$base#fragment'),
        (
          name: 'userinfo',
          url: base.replaceFirst('https://', 'https://user:pass@'),
        ),
      ];

      for (final entry in cases) {
        final h = await createUpdateTestHarness();
        addTearDown(h.dispose);
        h.transport.handler = (uri, headers) async => fakeResponse(
          body: testManifestString(assets: _assets(arm64Url: entry.url)),
        );

        await h.controller.check(force: true);

        final failed = h.state as UpdateFailed;
        final failure = failed.failure as UpdateCheckFailure;
        expect(
          failure.reason,
          equals(UpdateCheckFailureReason.invalidManifest),
          reason: 'Malicious URL "${entry.name}" must be rejected',
        );
        expect(h.hostApi.verifyCalls, equals(0));
        expect(h.hostApi.installCalls, equals(0));
        expect(h.prefs.getPendingUpdateJson(), isNull);
        expect(
          h.transport.requests.every(
            (request) => !request.path.endsWith('.apk'),
          ),
          isTrue,
          reason: 'No APK may be fetched for "${entry.name}"',
        );
        await h.controller.download();
        await h.controller.install();
        expect(h.hostApi.installCalls, equals(0));
      }
    },
  );

  test(
    'wrong signer, package, version, or hash APKs never reach install',
    () async {
      final cases =
          <({String name, ApkVerificationResult result, String detail})>[
            (
              name: 'wrong signer',
              result: _verification(signerMatches: false),
              detail: 'signer_mismatch',
            ),
            (
              name: 'wrong package',
              result: _verification(packageMatches: false),
              detail: 'package_mismatch',
            ),
            (
              name: 'wrong version',
              result: _verification(versionMatches: false),
              detail: 'version_mismatch',
            ),
            (
              name: 'hash mismatch',
              result: _verification(hashMatches: false),
              detail: 'hash_mismatch',
            ),
            (
              name: 'corrupt archive',
              result: _verification(archiveParsed: false),
              detail: 'parse_failed',
            ),
          ];

      for (final entry in cases) {
        final h = await createUpdateTestHarness();
        addTearDown(h.dispose);
        await h.driveToAvailable();
        h.hostApi.verifyHandler = (_, _, _, _) => entry.result;

        await h.controller.download();

        final failed = h.state as UpdateFailed;
        final failure = failed.failure as UpdateVerifyFailure;
        expect(
          failure.detail,
          equals(entry.detail),
          reason: 'Verification failure for "${entry.name}"',
        );
        expect(h.hostApi.verifyCalls, equals(1));
        expect(h.hostApi.installCalls, equals(0));
        expect(File(h.selectedApkPath).existsSync(), isFalse);
        expect(File('${h.selectedApkPath}.part').existsSync(), isFalse);
        expect(h.prefs.getPendingUpdateJson(), isNull);

        await h.controller.install();
        expect(h.hostApi.installCalls, equals(0));
      }
    },
  );

  test(
    'hash-mismatched download is deleted and never reaches install',
    () async {
      final h = await createUpdateTestHarness();
      addTearDown(h.dispose);
      await h.driveToAvailable();
      final tampered = Uint8List.fromList(h.payload);
      tampered[0] ^= 0xff;
      h.transport.handler = (uri, headers) async {
        if (uri.path.endsWith('update.json')) {
          return fakeResponse(body: h.manifestJson);
        }
        if (uri.path.endsWith('.apk')) {
          return fakeResponse(stream: Stream<List<int>>.value(tampered));
        }
        return fakeResponse(statusCode: 404);
      };

      await h.controller.download();

      final failed = h.state as UpdateFailed;
      final failure = failed.failure as UpdateDownloadFailure;
      expect(failure.reason, equals(ApkDownloadFailureReason.hashMismatch));
      expect(h.hostApi.verifyCalls, equals(0));
      expect(h.hostApi.installCalls, equals(0));
      expect(File(h.selectedApkPath).existsSync(), isFalse);
      expect(File('${h.selectedApkPath}.part').existsSync(), isFalse);
      expect(h.prefs.getPendingUpdateJson(), isNull);

      await h.controller.install();
      expect(h.hostApi.installCalls, equals(0));
    },
  );

  test('same-version, older-version, and non-newer versionCode manifests are '
      'up to date and never reach install', () async {
    final cases = <({String name, String version, int build})>[
      (name: 'same version', version: '0.4.2', build: 6),
      (name: 'older version', version: '0.4.1', build: 7),
      (
        name: 'newer version with non-newer versionCode',
        version: '0.4.3',
        build: 5,
      ),
    ];

    for (final entry in cases) {
      final h = await createUpdateTestHarness();
      addTearDown(h.dispose);
      h.transport.handler = (uri, headers) async => fakeResponse(
        body: manifestJsonFor(
          sha256: h.payloadSha,
          size: h.payload.length,
          version: entry.version,
          build: entry.build,
        ),
      );

      await h.controller.check(force: true);

      expect(
        h.state,
        isA<UpdateUpToDate>(),
        reason:
            'Downgrade/same-version case "${entry.name}" must not offer an update',
      );
      expect(h.hostApi.verifyCalls, equals(0));
      expect(h.hostApi.installCalls, equals(0));
      expect(h.prefs.getPendingUpdateJson(), isNull);
      expect(
        h.transport.requests.every((request) => !request.path.endsWith('.apk')),
        isTrue,
        reason: 'No APK may be fetched for "${entry.name}"',
      );

      await h.controller.download();
      await h.controller.install();
      expect(h.hostApi.installCalls, equals(0));
    }
  });
}
