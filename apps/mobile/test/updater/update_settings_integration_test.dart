// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/data/repositories/app_preferences_repository.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/features/settings/presentation/screens/settings_screen.dart';
import 'package:mobile/features/updater/data/services/apk_downloader.dart';
import 'package:mobile/features/updater/presentation/providers/app_version_provider.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:ui_theme/ui_theme.dart';

import '../localization_test_harness.dart';
import 'update_ui_test_support.dart';

const ValueKey<String> _tileKey = ValueKey<String>(
  'settings_check_for_updates_tile',
);
const ValueKey<String> _badgeKey = ValueKey<String>(
  'settings_check_for_updates_badge',
);

Widget _app() {
  return Builder(
    builder: (context) => MaterialApp(
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      theme: BrickTheme.light(),
      darkTheme: BrickTheme.dark(),
      themeMode: ThemeMode.dark,
      home: const SettingsScreen(),
    ),
  );
}

Future<void> _pumpSettings(
  WidgetTester tester,
  FakeUpdateController controller,
) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(412, 915);
  addTearDown(tester.view.reset);

  await pumpLocalizedApp(
    tester,
    _app(),
    assetLoader: updaterTestAssetLoader(),
    overrides: <Object>[
      appPreferencesRepositoryProvider.overrideWithValue(
        FakeAppPreferencesRepository(),
      ),
      appVersionProvider.overrideWith((ref) async => '1.2.3'),
      updateControllerProvider.overrideWith(() => controller),
    ],
  );
  await tester.ensureVisible(find.byKey(_tileKey));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initTestLocalization);

  testWidgets('Settings row renders every state and only shows the badge '
      'when an update is actionable', (tester) async {
    final info = testUpdateInfo();
    final fake = FakeUpdateController(const UpdateIdle());
    await _pumpSettings(tester, fake);

    expect(find.byKey(_tileKey), findsOneWidget);
    expect(find.text('Check for updates'), findsWidgets);

    final cases = <(UpdateState, String, bool)>[
      (const UpdateIdle(), 'Check for updates', false),
      (const UpdateChecking(), 'Checking for updates…', false),
      (const UpdateUpToDate(), 'You are up to date', false),
      (UpdateAvailable(info: info), 'Version 0.4.3 is available', true),
      (
        UpdateDownloading(
          info: info,
          progress: const UpdateDownloadProgress(
            receivedBytes: 42,
            totalBytes: 100,
          ),
        ),
        'Downloading 42%',
        false,
      ),
      (
        UpdateVerifying(info: info, apkPath: '/app/updates/brick.apk'),
        'Downloading 100%',
        false,
      ),
      (
        UpdateReadyToInstall(info: info, apkPath: '/app/updates/brick.apk'),
        'Ready to install',
        true,
      ),
      (
        UpdateAwaitingPermission(info: info, apkPath: '/app/updates/brick.apk'),
        'Permission needed',
        true,
      ),
      (
        UpdateInstalling(info: info, apkPath: '/app/updates/brick.apk'),
        'Installing…',
        false,
      ),
      (
        UpdateAwaitingUserConfirmation(
          info: info,
          apkPath: '/app/updates/brick.apk',
        ),
        'Installing…',
        false,
      ),
      (
        const UpdateFailed(UpdateOfflineFailure()),
        'You are offline. Connect to the internet and try again.',
        false,
      ),
    ];

    for (final (state, subtitle, hasBadge) in cases) {
      fake.emit(state);
      await tester.pump();

      expect(
        find.descendant(
          of: find.byKey(_tileKey),
          matching: find.text(subtitle),
        ),
        findsWidgets,
        reason: 'Subtitle missing for $state',
      );
      expect(
        find.byKey(_badgeKey),
        hasBadge ? findsOneWidget : findsNothing,
        reason: 'Badge visibility wrong for $state',
      );
    }

    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'manual check from idle forces a check, surfaces failures, and updates '
    'the row on success',
    (tester) async {
      final info = testUpdateInfo();
      final fake = FakeUpdateController(const UpdateIdle());
      fake.onCheck = () async {
        fake.emit(const UpdateFailed(UpdateOfflineFailure()));
      };
      await _pumpSettings(tester, fake);

      await tester.tap(find.byKey(_tileKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(fake.calls, equals(<String>['check:force']));
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(
            'You are offline. Connect to the internet and try again.',
          ),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      fake.onCheck = () async {
        fake.emit(UpdateAvailable(info: info));
      };
      await tester.tap(find.byKey(_tileKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(fake.calls, equals(<String>['check:force', 'check:force']));
      expect(find.byKey(_badgeKey), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('tapping an actionable state opens the sheet without checking', (
    tester,
  ) async {
    final info = testUpdateInfo();
    final fake = FakeUpdateController(UpdateAvailable(info: info));
    await _pumpSettings(tester, fake);

    await tester.tap(find.byKey(_tileKey));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('updater_sheet')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('updater_download_button')),
      findsOneWidget,
    );
    expect(fake.calls, isEmpty);

    await tester.tap(
      find.byKey(const ValueKey<String>('updater_sheet_close_button')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('updater_sheet')), findsNothing);
  });

  testWidgets('failed check re-checks while failed download opens the sheet', (
    tester,
  ) async {
    final checkFailure = FakeUpdateController(
      const UpdateFailed(
        UpdateCheckFailure(reason: UpdateCheckFailureReason.network),
      ),
    );
    checkFailure.onCheck = () async =>
        checkFailure.emit(const UpdateUpToDate());
    await _pumpSettings(tester, checkFailure);

    await tester.tap(find.byKey(_tileKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(checkFailure.calls, equals(<String>['check:force']));
    expect(find.byKey(const ValueKey<String>('updater_sheet')), findsNothing);
    expect(find.text('You are up to date'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    final downloadFailure = FakeUpdateController(
      const UpdateFailed(
        UpdateDownloadFailure(ApkDownloadFailureReason.ioFailure),
      ),
    );
    await _pumpSettings(tester, downloadFailure);

    await tester.tap(find.byKey(_tileKey));
    await tester.pumpAndSettle();

    expect(downloadFailure.calls, isEmpty);
    expect(find.byKey(const ValueKey<String>('updater_sheet')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('updater_retry_button')),
      findsOneWidget,
    );
  });

  testWidgets('Settings row exposes no raw updater keys', (tester) async {
    final fake = FakeUpdateController(const UpdateIdle());
    await _pumpSettings(tester, fake);

    for (final text in tester.widgetList<Text>(find.byType(Text))) {
      final data = text.data;
      if (data != null) {
        expect(
          data.startsWith('updater.'),
          isFalse,
          reason: 'Raw updater key leaked: $data',
        );
      }
    }
    expect(tester.takeException(), isNull);
  });
}
