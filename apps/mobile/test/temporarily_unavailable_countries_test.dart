// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:config_parser/config_parser.dart' show ConfigParseError;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:core_domain/core_domain.dart'
    show
        Connected,
        Connecting,
        Disconnected,
        Error,
        PlatformError,
        ServerProfile;
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/data/repositories/app_preferences_repository.dart';
import 'package:mobile/core/network/network_status_provider.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/core/providers/server_profile_repository_provider.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';
import 'package:mobile/features/connection/domain/entities/connection_location_target.dart';
import 'package:mobile/features/connection/domain/entities/saved_server.dart';
import 'package:mobile/features/connection/presentation/providers/active_server_provider.dart';
import 'package:mobile/features/connection/presentation/providers/auto_reconnect_provider.dart';
import 'package:mobile/features/connection/presentation/providers/temporarily_unavailable_countries_provider.dart';
import 'package:mobile/features/connection/presentation/screens/home_screen.dart';
import 'package:mobile/features/servers/presentation/providers/built_in_directory_sync_provider.dart';
import 'package:mobile/features/servers/presentation/screens/servers_screen.dart';
import 'package:shared_utils/shared_utils.dart' show Ok;

import 'localization_test_harness.dart';

const String _deServerUri =
    'vless://11111111-2222-3333-4444-555555555555@de.example.com:443'
    '#🇩🇪 Germany 01 | VLESS';
const String _nlServerUri =
    'trojan://secretpass@nl.example.com:443#🇳🇱 Netherlands 01 | Trojan';

Future<ServerProfile> _seedDeAndNl(FakeServerProfileDataSource ds) async {
  final repo = buildRepository(ds);
  await repo.addServer(_deServerUri);
  await repo.addServer(_nlServerUri);
  final saved = await repo.loadServers();
  return (saved.first as SavedServerProfile).profile;
}

