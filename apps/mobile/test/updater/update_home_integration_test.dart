// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/network/network_status_provider.dart';
import 'package:mobile/core/providers/server_profile_repository_provider.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';
import 'package:mobile/features/connection/presentation/providers/auto_reconnect_provider.dart';
import 'package:mobile/features/connection/presentation/providers/kill_switch_provider.dart';
import 'package:mobile/features/connection/presentation/screens/home_screen.dart';
import 'package:mobile/features/servers/presentation/screens/servers_screen.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:ui_theme/ui_theme.dart';

import '../localization_test_harness.dart';
import 'update_ui_test_support.dart';

class _StubKillSwitchNotifier extends KillSwitchNotifier {
  @override
  KillSwitchState build() => const KillSwitchInactive();
}

class _StubAutoReconnectNotifier extends AutoReconnectNotifier {
  @override
  AutoReconnectState build() => const AutoReconnectIdle();
}

GoRouter _buildRouter() {
  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (context, state) => const HomeScreen()),
      GoRoute(
        path: '/servers',
        builder: (context, state) => const ServersScreen(),
      ),
    ],
  );
}

Widget _app() {
  return Builder(
    builder: (context) => MaterialApp.router(
      routerConfig: _buildRouter(),
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      theme: BrickTheme.light(),
      darkTheme: BrickTheme.dark(),
      themeMode: ThemeMode.dark,
    ),
  );
}

Future<void> _pumpHome(
  WidgetTester tester,
  FakeUpdateController controller,
) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(412, 915);
  addTearDown(tester.view.reset);

  final engine = FakeVpnEngine();
  addTearDown(engine.dispose);
  final connectivity = FakeConnectivitySource();
  addTearDown(connectivity.dispose);

  await pumpLocalizedApp(
    tester,
    _app(),
    assetLoader: updaterTestAssetLoader(),
    overrides: <Object>[
      vpnEngineProvider.overrideWithValue(engine),
      serverProfileRepositoryProvider.overrideWith(
        (ref) async =>
            FakeServerProfileRepository(FakeServerProfileDataSource()),
      ),
      connectivitySourceProvider.overrideWithValue(connectivity),
      killSwitchProvider.overrideWith(_StubKillSwitchNotifier.new),
      autoReconnectProvider.overrideWith(_StubAutoReconnectNotifier.new),
      updateControllerProvider.overrideWith(() => controller),
    ],
  );
}

void main() {
  setUpAll(initTestLocalization);

  testWidgets('Home hides the update banner while idle', (tester) async {
    await _pumpHome(tester, FakeUpdateController(const UpdateIdle()));

    expect(
      find.byKey(const ValueKey<String>('home_update_banner')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('home_empty_server_card')),
      findsOneWidget,
    );
  });

  testWidgets(
    'Home shows the available banner, opens the sheet, and Later dismisses it',
    (tester) async {
      final info = testUpdateInfo();
      final fake = FakeUpdateController(UpdateAvailable(info: info));
      await _pumpHome(tester, fake);

      expect(
        find.byKey(const ValueKey<String>('home_update_banner')),
        findsOneWidget,
      );
      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('Version 0.4.3 is available'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('home_update_banner_open')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('updater_sheet')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('updater_download_button')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('updater_sheet_close_button')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('updater_sheet')), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey<String>('home_update_banner_later_button')),
      );
      await tester.pump();

      expect(fake.calls, equals(<String>['later']));
      expect(fake.dismissedVersion, equals('0.4.3'));
      expect(
        find.byKey(const ValueKey<String>('home_update_banner')),
        findsNothing,
      );
    },
  );

  testWidgets('Home shows the reconciled ready banner and install action', (
    tester,
  ) async {
    final info = testUpdateInfo();
    final fake = FakeUpdateController(
      UpdateReadyToInstall(
        info: info,
        apkPath: '/app/updates/brick-0.4.3-arm64-v8a.apk',
      ),
    );
    await _pumpHome(tester, fake);

    expect(
      find.byKey(const ValueKey<String>('home_update_banner')),
      findsOneWidget,
    );
    expect(find.text('Ready to install'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('home_update_banner_open')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('updater_install_button')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('updater_install_button')),
    );
    await tester.pump();
    expect(fake.calls, equals(<String>['install']));
  });
}
