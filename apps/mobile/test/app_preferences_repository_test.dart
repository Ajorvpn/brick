// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/data/repositories/app_preferences_repository.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/features/settings/presentation/screens/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'localization_test_harness.dart';

void main() {
  setUpAll(initTestLocalization);

  group('FakeAppPreferencesRepository', () {
    test('defaults to ThemeMode.system and null locale', () {
      final repo = FakeAppPreferencesRepository();
      expect(repo.getThemeMode(), equals(ThemeMode.system));
      expect(repo.getLocale(), isNull);
    });

    test('round-trips ThemeMode updates', () async {
      final repo = FakeAppPreferencesRepository();

      await repo.setThemeMode(ThemeMode.dark);
      expect(repo.getThemeMode(), equals(ThemeMode.dark));

      await repo.setThemeMode(ThemeMode.light);
      expect(repo.getThemeMode(), equals(ThemeMode.light));

      await repo.setThemeMode(ThemeMode.system);
      expect(repo.getThemeMode(), equals(ThemeMode.system));
    });

    test('round-trips Locale updates', () async {
      final repo = FakeAppPreferencesRepository();

      await repo.setLocale(const Locale('fa'));
      expect(repo.getLocale(), equals(const Locale('fa')));

      await repo.setLocale(const Locale('en'));
      expect(repo.getLocale(), equals(const Locale('en')));

      await repo.setLocale(null);
      expect(repo.getLocale(), isNull);
    });

    test('round-trips the built-in directory sync timestamp', () async {
      final repo = FakeAppPreferencesRepository();

      expect(repo.getLastDirectorySyncAt(), isNull);

      final syncedAt = DateTime.utc(2026, 11, 23, 9, 15);
      await repo.setLastDirectorySyncAt(syncedAt);
      expect(repo.getLastDirectorySyncAt(), equals(syncedAt));
      expect(repo.hasAcceptedDirectorySync(), isFalse);

      await repo.setDirectorySyncAccepted(accepted: true);
      expect(repo.hasAcceptedDirectorySync(), isTrue);

      await repo.setLastDirectorySyncAt(null);
      expect(repo.getLastDirectorySyncAt(), isNull);
    });

    test('round-trips active server ID updates', () async {
      final repo = FakeAppPreferencesRepository();
      expect(repo.getActiveServerId(), isNull);

      await repo.setActiveServerId('srv-123');
      expect(repo.getActiveServerId(), equals('srv-123'));

      await repo.setActiveServerId('srv-456');
      expect(repo.getActiveServerId(), equals('srv-456'));

      await repo.setActiveServerId(null);
      expect(repo.getActiveServerId(), isNull);

      await repo.setActiveServerId('');
      expect(repo.getActiveServerId(), isNull);
    });

    test('defaults selectedLocation to auto and round-trips updates', () async {
      final repo = FakeAppPreferencesRepository();
      expect(repo.getSelectedLocation(), equals('auto'));

      await repo.setSelectedLocation('country:GB');
      expect(repo.getSelectedLocation(), equals('country:GB'));

      await repo.setSelectedLocation('auto');
      expect(repo.getSelectedLocation(), equals('auto'));

      await repo.setSelectedLocation('');
      expect(repo.getSelectedLocation(), equals('auto'));
    });

    test(
      'defaults autoReconnectEnabled to true and round-trips updates',
      () async {
        final repo = FakeAppPreferencesRepository();
        expect(repo.isAutoReconnectEnabled(), isTrue);

        await repo.setAutoReconnectEnabled(enabled: false);
        expect(repo.isAutoReconnectEnabled(), isFalse);

        await repo.setAutoReconnectEnabled(enabled: true);
        expect(repo.isAutoReconnectEnabled(), isTrue);
      },
    );

    test(
      'defaults killSwitchEnabled to false and round-trips updates',
      () async {
        final repo = FakeAppPreferencesRepository();
        expect(repo.isKillSwitchEnabled(), isFalse);

        await repo.setKillSwitchEnabled(enabled: true);
        expect(repo.isKillSwitchEnabled(), isTrue);

        await repo.setKillSwitchEnabled(enabled: false);
        expect(repo.isKillSwitchEnabled(), isFalse);
      },
    );

    test(
      'manages active session start timestamp in FakeAppPreferencesRepository',
      () async {
        final repo = FakeAppPreferencesRepository();
        expect(repo.getActiveSessionStartedAt(), isNull);

        final now = DateTime.utc(2026, 11, 7, 4, 30);
        await repo.setActiveSessionStartedAt(now);
        expect(repo.getActiveSessionStartedAt(), equals(now));

        await repo.setActiveSessionStartedAt(null);
        expect(repo.getActiveSessionStartedAt(), isNull);
      },
    );

    test(
      'round-trips updater timestamp, skipped version, and pending JSON',
      () async {
        final repo = FakeAppPreferencesRepository();
        expect(repo.getLastUpdateCheckAt(), isNull);
        expect(repo.getSkippedUpdateVersion(), isNull);
        expect(repo.getPendingUpdateJson(), isNull);

        const pendingJson =
            '{"version":"1.2.3","tag":"v1.2.3","asset":"a.apk",'
            '"path":"/tmp/a.apk","sha256":"abc","size":12}';
        final checkedAt = DateTime.utc(2026, 12, 29, 10, 15);
        await repo.setLastUpdateCheckAt(checkedAt);
        await repo.setSkippedUpdateVersion(' 1.2.3 ');
        await repo.setPendingUpdateJson(pendingJson);

        expect(repo.getLastUpdateCheckAt(), equals(checkedAt));
        expect(repo.getSkippedUpdateVersion(), equals('1.2.3'));
        expect(repo.getPendingUpdateJson(), equals(pendingJson));

        await repo.setLastUpdateCheckAt(null);
        await repo.setSkippedUpdateVersion('   ');
        await repo.setPendingUpdateJson('');
        expect(repo.getLastUpdateCheckAt(), isNull);
        expect(repo.getSkippedUpdateVersion(), isNull);
        expect(repo.getPendingUpdateJson(), isNull);
      },
    );

    test('treats corrupt pending JSON in Fake as missing and clears it', () {
      final repo = FakeAppPreferencesRepository(
        initialPendingUpdateJson: '{"version":42}',
      );
      expect(repo.getPendingUpdateJson(), isNull);
      expect(repo.getPendingUpdateJson(), isNull);
    });
  });

  group('SharedPreferencesAppPreferencesRepository', () {
    test('persists theme mode and survives repository restart', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

      expect(repo1.getThemeMode(), equals(ThemeMode.system));

      await repo1.setThemeMode(ThemeMode.dark);
      expect(repo1.getThemeMode(), equals(ThemeMode.dark));
      expect(
        prefs.getString(SharedPreferencesAppPreferencesRepository.keyThemeMode),
        equals('dark'),
      );

      // Simulate app restart by constructing a new repository over the same
      // SharedPreferences instance.
      final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
      expect(repo2.getThemeMode(), equals(ThemeMode.dark));
    });

    test('persists locale and survives repository restart', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

      expect(repo1.getLocale(), isNull);

      await repo1.setLocale(const Locale('fa'));
      expect(repo1.getLocale(), equals(const Locale('fa')));
      expect(
        prefs.getString(SharedPreferencesAppPreferencesRepository.keyLocale),
        equals('fa'),
      );

      // Simulate app restart
      final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
      expect(repo2.getLocale(), equals(const Locale('fa')));

      await repo2.setLocale(null);
      expect(repo2.getLocale(), isNull);
      expect(
        prefs.containsKey(SharedPreferencesAppPreferencesRepository.keyLocale),
        isFalse,
      );
    });

    test(
      'a legacy stored "de" locale gracefully falls back to English',
      () async {
        // Simulates upgrading a device that persisted the retired German code:
        // the app must never hand easy_localization a bundle it no longer
        // ships, and must never throw.
        SharedPreferences.setMockInitialValues(<String, Object>{
          SharedPreferencesAppPreferencesRepository.keyLocale: 'de',
        });
        final prefs = await SharedPreferences.getInstance();
        final repo = SharedPreferencesAppPreferencesRepository(prefs);

        expect(repo.getLocale(), equals(const Locale('en')));

        // Writing a retired/unknown code persists the normalized fallback
        // instead of the dead value.
        await repo.setLocale(const Locale('de'));
        expect(repo.getLocale(), equals(const Locale('en')));
        expect(
          prefs.getString(SharedPreferencesAppPreferencesRepository.keyLocale),
          equals('en'),
        );
      },
    );

    test('persists active server ID and survives repository restart', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

      expect(repo1.getActiveServerId(), isNull);

      await repo1.setActiveServerId('srv-999');
      expect(repo1.getActiveServerId(), equals('srv-999'));
      expect(
        prefs.getString(
          SharedPreferencesAppPreferencesRepository.keyActiveServerId,
        ),
        equals('srv-999'),
      );

      // Simulate app restart
      final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
      expect(repo2.getActiveServerId(), equals('srv-999'));

      await repo2.setActiveServerId(null);
      expect(repo2.getActiveServerId(), isNull);
      expect(
        prefs.containsKey(
          SharedPreferencesAppPreferencesRepository.keyActiveServerId,
        ),
        isFalse,
      );
    });

    test('persists selectedLocation and survives repository restart', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

      expect(repo1.getSelectedLocation(), equals('auto'));

      await repo1.setSelectedLocation('country:GB');
      expect(repo1.getSelectedLocation(), equals('country:GB'));
      expect(
        prefs.getString(
          SharedPreferencesAppPreferencesRepository.keySelectedLocation,
        ),
        equals('country:GB'),
      );

      final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
      expect(repo2.getSelectedLocation(), equals('country:GB'));

      await repo2.setSelectedLocation('auto');
      expect(repo2.getSelectedLocation(), equals('auto'));
    });

    test('persists selectedLocation and survives repository restart', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

      expect(repo1.getSelectedLocation(), equals('auto'));

      await repo1.setSelectedLocation('country:GB');
      expect(repo1.getSelectedLocation(), equals('country:GB'));
      expect(
        prefs.getString(
          SharedPreferencesAppPreferencesRepository.keySelectedLocation,
        ),
        equals('country:GB'),
      );

      final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
      expect(repo2.getSelectedLocation(), equals('country:GB'));

      await repo2.setSelectedLocation('auto');
      expect(repo2.getSelectedLocation(), equals('auto'));
    });

    test(
      'persists auto-reconnect preference and survives repository restart',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

        expect(repo1.isAutoReconnectEnabled(), isTrue);

        await repo1.setAutoReconnectEnabled(enabled: false);
        expect(repo1.isAutoReconnectEnabled(), isFalse);
        expect(
          prefs.getBool(
            SharedPreferencesAppPreferencesRepository.keyAutoReconnectEnabled,
          ),
          isFalse,
        );

        final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
        expect(repo2.isAutoReconnectEnabled(), isFalse);
      },
    );

    test(
      'persists kill switch preference and survives repository restart',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

        expect(repo1.isKillSwitchEnabled(), isFalse);

        await repo1.setKillSwitchEnabled(enabled: true);
        expect(repo1.isKillSwitchEnabled(), isTrue);
        expect(
          prefs.getBool(
            SharedPreferencesAppPreferencesRepository.keyKillSwitchEnabled,
          ),
          isTrue,
        );

        final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
        expect(repo2.isKillSwitchEnabled(), isTrue);
      },
    );

    test(
      'persists active session start timestamp and survives restart',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

        expect(repo1.getActiveSessionStartedAt(), isNull);

        final now = DateTime.utc(2026, 11, 7, 4, 30);
        await repo1.setActiveSessionStartedAt(now);
        expect(repo1.getActiveSessionStartedAt(), equals(now));
        expect(
          prefs.getInt(
            SharedPreferencesAppPreferencesRepository.keyActiveSessionStartedAt,
          ),
          equals(now.millisecondsSinceEpoch),
        );

        final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
        expect(repo2.getActiveSessionStartedAt(), equals(now));

        await repo2.setActiveSessionStartedAt(null);
        expect(repo2.getActiveSessionStartedAt(), isNull);
        expect(
          prefs.containsKey(
            SharedPreferencesAppPreferencesRepository.keyActiveSessionStartedAt,
          ),
          isFalse,
        );
      },
    );

    test(
      'round-trips the built-in directory sync timestamp and disclosure flag',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

        expect(repo1.getLastDirectorySyncAt(), isNull);
        expect(repo1.hasAcceptedDirectorySync(), isFalse);

        final syncedAt = DateTime.utc(2026, 11, 23, 9, 15);
        await repo1.setLastDirectorySyncAt(syncedAt);
        await repo1.setDirectorySyncAccepted(accepted: true);

        // Round-tripped through storage, not just memory.
        final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
        expect(repo2.getLastDirectorySyncAt(), equals(syncedAt));
        expect(repo2.hasAcceptedDirectorySync(), isTrue);

        await repo2.setLastDirectorySyncAt(null);
        expect(repo2.getLastDirectorySyncAt(), isNull);
        expect(
          prefs.containsKey(
            SharedPreferencesAppPreferencesRepository.keyLastDirectorySyncAt,
          ),
          isFalse,
        );
      },
    );

    test('persists updater preference keys using the documented names', () {
      expect(
        SharedPreferencesAppPreferencesRepository.keyLastUpdateCheckAt,
        equals('brick.preferences.last_update_check_at'),
      );
      expect(
        SharedPreferencesAppPreferencesRepository.keySkippedUpdateVersion,
        equals('brick.preferences.skipped_update_version'),
      );
      expect(
        SharedPreferencesAppPreferencesRepository.keyPendingUpdate,
        equals('brick.preferences.pending_update'),
      );
    });

    test(
      'persists last update check timestamp as UTC milliseconds and clears it',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

        expect(repo1.getLastUpdateCheckAt(), isNull);

        final local = DateTime(2026, 12, 29, 13, 30);
        final utc = local.toUtc();
        await repo1.setLastUpdateCheckAt(local);
        expect(repo1.getLastUpdateCheckAt(), equals(utc));
        expect(
          prefs.getInt(
            SharedPreferencesAppPreferencesRepository.keyLastUpdateCheckAt,
          ),
          equals(utc.millisecondsSinceEpoch),
        );

        final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
        expect(repo2.getLastUpdateCheckAt(), equals(utc));

        await repo2.setLastUpdateCheckAt(null);
        expect(repo2.getLastUpdateCheckAt(), isNull);
        expect(
          prefs.containsKey(
            SharedPreferencesAppPreferencesRepository.keyLastUpdateCheckAt,
          ),
          isFalse,
        );
      },
    );

    test('treats a negative stored check timestamp as missing', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        SharedPreferencesAppPreferencesRepository.keyLastUpdateCheckAt: -1,
      });
      final prefs = await SharedPreferences.getInstance();
      final repo = SharedPreferencesAppPreferencesRepository(prefs);
      expect(repo.getLastUpdateCheckAt(), isNull);
    });

    test('persists skipped update version trimmed and clears it', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo1 = SharedPreferencesAppPreferencesRepository(prefs);

      expect(repo1.getSkippedUpdateVersion(), isNull);

      await repo1.setSkippedUpdateVersion(' 1.2.3 ');
      expect(repo1.getSkippedUpdateVersion(), equals('1.2.3'));
      expect(
        prefs.getString(
          SharedPreferencesAppPreferencesRepository.keySkippedUpdateVersion,
        ),
        equals('1.2.3'),
      );

      final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
      expect(repo2.getSkippedUpdateVersion(), equals('1.2.3'));

      await repo2.setSkippedUpdateVersion('   ');
      expect(repo2.getSkippedUpdateVersion(), isNull);
      expect(
        prefs.containsKey(
          SharedPreferencesAppPreferencesRepository.keySkippedUpdateVersion,
        ),
        isFalse,
      );

      await repo2.setSkippedUpdateVersion('1.2.4');
      await repo2.setSkippedUpdateVersion(null);
      expect(repo2.getSkippedUpdateVersion(), isNull);
    });

    test(
      'persists pending update JSON and accepts unknown extra keys',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final repo1 = SharedPreferencesAppPreferencesRepository(prefs);
        const json =
            '{"version":"1.2.3","tag":"v1.2.3","asset":"a.apk",'
            '"path":"/tmp/a.apk","sha256":"abc","size":12,"future":true}';

        expect(repo1.getPendingUpdateJson(), isNull);

        await repo1.setPendingUpdateJson(json);
        expect(repo1.getPendingUpdateJson(), equals(json));
        expect(
          prefs.getString(
            SharedPreferencesAppPreferencesRepository.keyPendingUpdate,
          ),
          equals(json),
        );

        final repo2 = SharedPreferencesAppPreferencesRepository(prefs);
        expect(repo2.getPendingUpdateJson(), equals(json));

        await repo2.setPendingUpdateJson('');
        expect(repo2.getPendingUpdateJson(), isNull);
        expect(
          prefs.containsKey(
            SharedPreferencesAppPreferencesRepository.keyPendingUpdate,
          ),
          isFalse,
        );

        await repo2.setPendingUpdateJson(json);
        await repo2.setPendingUpdateJson(null);
        expect(repo2.getPendingUpdateJson(), isNull);
      },
    );

    test(
      'treats corrupt or oversized pending JSON as missing and removes it',
      () async {
        String pendingWith({
          String asset = 'a.apk',
          String sha256 = 'abc',
          String size = '12',
        }) {
          return '{"version":"1.2.3","tag":"v1.2.3","asset":"$asset",'
              '"path":"/tmp/a.apk","sha256":"$sha256","size":$size}';
        }

        final valid = pendingWith();
        final oversized = '{"x":"${'a' * 4097}"}';
        final cases = <String>[
          '{not-json',
          '[]',
          'null',
          '{"version":"1.2.3"}',
          pendingWith(size: '"12"'),
          pendingWith(size: '0'),
          pendingWith(size: '-1'),
          pendingWith(asset: ''),
          pendingWith(sha256: ''),
          oversized,
        ];

        for (final corrupt in cases) {
          SharedPreferences.setMockInitialValues(<String, Object>{
            SharedPreferencesAppPreferencesRepository.keyPendingUpdate: corrupt,
          });
          final prefs = await SharedPreferences.getInstance();
          final repo = SharedPreferencesAppPreferencesRepository(prefs);
          expect(repo.getPendingUpdateJson(), isNull, reason: corrupt);
          expect(
            prefs.containsKey(
              SharedPreferencesAppPreferencesRepository.keyPendingUpdate,
            ),
            isFalse,
            reason: corrupt,
          );
        }

        SharedPreferences.setMockInitialValues(<String, Object>{
          SharedPreferencesAppPreferencesRepository.keyPendingUpdate: valid,
        });
        final prefs = await SharedPreferences.getInstance();
        final repo = SharedPreferencesAppPreferencesRepository(prefs);
        expect(repo.getPendingUpdateJson(), equals(valid));
      },
    );
  });

  group('Riverpod Notifiers', () {
    test(
      'themeModeProvider updates state and persists to repository',
      () async {
        final fakeRepo = FakeAppPreferencesRepository();
        final container = ProviderContainer(
          overrides: [
            appPreferencesRepositoryProvider.overrideWithValue(fakeRepo),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(themeModeProvider), equals(ThemeMode.system));

        await container
            .read(themeModeProvider.notifier)
            .setThemeMode(ThemeMode.dark);
        expect(container.read(themeModeProvider), equals(ThemeMode.dark));
        expect(fakeRepo.getThemeMode(), equals(ThemeMode.dark));
      },
    );

    test('localeProvider updates state and persists to repository', () async {
      final fakeRepo = FakeAppPreferencesRepository();
      final container = ProviderContainer(
        overrides: [
          appPreferencesRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(localeProvider), isNull);

      await container
          .read(localeProvider.notifier)
          .setLocale(const Locale('fa'));
      expect(container.read(localeProvider), equals(const Locale('fa')));
      expect(fakeRepo.getLocale(), equals(const Locale('fa')));
    });

    test(
      'localeProvider normalizes a legacy stored "de" locale to English',
      () async {
        final fakeRepo = FakeAppPreferencesRepository(
          initialLocale: const Locale('de'),
        );
        final container = ProviderContainer(
          overrides: [
            appPreferencesRepositoryProvider.overrideWithValue(fakeRepo),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(localeProvider), equals(const Locale('en')));

        // Setting a retired code through the notifier is normalized too, so
        // easy_localization is never asked for a bundle that does not exist.
        await container
            .read(localeProvider.notifier)
            .setLocale(const Locale('de'));
        expect(container.read(localeProvider), equals(const Locale('en')));
        expect(fakeRepo.getLocale(), equals(const Locale('en')));
      },
    );

    test(
      'autoReconnectEnabledProvider updates state and persists to repository',
      () async {
        final fakeRepo = FakeAppPreferencesRepository();
        final container = ProviderContainer(
          overrides: [
            appPreferencesRepositoryProvider.overrideWithValue(fakeRepo),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(autoReconnectEnabledProvider), isTrue);

        await container
            .read(autoReconnectEnabledProvider.notifier)
            .setEnabled(enabled: false);
        expect(container.read(autoReconnectEnabledProvider), isFalse);
        expect(fakeRepo.isAutoReconnectEnabled(), isFalse);
      },
    );

    test(
      'killSwitchEnabledProvider updates state and persists to repository',
      () async {
        final fakeRepo = FakeAppPreferencesRepository();
        final container = ProviderContainer(
          overrides: [
            appPreferencesRepositoryProvider.overrideWithValue(fakeRepo),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(killSwitchEnabledProvider), isFalse);

        await container
            .read(killSwitchEnabledProvider.notifier)
            .setEnabled(enabled: true);
        expect(container.read(killSwitchEnabledProvider), isTrue);
        expect(fakeRepo.isKillSwitchEnabled(), isTrue);
      },
    );
  });

  group('SettingsScreen preference toggles', () {
    testWidgets('changing Theme via dialog updates provider', (tester) async {
      final fakeRepo = FakeAppPreferencesRepository();
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const SettingsScreen()),
        overrides: [
          appPreferencesRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      expect(find.text('System'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('settings_theme_tile')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('settings_theme_sheet')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('settings_theme_option_dark')),
      );
      await tester.pumpAndSettle();

      expect(fakeRepo.getThemeMode(), equals(ThemeMode.dark));
      expect(find.text('Dark'), findsOneWidget);
    });

    testWidgets('changing Language via dialog updates provider', (
      tester,
    ) async {
      final fakeRepo = FakeAppPreferencesRepository();
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const SettingsScreen()),
        overrides: [
          appPreferencesRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      expect(find.text('English'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('settings_language_tile')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('settings_language_sheet')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('settings_language_option_fa')),
      );
      await tester.pumpAndSettle();

      expect(fakeRepo.getLocale(), equals(const Locale('fa')));
    });

    testWidgets('toggling Auto-Reconnect switch updates provider and repo', (
      tester,
    ) async {
      final fakeRepo = FakeAppPreferencesRepository();
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const SettingsScreen()),
        overrides: [
          appPreferencesRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      expect(find.text('Auto-Reconnect'), findsOneWidget);
      final autoReconnectTile = find.byKey(
        const ValueKey<String>('settings_auto_reconnect_tile'),
      );
      final switchFinder = find.descendant(
        of: autoReconnectTile,
        matching: find.byType(Switch),
      );
      expect(switchFinder, findsOneWidget);
      expect(fakeRepo.isAutoReconnectEnabled(), isTrue);

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(fakeRepo.isAutoReconnectEnabled(), isFalse);
    });

    testWidgets(
      'toggling Anonymous Server Health Diagnostics is strict opt-in',
      (tester) async {
        final fakeRepo = FakeAppPreferencesRepository();
        await pumpLocalizedApp(
          tester,
          localizedMaterialApp(home: const SettingsScreen()),
          overrides: [
            appPreferencesRepositoryProvider.overrideWithValue(fakeRepo),
          ],
        );

        final tile = find.byKey(
          const ValueKey<String>('settings_anonymous_probe_tile'),
        );
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();

        final switchFinder = find.descendant(
          of: tile,
          matching: find.byType(Switch),
        );
        expect(tester.widget<Switch>(switchFinder).value, isFalse);
        expect(fakeRepo.isAnonymousProbeReportingEnabled(), isFalse);

        await tester.tap(switchFinder);
        await tester.pumpAndSettle();

        expect(tester.widget<Switch>(switchFinder).value, isTrue);
        expect(fakeRepo.isAnonymousProbeReportingEnabled(), isTrue);
      },
    );

    testWidgets('toggling Kill Switch switch updates provider and repo', (
      tester,
    ) async {
      final fakeRepo = FakeAppPreferencesRepository();
      await pumpLocalizedApp(
        tester,
        localizedMaterialApp(home: const SettingsScreen()),
        overrides: [
          appPreferencesRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      expect(find.text('Kill Switch'), findsOneWidget);
      final killSwitchTile = find.byKey(
        const ValueKey<String>('settings_kill_switch_tile'),
      );
      expect(killSwitchTile, findsOneWidget);
      final switchFinder = find.descendant(
        of: killSwitchTile,
        matching: find.byType(Switch),
      );
      expect(switchFinder, findsOneWidget);
      expect(fakeRepo.isKillSwitchEnabled(), isFalse);

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(fakeRepo.isKillSwitchEnabled(), isTrue);
    });
  });

  group('proxy sharing preferences', () {
    test(
      'fake repository round-trips enabled, port, LAN and username',
      () async {
        final repo = FakeAppPreferencesRepository();
        expect(repo.isProxySharingEnabled(), isFalse);
        expect(repo.getProxySharingPort(), 10808);
        expect(repo.isProxySharingAllowLan(), isFalse);
        expect(repo.isProxySharingRequireAuth(), isTrue);
        expect(repo.getProxySharingUsername(), 'brick');
        expect(await repo.getProxySharingPassword(), isNull);

        await repo.setProxySharingEnabled(enabled: true);
        await repo.setProxySharingPort(10809);
        await repo.setProxySharingAllowLan(allowLan: true);
        await repo.setProxySharingRequireAuth(requireAuth: false);
        await repo.setProxySharingUsername('amir');
        await repo.setProxySharingPassword('k7Xm2Qp9');

        expect(repo.isProxySharingEnabled(), isTrue);
        expect(repo.getProxySharingPort(), 10809);
        expect(repo.isProxySharingAllowLan(), isTrue);
        expect(repo.isProxySharingRequireAuth(), isFalse);
        expect(repo.getProxySharingUsername(), 'amir');
        expect(await repo.getProxySharingPassword(), 'k7Xm2Qp9');

        await repo.setProxySharingPassword(null);
        expect(await repo.getProxySharingPassword(), isNull);
      },
    );

    test(
      'shared preferences persist proxy sharing and clamp the port',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final repo = SharedPreferencesAppPreferencesRepository(prefs);

        expect(repo.isProxySharingEnabled(), isFalse);
        expect(repo.getProxySharingPort(), 10808);
        expect(repo.isProxySharingAllowLan(), isFalse);
        expect(repo.isProxySharingRequireAuth(), isTrue);
        expect(repo.getProxySharingUsername(), 'brick');

        await repo.setProxySharingEnabled(enabled: true);
        await repo.setProxySharingPort(10809);
        await repo.setProxySharingAllowLan(allowLan: true);
        await repo.setProxySharingRequireAuth(requireAuth: false);
        await repo.setProxySharingUsername('amir');

        final restarted = SharedPreferencesAppPreferencesRepository(prefs);
        expect(restarted.isProxySharingEnabled(), isTrue);
        expect(restarted.getProxySharingPort(), 10809);
        expect(restarted.isProxySharingAllowLan(), isTrue);
        expect(restarted.isProxySharingRequireAuth(), isFalse);
        expect(restarted.getProxySharingUsername(), 'amir');

        await repo.setProxySharingPort(80);
        expect(repo.getProxySharingPort(), 1024);
        await repo.setProxySharingPort(70000);
        expect(repo.getProxySharingPort(), 65535);

        await repo.setProxySharingUsername('   ');
        expect(repo.getProxySharingUsername(), 'brick');
      },
    );

    test('proxy sharing password is encrypted at rest and decrypts', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo = SharedPreferencesAppPreferencesRepository(prefs);

      await repo.setProxySharingPassword('k7Xm2Qp9');

      final stored = prefs.getString(
        SharedPreferencesAppPreferencesRepository.keyProxySharingPassword,
      );
      expect(stored, isNotNull);
      expect(stored, startsWith('enc:v1:'));
      expect(stored, isNot(contains('k7Xm2Qp9')));

      final restarted = SharedPreferencesAppPreferencesRepository(prefs);
      expect(await restarted.getProxySharingPassword(), 'k7Xm2Qp9');

      await restarted.setProxySharingPassword(null);
      expect(await restarted.getProxySharingPassword(), isNull);
      expect(
        prefs.containsKey(
          SharedPreferencesAppPreferencesRepository.keyProxySharingPassword,
        ),
        isFalse,
      );
    });

    test(
      'corrupt or plaintext stored password is treated as missing',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          SharedPreferencesAppPreferencesRepository.keyProxySharingPassword:
              'enc:v1:not-valid-base64!!',
        });
        final prefs = await SharedPreferences.getInstance();
        final repo = SharedPreferencesAppPreferencesRepository(prefs);
        expect(await repo.getProxySharingPassword(), isNull);

        SharedPreferences.setMockInitialValues(<String, Object>{
          SharedPreferencesAppPreferencesRepository.keyProxySharingPassword:
              'plaintext-password',
        });
        final prefs2 = await SharedPreferences.getInstance();
        final repo2 = SharedPreferencesAppPreferencesRepository(prefs2);
        expect(await repo2.getProxySharingPassword(), isNull);
      },
    );
  });
}
