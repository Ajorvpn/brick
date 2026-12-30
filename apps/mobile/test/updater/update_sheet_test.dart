// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core_domain/core_domain.dart' show Connected, Disconnected;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/updater/data/services/apk_downloader.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:mobile/features/updater/presentation/widgets/update_presentation.dart';
import 'package:mobile/features/updater/presentation/widgets/update_sheet.dart';

import '../localization_test_harness.dart';
import 'update_ui_test_support.dart';

class _SheetHost extends StatelessWidget {
  const _SheetHost();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            key: const ValueKey<String>('open_sheet_button'),
            onPressed: () => showUpdateSheet(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
  }
}

Future<void> _openSheet(
  WidgetTester tester,
  FakeUpdateController controller, {
  bool connected = false,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(412, 915);
  addTearDown(tester.view.reset);

  final connection = connected ? const Connected() : const Disconnected();
  await pumpLocalizedApp(
    tester,
    localizedMaterialApp(home: const _SheetHost()),
    assetLoader: updaterTestAssetLoader(),
    overrides: <Object>[
      updateControllerProvider.overrideWith(() => controller),
      connectionStateProvider.overrideWith((ref) => Stream.value(connection)),
      initialConnectionStateProvider.overrideWithValue(connection),
    ],
  );
  await tester.tap(find.byKey(const ValueKey<String>('open_sheet_button')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  setUpAll(initTestLocalization);

  testWidgets('idle, checking, and up-to-date states render and act', (
    tester,
  ) async {
    final fake = FakeUpdateController(const UpdateIdle());
    await _openSheet(tester, fake);

    expect(find.byKey(const ValueKey<String>('updater_sheet')), findsOneWidget);
    expect(find.text('Check for updates'), findsWidgets);
    final checkButton = find.byKey(
      const ValueKey<String>('updater_check_button'),
    );
    expect(checkButton, findsOneWidget);

    fake.onCheck = () async => fake.emit(const UpdateChecking());
    await tester.tap(checkButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(fake.calls, equals(<String>['check:force']));
    expect(
      find.byKey(const ValueKey<String>('updater_checking_progress')),
      findsOneWidget,
    );
    expect(find.text('Checking for updates…'), findsOneWidget);

    fake.emit(const UpdateUpToDate());
    await tester.pump();
    expect(find.text('You are up to date'), findsOneWidget);
    expect(checkButton, findsNothing);
    await _unmount(tester);
  });

  testWidgets('available sheet shows version, notes, size, and actions', (
    tester,
  ) async {
    final info = testUpdateInfo();
    final fake = FakeUpdateController(UpdateAvailable(info: info));
    await _openSheet(tester, fake);

    expect(find.text('Version 0.4.3 is available'), findsOneWidget);
    expect(find.text('Release notes'), findsOneWidget);
    expect(find.text('- Faster startup\n- Bug fixes'), findsOneWidget);
    expect(find.text('Size: 78.2 MB'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('updater_sheet_notes')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('updater_download_button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('updater_later_button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('updater_skip_button')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('updater_download_button')),
    );
    await tester.pump();
    expect(fake.calls, equals(<String>['download']));

    await tester.tap(find.byKey(const ValueKey<String>('updater_skip_button')));
    await tester.pumpAndSettle();
    expect(fake.calls, equals(<String>['download', 'skip']));
    expect(find.byKey(const ValueKey<String>('updater_sheet')), findsNothing);
  });

  testWidgets('later dismisses the available sheet and records dismissal', (
    tester,
  ) async {
    final info = testUpdateInfo();
    final fake = FakeUpdateController(UpdateAvailable(info: info));
    await _openSheet(tester, fake);

    await tester.tap(
      find.byKey(const ValueKey<String>('updater_later_button')),
    );
    await tester.pumpAndSettle();

    expect(fake.calls, equals(<String>['later']));
    expect(fake.dismissedVersion, equals('0.4.3'));
    expect(find.byKey(const ValueKey<String>('updater_sheet')), findsNothing);
  });

  testWidgets('downloading shows progress, cancel, and VPN hint only offline', (
    tester,
  ) async {
    final info = testUpdateInfo();
    final downloading = UpdateDownloading(
      info: info,
      progress: const UpdateDownloadProgress(
        receivedBytes: 41 * 1024 * 1024,
        totalBytes: 82 * 1024 * 1024,
      ),
    );

    final offlineFake = FakeUpdateController(downloading);
    await _openSheet(tester, offlineFake);
    expect(
      find.byKey(const ValueKey<String>('updater_download_progress')),
      findsOneWidget,
    );
    expect(find.text('Downloading 50%'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('updater_vpn_hint')),
      findsOneWidget,
    );
    expect(
      find.text('For a more reliable download, turn on the VPN.'),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('updater_cancel_button')),
    );
    await tester.pump();
    expect(offlineFake.calls, equals(<String>['cancelDownload']));

    await tester.pumpWidget(const SizedBox.shrink());
    final onlineFake = FakeUpdateController(downloading);
    await _openSheet(tester, onlineFake, connected: true);
    expect(
      find.byKey(const ValueKey<String>('updater_vpn_hint')),
      findsNothing,
    );
    await _unmount(tester);
  });

  testWidgets('verifying shows progress and VPN hint only offline', (
    tester,
  ) async {
    final info = testUpdateInfo();
    final verifying = UpdateVerifying(
      info: info,
      apkPath: '/app/updates/brick-0.4.3-arm64-v8a.apk',
    );

    await _openSheet(tester, FakeUpdateController(verifying));
    expect(
      find.byKey(const ValueKey<String>('updater_verify_progress')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('updater_vpn_hint')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await _openSheet(tester, FakeUpdateController(verifying), connected: true);
    expect(
      find.byKey(const ValueKey<String>('updater_vpn_hint')),
      findsNothing,
    );
    await _unmount(tester);
  });

  testWidgets('ready sheet installs and later dismisses', (tester) async {
    final info = testUpdateInfo();
    final ready = UpdateReadyToInstall(
      info: info,
      apkPath: '/app/updates/brick-0.4.3-arm64-v8a.apk',
    );
    final fake = FakeUpdateController(ready);
    await _openSheet(tester, fake);

    expect(find.text('Ready to install'), findsWidgets);
    expect(
      find.byKey(const ValueKey<String>('updater_install_button')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('updater_install_button')),
    );
    await tester.pump();
    expect(fake.calls, equals(<String>['install']));

    await tester.tap(
      find.byKey(const ValueKey<String>('updater_later_button')),
    );
    await tester.pumpAndSettle();
    expect(fake.calls, equals(<String>['install', 'later']));
    expect(fake.dismissedVersion, equals('0.4.3'));
    expect(find.byKey(const ValueKey<String>('updater_sheet')), findsNothing);
  });

  testWidgets(
    'awaiting permission opens settings, re-checks only on resume, and keeps '
    'the sheet',
    (tester) async {
      final info = testUpdateInfo();
      final awaiting = UpdateAwaitingPermission(
        info: info,
        apkPath: '/app/updates/brick-0.4.3-arm64-v8a.apk',
      );
      final fake = FakeUpdateController(awaiting);
      await _openSheet(tester, fake);

      expect(
        find.byKey(const ValueKey<String>('updater_permission_body')),
        findsOneWidget,
      );
      expect(find.text('Permission needed'), findsWidgets);
      await tester.tap(
        find.byKey(const ValueKey<String>('updater_open_settings_button')),
      );
      await tester.pump();
      expect(fake.calls, equals(<String>['openInstallPermissionSettings']));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(fake.calls, equals(<String>['openInstallPermissionSettings']));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(
        fake.calls,
        equals(<String>[
          'openInstallPermissionSettings',
          'install:noOpenSettings',
        ]),
      );
      expect(
        find.byKey(const ValueKey<String>('updater_sheet')),
        findsOneWidget,
      );
    },
  );

  testWidgets('resume does not install from non-permission states', (
    tester,
  ) async {
    final info = testUpdateInfo();
    final fake = FakeUpdateController(UpdateAvailable(info: info));
    await _openSheet(tester, fake);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(fake.calls, isEmpty);
  });

  testWidgets(
    'installing and awaiting confirmation show non-blocking progress',
    (tester) async {
      final info = testUpdateInfo();
      for (final state in <UpdateState>[
        UpdateInstalling(
          info: info,
          apkPath: '/app/updates/brick-0.4.3-arm64-v8a.apk',
        ),
        UpdateAwaitingUserConfirmation(
          info: info,
          apkPath: '/app/updates/brick-0.4.3-arm64-v8a.apk',
        ),
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await _openSheet(tester, FakeUpdateController(state));

        expect(
          find.byKey(const ValueKey<String>('updater_installing_progress')),
          findsOneWidget,
        );
        expect(find.text('Installing…'), findsWidgets);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('updater_installing_text')),
              )
              .data,
          'Installing…',
        );
        expect(
          find.byKey(const ValueKey<String>('updater_install_button')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('updater_sheet_close_button')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('updater_sheet_close_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const ValueKey<String>('updater_sheet')),
          findsNothing,
        );
      }
      await _unmount(tester);
    },
  );

  testWidgets('failed states map to localized messages and retry actions', (
    tester,
  ) async {
    const offlineMessage =
        'You are offline. Connect to the internet and try again.';
    const checkFailedMessage =
        'Could not check for updates. Check your connection and try again.';
    const downloadFailedMessage =
        'The download failed. Check your connection and try again.';
    const verifyFailedMessage =
        'The downloaded file could not be verified. Please try again.';
    const installFailedMessage = 'The installation failed. Please try again.';
    const blockedMessage =
        'Installation was blocked by device policy or Play Protect.';
    const verificationBlockedMessage =
        'Android developer verification blocked this install. Outside Iran, '
        'you may need the advanced Android install flow or ADB to update.';
    const cancelledMessage = 'Installation was cancelled. You can try again.';
    const unsupportedMessage =
        'This update is not compatible with your device.';

    final cases = <(UpdateFailure, String, String)>[
      (const UpdateOfflineFailure(), offlineMessage, 'check:force'),
      (
        const UpdateCheckFailure(reason: UpdateCheckFailureReason.network),
        checkFailedMessage,
        'check:force',
      ),
      (
        const UpdateUnsupportedDeviceFailure(),
        unsupportedMessage,
        'check:force',
      ),
      (
        const UpdateStorageFailure(UpdateStorageStage.check),
        checkFailedMessage,
        'check:force',
      ),
      (
        const UpdateDownloadFailure(ApkDownloadFailureReason.ioFailure),
        downloadFailedMessage,
        'download',
      ),
      (
        const UpdateVerifyFailure(detail: 'hash_mismatch'),
        verifyFailedMessage,
        'download',
      ),
      (
        const UpdateStorageFailure(UpdateStorageStage.download),
        downloadFailedMessage,
        'download',
      ),
      (
        const UpdateInstallFailure(statusCode: 1),
        installFailedMessage,
        'install',
      ),
      (const UpdateBlockedFailure(statusCode: -2), blockedMessage, 'install'),
      (
        const UpdateDeveloperVerificationFailure(statusCode: 3),
        verificationBlockedMessage,
        'install',
      ),
      (
        const UpdateCancelledFailure(statusCode: 3),
        cancelledMessage,
        'install',
      ),
      (
        const UpdateStorageFailure(UpdateStorageStage.install),
        installFailedMessage,
        'install',
      ),
    ];

    for (final (failure, expectedMessage, expectedAction) in cases) {
      await tester.pumpWidget(const SizedBox.shrink());
      final fake = FakeUpdateController(UpdateFailed(failure));
      await _openSheet(tester, fake);

      expect(
        find.byKey(const ValueKey<String>('updater_error_box')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('updater_error_message')),
            )
            .data,
        expectedMessage,
        reason: 'Wrong message for ${failure.kind.name}',
      );
      if (failure is UpdateBlockedFailure) {
        expect(
          find.byKey(const ValueKey<String>('updater_error_hint')),
          findsOneWidget,
        );
        expect(
          find.text(
            'If Advanced Protection is on, it may block installing updates '
            'from outside the Play Store.',
          ),
          findsOneWidget,
        );
      } else {
        expect(
          find.byKey(const ValueKey<String>('updater_error_hint')),
          findsNothing,
        );
      }

      await tester.tap(
        find.byKey(const ValueKey<String>('updater_retry_button')),
      );
      await tester.pump();
      expect(
        fake.calls,
        equals(<String>[expectedAction]),
        reason: 'Wrong retry action for ${failure.kind.name}',
      );
    }
  });

  testWidgets('close button dismisses the sheet', (tester) async {
    final info = testUpdateInfo();
    await _openSheet(tester, FakeUpdateController(UpdateAvailable(info: info)));

    await tester.tap(
      find.byKey(const ValueKey<String>('updater_sheet_close_button')),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('updater_sheet')), findsNothing);
  });

  test('formatApkSize formats bytes, KiB, and MiB', () {
    expect(formatApkSize(0), '0 B');
    expect(formatApkSize(-5), '0 B');
    expect(formatApkSize(999), '999 B');
    expect(formatApkSize(1536), '1.5 KB');
    expect(formatApkSize(82000000), '78.2 MB');
  });
}
