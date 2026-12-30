// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:app_updater_android/app_updater_android.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAppUpdaterHostApi implements AppUpdaterHostApi {
  AppVersionInfo? versionResult;
  List<String>? abisResult;
  int? freeStorageResult;
  bool? canInstallResult;
  int openSettingsCalls = 0;
  ApkVerificationResult? verifyResult;
  List<Object?>? lastVerifyArgs;
  InstallResult? installResult;
  String? lastInstallPath;
  InstallResult? awaitResult;
  int awaitCalls = 0;

  @override
  // Generated Pigeon host API exposes this exact getter name.
  // ignore: non_constant_identifier_names
  BinaryMessenger? get pigeonVar_binaryMessenger => null;

  @override
  // Generated Pigeon host API exposes this exact getter name.
  // ignore: non_constant_identifier_names
  String get pigeonVar_messageChannelSuffix => '';

  @override
  Future<AppVersionInfo> getAppVersion() async =>
      versionResult ?? AppVersionInfo(versionName: '0.4.2', versionCode: 2005);

  @override
  Future<List<String>> getSupportedAbis() async =>
      abisResult ?? <String>['arm64-v8a', 'armeabi-v7a'];

  @override
  Future<int> getFreeStorageBytes() async => freeStorageResult ?? 123456789;

  @override
  Future<bool> canRequestPackageInstalls() async => canInstallResult ?? true;

  @override
  Future<void> openInstallPermissionSettings() async {
    openSettingsCalls++;
  }

  @override
  Future<ApkVerificationResult> verifyApk(
    String path,
    String expectedSha256,
    String expectedPackage,
    String expectedVersionName,
  ) async {
    lastVerifyArgs = <Object?>[
      path,
      expectedSha256,
      expectedPackage,
      expectedVersionName,
    ];
    return verifyResult ??
        ApkVerificationResult(
          hashMatches: true,
          packageMatches: true,
          versionMatches: true,
          signerMatches: true,
          signerCheckSupported: true,
          archiveParsed: true,
        );
  }

  @override
  Future<InstallResult> installApk(String path) async {
    lastInstallPath = path;
    return installResult ??
        InstallResult(
          outcome: InstallOutcome.pendingUserAction,
          statusCode: -1,
        );
  }

  @override
  Future<InstallResult> awaitInstallResult() async {
    awaitCalls++;
    return awaitResult ??
        InstallResult(outcome: InstallOutcome.success, statusCode: 0);
  }
}

void main() {
  late FakeAppUpdaterHostApi fake;
  late AppUpdater updater;

  setUp(() {
    fake = FakeAppUpdaterHostApi();
    updater = AppUpdater(hostApi: fake);
  });

  group('AppUpdater', () {
    test('forwards getAppVersion', () async {
      fake.versionResult = AppVersionInfo(
        versionName: '0.4.2',
        versionCode: 2005,
      );
      final version = await updater.getAppVersion();
      expect(version.versionName, '0.4.2');
      expect(version.versionCode, 2005);
    });

    test('forwards getSupportedAbis', () async {
      fake.abisResult = <String>['x86_64'];
      expect(await updater.getSupportedAbis(), <String>['x86_64']);
    });

    test('forwards getFreeStorageBytes', () async {
      fake.freeStorageResult = 42;
      expect(await updater.getFreeStorageBytes(), 42);
    });

    test('forwards canRequestPackageInstalls', () async {
      fake.canInstallResult = false;
      expect(await updater.canRequestPackageInstalls(), isFalse);
    });

    test('forwards openInstallPermissionSettings', () async {
      await updater.openInstallPermissionSettings();
      expect(fake.openSettingsCalls, 1);
    });

    test('forwards all verifyApk arguments and returns the result', () async {
      fake.verifyResult = ApkVerificationResult(
        hashMatches: true,
        packageMatches: true,
        versionMatches: false,
        signerMatches: false,
        signerCheckSupported: true,
        archiveParsed: true,
        detail: 'version_mismatch',
      );
      final result = await updater.verifyApk(
        path: '/data/user/0/dev.brickvpn.mobile/files/update.apk',
        expectedSha256: 'a' * 64,
        expectedPackage: 'dev.brickvpn.mobile',
        expectedVersionName: '0.4.3',
      );
      expect(fake.lastVerifyArgs, <Object?>[
        '/data/user/0/dev.brickvpn.mobile/files/update.apk',
        'a' * 64,
        'dev.brickvpn.mobile',
        '0.4.3',
      ]);
      expect(result.archiveParsed, isTrue);
      expect(result.versionMatches, isFalse);
      expect(result.detail, 'version_mismatch');
    });

    test('forwards installApk and awaitInstallResult', () async {
      fake
        ..installResult = InstallResult(
          outcome: InstallOutcome.pendingUserAction,
          statusCode: -1,
        )
        ..awaitResult = InstallResult(
          outcome: InstallOutcome.cancelled,
          statusCode: 3,
        );
      final first = await updater.installApk(path: '/tmp/update.apk');
      expect(fake.lastInstallPath, '/tmp/update.apk');
      expect(first.outcome, InstallOutcome.pendingUserAction);
      expect(first.statusCode, -1);
      final finalResult = await updater.awaitInstallResult();
      expect(fake.awaitCalls, 1);
      expect(finalResult.outcome, InstallOutcome.cancelled);
      expect(finalResult.statusCode, 3);
    });

    test('carries developerVerificationFailed reasonCode', () async {
      fake.installResult = InstallResult(
        outcome: InstallOutcome.developerVerificationFailed,
        statusCode: 3,
        reasonCode: '7',
      );
      final result = await updater.installApk(path: '/tmp/update.apk');
      expect(result.outcome, InstallOutcome.developerVerificationFailed);
      expect(result.reasonCode, '7');
    });
  });
}
