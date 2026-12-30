// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/presentation/utils/error_mapper.dart';
import 'package:mobile/features/updater/data/services/apk_downloader.dart';
import 'package:mobile/features/updater/domain/asset_selection.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';

import '../localization_test_harness.dart';

void main() {
  setUpAll(initTestLocalization);

  group('UpdateDownloadProgress', () {
    test('computes clamped fraction and percent', () {
      expect(
        const UpdateDownloadProgress(receivedBytes: 0, totalBytes: 100).percent,
        equals(0),
      );
      const half = UpdateDownloadProgress(receivedBytes: 50, totalBytes: 100);
      expect(half.fraction, equals(0.5));
      expect(half.percent, equals(50));
      const full = UpdateDownloadProgress(receivedBytes: 200, totalBytes: 100);
      expect(full.fraction, equals(1));
      expect(full.percent, equals(100));
      const negative = UpdateDownloadProgress(
        receivedBytes: -10,
        totalBytes: 100,
      );
      expect(negative.fraction, equals(0));
      expect(negative.percent, equals(0));
      const zeroTotal = UpdateDownloadProgress(
        receivedBytes: 10,
        totalBytes: 0,
      );
      expect(zeroTotal.fraction, equals(0));
      expect(zeroTotal.percent, equals(0));
      expect(
        half,
        equals(
          const UpdateDownloadProgress(receivedBytes: 50, totalBytes: 100),
        ),
      );
    });
  });

  group('UpdateFailure', () {
    test('covers every kind with a stable message key', () {
      final failures = <UpdateFailure>[
        const UpdateOfflineFailure(),
        const UpdateCheckFailure(
          reason: UpdateCheckFailureReason.timeout,
          statusCode: 504,
        ),
        const UpdateDownloadFailure(
          ApkDownloadFailureReason.hashMismatch,
          statusCode: 200,
        ),
        const UpdateVerifyFailure(detail: 'signer_mismatch'),
        const UpdateStorageFailure(UpdateStorageStage.check),
        const UpdateStorageFailure(UpdateStorageStage.download),
        const UpdateStorageFailure(UpdateStorageStage.install),
        const UpdateUnsupportedDeviceFailure(
          reason: UpdateAssetSelectionFailureReason.unsupportedDevice,
        ),
        const UpdateInstallFailure(statusCode: 1),
        const UpdateBlockedFailure(statusCode: -2),
        const UpdateDeveloperVerificationFailure(
          statusCode: 3,
          reasonCode: '7',
        ),
        const UpdateCancelledFailure(statusCode: 3),
      ];
      final expectedKeys = <String>[
        'updater.offline',
        'updater.check_failed',
        'updater.download_failed',
        'updater.verify_failed',
        'updater.check_failed',
        'updater.download_failed',
        'updater.install_failed',
        'updater.unsupported_device',
        'updater.install_failed',
        'updater.install_blocked',
        'updater.install_blocked_verification',
        'updater.install_cancelled',
      ];
      final expectedKinds = <UpdateFailureKind>[
        UpdateFailureKind.offline,
        UpdateFailureKind.checkFailed,
        UpdateFailureKind.downloadFailed,
        UpdateFailureKind.verifyFailed,
        UpdateFailureKind.storageFailed,
        UpdateFailureKind.storageFailed,
        UpdateFailureKind.storageFailed,
        UpdateFailureKind.unsupportedDevice,
        UpdateFailureKind.installFailed,
        UpdateFailureKind.blocked,
        UpdateFailureKind.developerVerificationFailed,
        UpdateFailureKind.cancelled,
      ];

      for (var i = 0; i < failures.length; i++) {
        final failure = failures[i];
        expect(failure, isA<HasUserMessage>());
        expect(failure.kind, equals(expectedKinds[i]));
        expect(failure.messageKey, equals(expectedKeys[i]));
        expect(failure.toString(), isNot(contains('/secret/path')));
      }
    });

    test('value equality compares typed fields only', () {
      expect(
        const UpdateOfflineFailure(),
        equals(const UpdateOfflineFailure()),
      );
      expect(
        const UpdateCheckFailure(
          reason: UpdateCheckFailureReason.network,
          statusCode: 500,
        ),
        equals(
          const UpdateCheckFailure(
            reason: UpdateCheckFailureReason.network,
            statusCode: 500,
          ),
        ),
      );
      expect(
        const UpdateDownloadFailure(ApkDownloadFailureReason.httpStatus),
        isNot(
          equals(
            const UpdateDownloadFailure(
              ApkDownloadFailureReason.httpStatus,
              statusCode: 500,
            ),
          ),
        ),
      );
      expect(
        const UpdateDeveloperVerificationFailure(
          statusCode: 3,
          reasonCode: '7',
        ),
        equals(
          const UpdateDeveloperVerificationFailure(
            statusCode: 3,
            reasonCode: '7',
          ),
        ),
      );
      expect(
        const UpdateCancelledFailure(statusCode: 3),
        equals(const UpdateCancelledFailure(statusCode: 3)),
      );
      expect(
        const UpdateStorageFailure(UpdateStorageStage.install),
        isNot(equals(const UpdateStorageFailure(UpdateStorageStage.check))),
      );
    });

    testWidgets('ErrorMapper delegates to HasUserMessage', (tester) async {
      await pumpLocalizedApp(tester, localizedMaterialApp());
      final failures = <UpdateFailure>[
        const UpdateOfflineFailure(),
        const UpdateCheckFailure(reason: UpdateCheckFailureReason.network),
        const UpdateDownloadFailure(ApkDownloadFailureReason.networkFailure),
        const UpdateVerifyFailure(detail: 'hash_mismatch'),
        const UpdateStorageFailure(UpdateStorageStage.download),
        const UpdateUnsupportedDeviceFailure(),
        const UpdateInstallFailure(statusCode: 1),
        const UpdateBlockedFailure(statusCode: -2),
        const UpdateDeveloperVerificationFailure(statusCode: 3),
        const UpdateCancelledFailure(statusCode: 3),
      ];

      for (final failure in failures) {
        final message = ErrorMapper.mapToUserMessage(failure);
        expect(message, isNotEmpty);
        expect(message, equals(failure.toUserMessage()));
      }
    });
  });

  group('UpdateState', () {
    test('failed state exposes the typed failure', () {
      const failure = UpdateOfflineFailure();
      const state = UpdateFailed(failure);
      expect(state.failure, equals(failure));
      expect(state, equals(const UpdateFailed(UpdateOfflineFailure())));
      expect(state.toString(), equals('UpdateFailed(offline)'));
    });
  });
}