void main() {
  setUpAll(initTestLocalization);

  group('TemporarilyUnavailableCountriesNotifier', () {
    test('enforces 30-minute TTL and supports clearCountry and clearAll', () {
      var now = DateTime.utc(2026, 11, 28, 1);
      final container = ProviderContainer(
        overrides: [
          unavailableCountriesClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);

      final notifier =
          container.read(temporarilyUnavailableCountriesProvider.notifier)
            ..markUnavailable('de')
            ..markUnavailable('fr');

      expect(notifier.isUnavailable('DE'), isTrue);
      expect(notifier.isUnavailable('FR'), isTrue);

      now = now.add(const Duration(minutes: 29));
      expect(notifier.isUnavailable('DE'), isTrue);

      now = now.add(const Duration(minutes: 1));
      expect(notifier.isUnavailable('DE'), isFalse);

      notifier.markUnavailable('nl');
      expect(notifier.isUnavailable('NL'), isTrue);
      notifier.clearCountry('nl');
      expect(notifier.isUnavailable('NL'), isFalse);

      notifier
        ..markUnavailable('de')
        ..clearAll();
      expect(container.read(temporarilyUnavailableCountriesProvider), isEmpty);
    });
  });

  group('DATA_PLANE_UNREACHABLE session recovery UX', () {
    testWidgets(
      'HomeScreen shows 1-tap Smart Auto snackbar and switches target cleanly',
      (tester) async {
        final engine = FakeVpnEngine();
        final dataSource = FakeServerProfileDataSource();
        final prefs = FakeAppPreferencesRepository();
        addTearDown(engine.dispose);

        await _seedDeAndNl(dataSource);
        await prefs.setSelectedLocation(CountryTarget('DE').storageKey);

        await pumpConnectionMaterialApp(
          tester,
          const HomeScreen(),
          engine: engine,
          dataSource: dataSource,
          preferencesRepository: prefs,
        );

        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeScreen)),
        );
        expect(
          container.read(resolvedLocationTargetProvider),
          equals(CountryTarget('DE')),
        );

        engine.emit(const Connecting());
        await tester.pump();
        engine.emit(
          const Error(
            PlatformError(
              'DATA_PLANE_UNREACHABLE: loopback probe did not receive '
              'payload',
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          container
              .read(temporarilyUnavailableCountriesProvider.notifier)
              .isUnavailable('DE'),
          isTrue,
        );

        expect(find.byType(SnackBar), findsOneWidget);
        final autoAction = find.descendant(
          of: find.byType(SnackBar),
          matching: find.text('Smart Auto'),
        );
        expect(autoAction, findsOneWidget);

        await tester.tap(autoAction);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          container.read(resolvedLocationTargetProvider),
          isA<SmartAutoTarget>(),
        );
        expect(engine.startCalls, isNotEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ServersScreen dims unreachable country card and clears on sync, '
      'bearer change, or connect',
      (tester) async {
        final engine = FakeVpnEngine();
        final dataSource = FakeServerProfileDataSource();
        final prefs = FakeAppPreferencesRepository();
        final connectivity = FakeConnectivitySource();
        addTearDown(() async {
          await engine.dispose();
          await connectivity.dispose();
        });

        await _seedDeAndNl(dataSource);
        await prefs.setSelectedLocation(CountryTarget('DE').storageKey);

        await tester.pumpWidget(
          localizedApp(
            overrides: [
              vpnEngineProvider.overrideWithValue(engine),
              serverProfileRepositoryProvider.overrideWith(
                (ref) async => buildRepository(dataSource),
              ),
              appPreferencesRepositoryProvider.overrideWithValue(prefs),
              connectivitySourceProvider.overrideWithValue(connectivity),
              builtInFeedFetcherProvider.overrideWithValue((Uri uri) async {
                return const Ok<String, ConfigParseError>(
                  '$_deServerUri\n$_nlServerUri',
                );
              }),
            ],
            child: localizedMaterialApp(home: const ServersScreen()),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(ServersScreen)),
        )..read(autoReconnectProvider);
        // Wait past AutoReconnect startup baseline debounce.
        await tester.pump(const Duration(milliseconds: 500));

        // Mark Germany unreachable via DATA_PLANE_UNREACHABLE.
        engine.emit(const Connecting());
        await tester.pump();
        engine.emit(
          const Error(PlatformError('DATA_PLANE_UNREACHABLE: failed')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          container
              .read(temporarilyUnavailableCountriesProvider.notifier)
              .isUnavailable('DE'),
          isTrue,
        );
        expect(
          find.text('Temporarily unavailable on this network'),
          findsOneWidget,
        );
        expect(
          tester
              .widgetList<Opacity>(find.byType(Opacity))
              .where((o) => o.opacity == 0.55),
          hasLength(1),
        );

        // Connected clears that country.
        engine.emit(const Connected());
        await tester.pump();
        expect(
          container.read(temporarilyUnavailableCountriesProvider),
          isEmpty,
        );
        engine.emit(const Disconnected());
        await tester.pump();

        // Mark unreachable again, then verify physical bearer change clears.
        container
            .read(temporarilyUnavailableCountriesProvider.notifier)
            .markUnavailable('DE');
        await tester.pump();
        expect(
          container.read(temporarilyUnavailableCountriesProvider),
          isNotEmpty,
        );

        connectivity.emit(const <ConnectivityResult>[
          ConnectivityResult.mobile,
        ]);
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          container.read(temporarilyUnavailableCountriesProvider),
          isEmpty,
        );

        // Mark unreachable again, then verify Update Servers clears it.
        container
            .read(temporarilyUnavailableCountriesProvider.notifier)
            .markUnavailable('DE');
        await tester.pump();
        expect(
          container.read(temporarilyUnavailableCountriesProvider),
          isNotEmpty,
        );

        await container
            .read(builtInDirectorySyncControllerProvider)
            .forceSync();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          container.read(temporarilyUnavailableCountriesProvider),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
