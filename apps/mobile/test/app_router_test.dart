// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/router/app_router.dart';
import 'package:mobile/features/connection/presentation/screens/home_screen.dart';
import 'package:mobile/features/logs/presentation/screens/logs_screen.dart';
import 'package:mobile/features/servers/presentation/screens/servers_screen.dart';
import 'package:mobile/features/settings/presentation/screens/settings_screen.dart';
import 'package:mobile/main.dart';

import 'localization_test_harness.dart';

void main() {
  setUpAll(initTestLocalization);
  group('appRouterProvider navigation', () {
    testWidgets('default initial location renders HomeScreen', (tester) async {
      await pumpLocalizedApp(
        tester,
        const MyApp(),
        overrides: repositoryOverride(),
      );

      expect(find.byType(HomeScreen), findsOneWidget);
      // HomeScreen renders the preview hero heading instead of an AppBar,
      // plus the guided empty-state message.
      expect(find.text('Connect to'), findsOneWidget);
      expect(find.text('Network'), findsOneWidget);
      expect(find.text('No saved servers yet'), findsOneWidget);
      expect(find.byType(SettingsScreen), findsNothing);
    });

    testWidgets('navigating to /servers renders ServersScreen', (tester) async {
      await pumpLocalizedApp(
        tester,
        const MyApp(),
        overrides: repositoryOverride(),
      );

      await tester.tap(find.byKey(const ValueKey('nav_tab_servers')));
      await tester.pumpAndSettle();

      expect(find.byType(ServersScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('servers_update_button')),
        findsOneWidget,
      );
      expect(find.byType(HomeScreen), findsNothing);
    });

    testWidgets('navigating to /logs renders LogsScreen', (tester) async {
      await pumpLocalizedApp(
        tester,
        const MyApp(),
        overrides: repositoryOverride(),
      );

      tester.element(find.byType(HomeScreen)).go('/logs');
      await tester.pumpAndSettle();

      expect(find.byType(LogsScreen), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
    });

    testWidgets('navigating to /settings renders SettingsScreen', (
      tester,
    ) async {
      await pumpLocalizedApp(
        tester,
        const MyApp(),
        overrides: repositoryOverride(),
      );

      await tester.tap(find.byKey(const ValueKey('nav_tab_settings')));
      await tester.pumpAndSettle();

      expect(find.byType(SettingsScreen), findsOneWidget);
      // 'Settings' legitimately appears twice (AppBar title + body label),
      // so assert the AppBar title specifically rather than a raw count.
      expect(find.widgetWithText(AppBar, 'Settings'), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
    });

    testWidgets('back navigation returns from Settings to Home', (
      tester,
    ) async {
      await pumpLocalizedApp(
        tester,
        const MyApp(),
        overrides: repositoryOverride(),
      );

      await tester.tap(find.byKey(const ValueKey('nav_tab_settings')));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('nav_tab_home')));
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(SettingsScreen), findsNothing);
    });
  });

  group('appRouterProvider configuration', () {
    testWidgets('app launches directly into the Home placeholder route', (
      tester,
    ) async {
      // A detached GoRouter has an empty `currentConfiguration.uri` until it
      // is attached to a widget tree, so the initial location is asserted
      // through the rendered output rather than through router internals.
      await pumpLocalizedApp(
        tester,
        const MyApp(),
        overrides: repositoryOverride(),
      );

      expect(find.byType(HomeScreen), findsOneWidget);
    });

    test('provider returns a stable keepAlive singleton', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // A bare `@riverpod` would auto-dispose the router and lose
      // navigation state; keepAlive guarantees one instance per container.
      expect(
        container.read(appRouterProvider),
        same(container.read(appRouterProvider)),
      );
    });
  });
}
