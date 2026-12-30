// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/connection/presentation/screens/add_server_screen.dart';
import 'package:mobile/features/connection/presentation/screens/add_subscription_screen.dart';
import 'package:mobile/features/connection/presentation/screens/home_screen.dart';
import 'package:mobile/features/logs/presentation/screens/logs_screen.dart';
import 'package:mobile/features/servers/presentation/screens/servers_screen.dart';
import 'package:mobile/features/settings/presentation/screens/settings_screen.dart';

import 'localization_test_harness.dart';

void main() {
  setUpAll(initTestLocalization);

  File findEnJson() {
    final direct = File('assets/translations/en.json');
    if (direct.existsSync()) return direct;
    final fromRoot = File('apps/mobile/assets/translations/en.json');
    if (fromRoot.existsSync()) return fromRoot;
    return direct;
  }

  File findFaJson() {
    final direct = File('assets/translations/fa.json');
    if (direct.existsSync()) return direct;
    final fromRoot = File('apps/mobile/assets/translations/fa.json');
    if (fromRoot.existsSync()) return fromRoot;
    return direct;
  }

  group('en.json asset', () {
    test('is valid JSON with the expected top-level keys', () {
      final file = findEnJson();
      expect(file.existsSync(), isTrue);

      final parsed = parseTranslationsJson(file.readAsStringSync());
      expect(
        parsed.keys,
        containsAll(<String>['app_title', 'home', 'settings']),
      );
    });

    test('exactly matches the in-memory map used by widget tests', () {
      // Guards against the test harness drifting from the real asset: the
      // harness duplicates this JSON so tests stay hermetic, and this test
      // is what proves the duplicate is still faithful.
      final file = findEnJson();
      final fromAsset = parseTranslationsJson(file.readAsStringSync());
      expect(fromAsset, equals(testEnglishTranslations()));
    });

    test('updater localization keys exist in EN, FA, and the test harness', () {
      final en = parseTranslationsJson(findEnJson().readAsStringSync());
      final fa = parseTranslationsJson(findFaJson().readAsStringSync());
      final enUpdater = en['updater'] as Map<String, dynamic>;
      final faUpdater = fa['updater'] as Map<String, dynamic>;
      final harnessUpdater =
          testEnglishTranslations()['updater'] as Map<String, dynamic>;
      const requiredKeys = <String>[
        'check_for_updates',
        'checking',
        'up_to_date',
        'update_available',
        'version_available',
        'download',
        'later',
        'skip_version',
        'downloading',
        'cancel',
        'verify_failed',
        'download_failed',
        'install',
        'ready_to_install',
        'installing',
        'install_cancelled',
        'permission_title',
        'permission_body',
        'open_settings',
        'vpn_hint',
        'install_failed',
        'install_blocked',
        'install_blocked_advanced_protection',
        'install_blocked_verification',
        'unsupported_device',
        'notes_title',
        'size_label',
        'retry',
        'open_release_page',
        'check_failed',
        'offline',
      ];

      expect(enUpdater.keys.toSet(), containsAll(requiredKeys));
      expect(faUpdater.keys.toSet(), containsAll(requiredKeys));
      expect(harnessUpdater.keys.toSet(), equals(enUpdater.keys.toSet()));

      for (final key in requiredKeys) {
        expect((enUpdater[key] as String).trim(), isNotEmpty);
        expect((faUpdater[key] as String).trim(), isNotEmpty);
      }

      expect(enUpdater['version_available'], contains('{version}'));
      expect(faUpdater['version_available'], contains('{version}'));
      expect(enUpdater['downloading'], contains('{percent}'));
      expect(faUpdater['downloading'], contains('{percent}'));
      expect(enUpdater['size_label'], contains('{size}'));
      expect(faUpdater['size_label'], contains('{size}'));
    });
  });

  group('.tr() lookup in widgets', () {
    testWidgets('HomeScreen renders translated strings, not keys', (
      tester,
    ) async {
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const HomeScreen()),
        overrides: repositoryOverride(),
      );

      // HomeScreen renders the hero heading and the guided empty state; it
      // does NOT render `home.label` ('Home') anywhere.
      expect(find.text('Connect to'), findsOneWidget);
      expect(find.text('Network'), findsOneWidget);
      expect(find.text('No saved servers yet'), findsOneWidget);
      expect(find.text('Browse Servers'), findsOneWidget);
      expect(
        find.text(
          'Pick a location from the Servers tab to start a secure '
          'tunnel.',
        ),
        findsOneWidget,
      );
      // The raw lookup key must never be displayed to a user.
      expect(find.text('connection.add_server'), findsNothing);
      expect(find.text('connection.add_subscription'), findsNothing);
      expect(find.text('home.title'), findsNothing);
      expect(find.text('home.browse_servers'), findsNothing);
      expect(find.text('home.choose_server_subtitle'), findsNothing);
      expect(find.text('home.select_server_hint'), findsNothing);
    });

    testWidgets('ServersScreen renders translated strings, not keys', (
      tester,
    ) async {
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const ServersScreen()),
        overrides: repositoryOverride(),
      );

      expect(find.byType(ServersScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('servers_update_button')),
        findsNothing,
      );
      expect(find.text('Servers'), findsOneWidget);
      // Only the empty-state CTA renders the localized update label now.
      expect(find.text('Update Servers'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('servers_empty_update_button')),
        findsOneWidget,
      );
      expect(find.text('No servers added yet'), findsOneWidget);
      expect(find.text('servers.title'), findsNothing);
      expect(find.text('servers.update_servers'), findsNothing);
      expect(find.text('servers.empty_title'), findsNothing);
      expect(find.text('servers.empty_subtitle'), findsNothing);
    });

    testWidgets('LogsScreen renders translated strings, not keys', (
      tester,
    ) async {
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const LogsScreen()),
      );

      expect(find.widgetWithText(AppBar, 'Logs'), findsOneWidget);
      expect(find.text('logs.title'), findsNothing);
      expect(find.text('No log entries yet'), findsOneWidget);
      expect(find.text('settings.no_logs'), findsNothing);
    });

    testWidgets('SettingsScreen renders translated strings, not keys', (
      tester,
    ) async {
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const SettingsScreen()),
      );

      expect(find.widgetWithText(AppBar, 'Settings'), findsOneWidget);
      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(find.text('settings.privacy_policy'), findsNothing);
    });

    testWidgets('AddServerScreen renders translated strings, not keys', (
      tester,
    ) async {
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const AddServerScreen()),
        overrides: repositoryOverride(),
      );

      expect(find.widgetWithText(AppBar, 'Add Server'), findsOneWidget);
      expect(find.text('Server URI'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
      expect(find.text('add_server.title'), findsNothing);
      expect(find.text('add_server.uri_label'), findsNothing);
      expect(find.text('add_server.save'), findsNothing);
    });

    testWidgets('AddSubscriptionScreen renders translated strings, not keys', (
      tester,
    ) async {
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const AddSubscriptionScreen()),
        overrides: repositoryOverride(),
      );

      expect(find.widgetWithText(AppBar, 'Add Subscription'), findsOneWidget);
      expect(find.text('Subscription URL'), findsOneWidget);
      expect(find.text('Subscription Name (optional)'), findsOneWidget);
      expect(find.text('Import Subscription'), findsOneWidget);
      expect(find.text('add_subscription.title'), findsNothing);
      expect(find.text('add_subscription.import_button'), findsNothing);
    });

    testWidgets("a different locale (fa) resolves to that locale's value", (
      tester,
    ) async {
      // Proves `.tr()` performs a real lookup rather than returning the key:
      // the loader serves the shipped Persian bundle for a different code.
      final loader = TestAssetLoader(
        translations: {
          'en': testEnglishTranslations(),
          'fa': parseTranslationsJson(findFaJson().readAsStringSync()),
        },
      );

      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const HomeScreen()),
        assetLoader: loader,
        overrides: repositoryOverride(),
        startLocale: const Locale('fa'),
      );

      expect(find.text('اتصال به'), findsOneWidget);
      expect(find.text('شبکه'), findsOneWidget);
      expect(find.text('هنوز سروری ذخیره نشده است'), findsOneWidget);
      expect(find.text('مرور سرورها'), findsOneWidget);
      // `home.label` is translated but HomeScreen never renders it, so the
      // Persian value must be absent — this pins the assertion to the keys the
      // screen actually uses.
      expect(find.text('خانه'), findsNothing);
      // The raw lookup key must never surface in another locale either.
      expect(find.text('home.title'), findsNothing);
      expect(find.text('home.browse_servers'), findsNothing);
      expect(
        Directionality.of(tester.element(find.byType(HomeScreen))),
        TextDirection.rtl,
        reason: 'Persian must render right-to-left',
      );

      // AddServerScreen renders Persian chrome plus an LTR URI island.
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const AddServerScreen()),
        assetLoader: loader,
        overrides: repositoryOverride(),
        startLocale: const Locale('fa'),
      );

      expect(find.widgetWithText(AppBar, 'افزودن سرور'), findsOneWidget);
      expect(find.text('URI سرور'), findsOneWidget);
      expect(find.text('ذخیره'), findsOneWidget);
      expect(find.text('Add Server'), findsNothing);
      expect(find.text('add_server.title'), findsNothing);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('add_server_uri_field')),
            )
            .textDirection,
        TextDirection.ltr,
        reason: 'A server URI must stay LTR inside an RTL UI',
      );

      // AddSubscriptionScreen renders Persian and keeps its URL field LTR.
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const AddSubscriptionScreen()),
        assetLoader: loader,
        overrides: repositoryOverride(),
        startLocale: const Locale('fa'),
      );

      expect(find.widgetWithText(AppBar, 'افزودن اشتراک'), findsOneWidget);
      expect(find.text('نشانی اشتراک'), findsOneWidget);
      expect(find.text('نام اشتراک (اختیاری)'), findsOneWidget);
      expect(find.text('وارد کردن اشتراک'), findsOneWidget);
      expect(find.text('Add Subscription'), findsNothing);
      expect(find.text('add_subscription.title'), findsNothing);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('add_subscription_url_field')),
            )
            .textDirection,
        TextDirection.ltr,
        reason: 'A subscription URL must stay LTR inside an RTL UI',
      );

      // ServersScreen also renders Persian via .tr().
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const ServersScreen()),
        assetLoader: loader,
        overrides: repositoryOverride(),
        startLocale: const Locale('fa'),
      );

      expect(find.byType(ServersScreen), findsOneWidget);
      // ServersScreen renders its title in a custom header, not an AppBar.
      expect(find.text('سرورها'), findsOneWidget);
      expect(find.text('هنوز سروری اضافه نشده است'), findsOneWidget);
      expect(find.text('به‌روزرسانی سرورها'), findsOneWidget);
      expect(find.text('Servers'), findsNothing);
      expect(find.text('servers.title'), findsNothing);
      expect(find.text('servers.empty_title'), findsNothing);
    });
  });
}
