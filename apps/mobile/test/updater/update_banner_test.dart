// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:mobile/features/updater/presentation/widgets/update_banner.dart';
import 'package:ui_theme/ui_theme.dart';

import '../localization_test_harness.dart';
import 'update_ui_test_support.dart';

Future<void> _pumpBanner(
  WidgetTester tester,
  FakeUpdateController controller,
) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(412, 915);
  addTearDown(tester.view.reset);

  await pumpLocalizedApp(
    tester,
    localizedMaterialApp(
      home: Scaffold(
        backgroundColor: BrickTheme.dark().scaffoldBackgroundColor,
        body: const UpdateBanner(),
      ),
    ),
    assetLoader: updaterTestAssetLoader(),
    overrides: <Object>[
      updateControllerProvider.overrideWith(() => controller),
    ],
  );
}

void main() {
  setUpAll(initTestLocalization);

  testWidgets('banner is hidden for every non-actionable updater state', (
    tester,
  ) async {
    final info = testUpdateInfo();
    final states = <UpdateState>[
      const UpdateIdle(),
      const UpdateChecking(),
      const UpdateUpToDate(),
      const UpdateFailed(UpdateOfflineFailure()),
      UpdateDownloading(
        info: info,
        progress: const UpdateDownloadProgress(
          receivedBytes: 1024,
          totalBytes: 4096,
        ),
      ),
      UpdateVerifying(info: info, apkPath: '/app/updates/brick.apk'),
      UpdateAwaitingPermission(info: info, apkPath: '/app/updates/brick.apk'),
      UpdateInstalling(info: info, apkPath: '/app/updates/brick.apk'),
      UpdateAwaitingUserConfirmation(
        info: info,
        apkPath: '/app/updates/brick.apk',
      ),
    ];

    for (final state in states) {
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpBanner(tester, FakeUpdateController(state));

      expect(
        find.byKey(const ValueKey<String>('home_update_banner')),
        findsNothing,
        reason: 'Banner must be hidden for $state',
      );
    }
  });

  testWidgets(
    'banner shows for available and ready states with version and session '
    'dismissal',
    (tester) async {
      final info = testUpdateInfo();
      for (final state in <UpdateState>[
        UpdateAvailable(info: info),
        UpdateReadyToInstall(info: info, apkPath: '/app/updates/brick.apk'),
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        final fake = FakeUpdateController(state);
        await _pumpBanner(tester, fake);

        expect(
          find.byKey(const ValueKey<String>('home_update_banner')),
          findsOneWidget,
          reason: 'Banner must show for $state',
        );
        expect(
          find.text(
            state is UpdateAvailable ? 'Update available' : 'Ready to install',
          ),
          findsOneWidget,
        );
        expect(find.text('Version 0.4.3 is available'), findsOneWidget);
        expect(
          tester
              .getSize(
                find.byKey(
                  const ValueKey<String>('home_update_banner_later_button'),
                ),
              )
              .height,
          greaterThanOrEqualTo(48),
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('home_update_banner_later_button')),
        );
        await tester.pump();

        expect(fake.calls, contains('later'));
        expect(fake.dismissedVersion, equals('0.4.3'));
        expect(
          find.byKey(const ValueKey<String>('home_update_banner')),
          findsNothing,
        );

        // Re-emitting the same version keeps the banner hidden for the session.
        fake.emit(state);
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('home_update_banner')),
          findsNothing,
        );
      }
    },
  );

  testWidgets(
    'a fresh controller after restart shows the cached update again',
    (tester) async {
      final info = testUpdateInfo();
      await _pumpBanner(
        tester,
        FakeUpdateController(UpdateAvailable(info: info)),
      );

      expect(
        find.byKey(const ValueKey<String>('home_update_banner')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'banner hides when the controller already dismissed the version',
    (tester) async {
      final info = testUpdateInfo();
      final fake = FakeUpdateController(UpdateAvailable(info: info))
        ..dismissedVersion = '0.4.3';
      await _pumpBanner(tester, fake);

      expect(
        find.byKey(const ValueKey<String>('home_update_banner')),
        findsNothing,
      );

      fake
        ..dismissedVersion = '0.4.2'
        ..emit(const UpdateUpToDate());
      await tester.pump();
      fake.emit(UpdateAvailable(info: info));
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('home_update_banner')),
        findsOneWidget,
      );
    },
  );

  testWidgets('tapping the banner opens the update sheet with actions', (
    tester,
  ) async {
    final info = testUpdateInfo();
    final fake = FakeUpdateController(UpdateAvailable(info: info));
    await _pumpBanner(tester, fake);

    await tester.tap(
      find.byKey(const ValueKey<String>('home_update_banner_open')),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('updater_sheet')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('updater_download_button')),
      findsOneWidget,
    );
    expect(find.text('Version 0.4.3 is available'), findsWidgets);
    expect(fake.calls, isEmpty);
  });
}
