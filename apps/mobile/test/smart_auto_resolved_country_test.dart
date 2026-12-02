// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_domain/core_domain.dart'
    show Connected, Disconnected, ServerProfile;
import 'package:core_vpn_engine/core_vpn_engine.dart'
    show
        PoolVpnEngine,
        UrlTestCandidateOrderSource,
        VpnCommandAccepted,
        VpnCommandResult;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/data/repositories/app_preferences_repository.dart'
    show FakeAppPreferencesRepository;
import 'package:mobile/core/network/network_status_provider.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart'
    show appPreferencesRepositoryProvider;
import 'package:mobile/core/providers/server_profile_repository_provider.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';
import 'package:mobile/features/connection/domain/entities/connection_location_target.dart';
import 'package:mobile/features/connection/presentation/providers/active_outbound_country_provider.dart';
import 'package:mobile/features/connection/presentation/providers/active_server_provider.dart';
import 'package:mobile/features/connection/presentation/providers/camera_permission_provider.dart';
import 'package:mobile/features/connection/presentation/providers/connection_controller_provider.dart'
    show connectionControllerProvider;
import 'package:mobile/features/connection/presentation/providers/temporarily_unavailable_countries_provider.dart';
import 'package:mobile/features/connection/presentation/screens/home_screen.dart';
import 'package:mobile/features/servers/presentation/providers/built_in_directory_sync_provider.dart';
import 'package:mobile/features/servers/presentation/screens/servers_screen.dart';
import 'package:ui_theme/ui_theme.dart';

import 'localization_test_harness.dart';

const String _uuid = '11111111-2222-3333-4444-555555555555';

Map<String, dynamic> _loadTranslations(String lang) {
  var file = File('assets/translations/$lang.json');
  if (!file.existsSync()) {
    file = File('apps/mobile/assets/translations/$lang.json');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final TestAssetLoader _bilingualLoader = TestAssetLoader(
  translations: {'en': _loadTranslations('en'), 'fa': _loadTranslations('fa')},
);

String _vlessUri({required String host, required String remark}) {
  return 'vless://$_uuid@$host:443?security=none#'
      '${Uri.encodeComponent(remark)}';
}

void _seedServer(
  FakeServerProfileDataSource dataSource, {
  required String id,
  required String remark,
  String host = 'example.com',
}) {
  dataSource.records.add(
    SavedServerRecord(
      id: id,
      sourceUri: _vlessUri(host: host, remark: remark),
      addedAt: DateTime.utc(2026, 11, 21),
    ),
  );
}

/// Records the ordered candidate countries without touching the engine.
class _StaticCandidateCountries extends SessionCandidateCountriesNotifier {
  _StaticCandidateCountries(this._codes);

  final List<String> _codes;

  @override
  List<String> build() => _codes;

  /// Production records this pool at connect time; the test seeds an already
  /// established session, so the pre-connection `Disconnected` reconcile pass
  /// must not emulate a teardown and wipe it.
  @override
  void clear() {}
}

/// A pool engine that submits a different order than it is handed, mirroring
/// `AndroidVpnEngine` when it promotes a serializable backup because the
/// primary could not be serialized.
/// Reports the submitted order only after [startPool] has actually run, the
/// same lifecycle as the real engine, so reading the order before the command
/// is issued fails the test instead of silently passing.
class _PromotingPoolEngine extends FakeVpnEngine
    implements PoolVpnEngine, UrlTestCandidateOrderSource {
  _PromotingPoolEngine({required this.submittedIds});

  final List<String> submittedIds;

  List<String> _submittedIds = const <String>[];

  @override
  List<String> get lastUrlTestCandidateIds => _submittedIds;

  @override
  Future<VpnCommandResult> startPool(
    ServerProfile primary,
    List<ServerProfile> candidates,
  ) async {
    _submittedIds = List<String>.unmodifiable(submittedIds);
    return const VpnCommandAccepted();
  }
}

/// Feeds [ActiveOutboundTagNotifier] from a test-controlled stream.
class _StreamTagNotifier extends ActiveOutboundTagNotifier {
  _StreamTagNotifier(this._source);

  final Stream<String?> _source;

  @override
  String? build() {
    final subscription = _source.listen(
      (tag) => state = tag,
      onError: (Object _) => state = null,
    );
    ref.onDispose(subscription.cancel);
    return null;
  }
}

/// A country that already failed the data-plane gate on this network.
class _DimmedCountries extends TemporarilyUnavailableCountriesNotifier {
  @override
  Map<String, DateTime> build() => <String, DateTime>{'DE': DateTime.utc(2100)};
}

/// Forces the persisted location target without a preferences round trip.
class _StaticSelectedLocation extends SelectedLocationNotifier {
  _StaticSelectedLocation(this._target);

  final ConnectionLocationTarget _target;

  @override
  ConnectionLocationTarget build() => _target;
}

Widget _app(Widget child) {
  return Builder(
    builder: (context) => MaterialApp(
      theme: BrickTheme.light(),
      darkTheme: BrickTheme.dark(),
      themeMode: ThemeMode.dark,
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      home: child,
    ),
  );
}

Future<void> _pumpScreen(
  WidgetTester tester,
  Widget child, {
  required FakeVpnEngine engine,
  required FakeServerProfileDataSource dataSource,
  required List<Object> extraOverrides,
  Locale startLocale = const Locale('en'),
}) async {
  final connectivity = FakeConnectivitySource();
  addTearDown(connectivity.dispose);

  await pumpLocalizedApp(
    tester,
    _app(child),
    assetLoader: _bilingualLoader,
    startLocale: startLocale,
    overrides: <Object>[
      vpnEngineProvider.overrideWithValue(engine),
      serverProfileRepositoryProvider.overrideWith(
        (ref) async => FakeServerProfileRepository(dataSource),
      ),
      cameraPermissionServiceProvider.overrideWithValue(
        const FakeCameraPermissionService(),
      ),
      connectivitySourceProvider.overrideWithValue(connectivity),
      builtInFeedFetcherProvider.overrideWithValue(offlineDirectoryFetcher),
      ...extraOverrides,
    ],
  );
}

/// Bounded settle: never `pumpAndSettle()` while connected or streaming.
///
/// `runAsync` lets the real stream event (`StreamController.add`) and the
/// provider notification settle before the frames are pumped.
Future<void> _tick(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

FakeServerProfileDataSource _seedCountries() {
  final dataSource = FakeServerProfileDataSource();
  for (var i = 0; i < 5; i++) {
    _seedServer(
      dataSource,
      id: 'de-$i',
      remark: '🇩🇪 Germany · Frankfurt $i',
      host: 'de$i.example.com',
    );
  }
  _seedServer(
    dataSource,
    id: 'us-ny',
    remark: '🇺🇸 United States · New York',
    host: 'ny.example.com',
  );
  _seedServer(
    dataSource,
    id: 'nl-ams',
    remark: '🇳🇱 Netherlands · Amsterdam',
    host: 'ams.example.com',
  );
  return dataSource;
}

void main() {
  group('server counts are gone from Servers and Home', () {
    testWidgets('ServersScreen renders no total badge or per-country count', (
      tester,
    ) async {
      final engine = FakeVpnEngine();
      addTearDown(engine.dispose);
      final dataSource = _seedCountries();

      await _pumpScreen(
        tester,
        const ServersScreen(),
        engine: engine,
        dataSource: dataSource,
        extraOverrides: <Object>[
          temporarilyUnavailableCountriesProvider.overrideWith(
            _DimmedCountries.new,
          ),
          unavailableCountriesClockProvider.overrideWithValue(
            () => DateTime.utc(2026, 11, 29),
          ),
        ],
      );

      // The removed total badge was a bare integer next to `Servers`.
      final numericOnlyTexts = tester
          .widgetList<Text>(find.byType(Text))
          .where((text) => RegExp(r'^\d+$').hasMatch(text.data?.trim() ?? ''));
      expect(numericOnlyTexts, isEmpty);

      // No "5 servers" / "1 server" style subtitles anywhere.
      expect(find.textContaining(RegExp(r'\b\d+ servers?\b')), findsNothing);

      // Count-free subtitles, and the dimmed state is preserved verbatim.
      expect(find.text('Available'), findsWidgets);
      expect(
        find.text('Temporarily unavailable on this network'),
        findsOneWidget,
      );

      // The spotlight no longer interpolates a count either.
      final spotlight = find.byKey(
        const ValueKey<String>('servers_active_spotlight'),
      );
      expect(spotlight, findsOneWidget);
      expect(
        find.descendant(
          of: spotlight,
          matching: find.textContaining(RegExp(r'\d+ servers?')),
        ),
        findsNothing,
      );

      // Country target spotlight is count-free after selecting a country.
      await tester.tap(find.byKey(const ValueKey<String>('country_header_US')));
      await _tick(tester);
      expect(
        find.descendant(
          of: spotlight,
          matching: find.text('Auto-selects best server'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('HomeScreen country card is count-free', (tester) async {
      final engine = FakeVpnEngine();
      addTearDown(engine.dispose);
      final dataSource = _seedCountries();

      await _pumpScreen(
        tester,
        const HomeScreen(),
        engine: engine,
        dataSource: dataSource,
        extraOverrides: <Object>[
          selectedLocationProvider.overrideWith(
            () => _StaticSelectedLocation(CountryTarget('US')),
          ),
        ],
      );

      expect(find.text('Best server in this location'), findsOneWidget);
      expect(find.textContaining(RegExp('Auto-selected')), findsNothing);
      expect(find.textContaining(RegExp(r'\b\d+ servers?\b')), findsNothing);
    });
  });

  group('Smart Auto resolved winning country', () {
    testWidgets('HomeScreen shows the winner, follows a switch, and clears on '
        'disconnect', (tester) async {
      final engine = FakeVpnEngine();
      addTearDown(engine.dispose);
      final tagController = StreamController<String?>();
      addTearDown(tagController.close);

      await _pumpScreen(
        tester,
        const HomeScreen(),
        engine: engine,
        dataSource: _seedCountries(),
        extraOverrides: <Object>[
          activeOutboundTagProvider.overrideWith(
            () => _StreamTagNotifier(tagController.stream),
          ),
          sessionCandidateCountriesProvider.overrideWith(
            () => _StaticCandidateCountries(const <String>['US', 'NL']),
          ),
        ],
      );

      // Disconnected: generic subtitle, no country claim.
      expect(find.text('Best available server'), findsOneWidget);

      engine.emit(const Connected());
      await _tick(tester);
      // Connected but no winner reported yet: still generic.
      expect(find.text('Best available server'), findsOneWidget);

      tagController.add('proxy-1');
      await _tick(tester);
      expect(find.text('Connected via 🇳🇱 Netherlands'), findsOneWidget);
      expect(find.text('Best available server'), findsNothing);

      // Live switch to the other candidate.
      tagController.add('proxy-0');
      await _tick(tester);
      expect(find.text('Connected via 🇺🇸 United States'), findsOneWidget);
      expect(find.textContaining('Netherlands'), findsNothing);

      // Disconnect clears the country immediately.
      engine.emit(const Disconnected());
      await _tick(tester);
      expect(find.textContaining('Connected via'), findsNothing);
      expect(find.text('Best available server'), findsOneWidget);
    });

    testWidgets('ServersScreen spotlight shows the resolved country', (
      tester,
    ) async {
      final engine = FakeVpnEngine();
      addTearDown(engine.dispose);
      final tagController = StreamController<String?>();
      addTearDown(tagController.close);

      await _pumpScreen(
        tester,
        const ServersScreen(),
        engine: engine,
        dataSource: _seedCountries(),
        extraOverrides: <Object>[
          activeOutboundTagProvider.overrideWith(
            () => _StreamTagNotifier(tagController.stream),
          ),
          sessionCandidateCountriesProvider.overrideWith(
            () => _StaticCandidateCountries(const <String>['US', 'NL']),
          ),
        ],
      );

      final spotlight = find.byKey(
        const ValueKey<String>('servers_active_spotlight'),
      );

      engine.emit(const Connected());
      await _tick(tester);
      tagController.add('proxy-1');
      await _tick(tester);
      expect(
        find.descendant(
          of: spotlight,
          matching: find.text('Connected via 🇳🇱 Netherlands'),
        ),
        findsOneWidget,
      );

      // The Smart Auto list card shows the same resolved country.
      expect(find.text('Connected via 🇳🇱 Netherlands'), findsWidgets);

      tagController.add('proxy-0');
      await _tick(tester);
      expect(
        find.descendant(
          of: spotlight,
          matching: find.text('Connected via 🇺🇸 United States'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('single-candidate sessions resolve without a urltest tag', (
      tester,
    ) async {
      final engine = FakeVpnEngine();
      addTearDown(engine.dispose);

      await _pumpScreen(
        tester,
        const HomeScreen(),
        engine: engine,
        dataSource: _seedCountries(),
        extraOverrides: <Object>[
          activeOutboundTagProvider.overrideWith(
            () => _StreamTagNotifier(const Stream<String?>.empty()),
          ),
          sessionCandidateCountriesProvider.overrideWith(
            () => _StaticCandidateCountries(const <String>['NL']),
          ),
        ],
      );

      engine.emit(const Connected());
      await _tick(tester);
      expect(find.text('Connected via 🇳🇱 Netherlands'), findsOneWidget);
    });

    testWidgets('Persian locale renders resolved-country subtitles, not keys', (
      tester,
    ) async {
      final engine = FakeVpnEngine();
      addTearDown(engine.dispose);
      final tagController = StreamController<String?>();
      addTearDown(tagController.close);

      await _pumpScreen(
        tester,
        const ServersScreen(),
        engine: engine,
        dataSource: _seedCountries(),
        startLocale: const Locale('fa'),
        extraOverrides: <Object>[
          activeOutboundTagProvider.overrideWith(
            () => _StreamTagNotifier(tagController.stream),
          ),
          sessionCandidateCountriesProvider.overrideWith(
            () => _StaticCandidateCountries(const <String>['US', 'NL']),
          ),
        ],
      );

      engine.emit(const Connected());
      await _tick(tester);
      tagController.add('proxy-1');
      await _tick(tester);

      expect(find.text('متصل از طریق 🇳🇱 Netherlands'), findsWidgets);
      // Neither locale may fall back to the raw lookup key.
      expect(find.text('servers.smart_auto_connected_country'), findsNothing);
      expect(find.text('servers.smart_auto_subtitle'), findsNothing);
      expect(find.text('servers.location_available'), findsNothing);
    });
  });

  group('resolvedActiveCountryCodeProvider', () {
    test('maps proxy tags through the recorded candidate order', () async {
      final tagController = StreamController<String?>();
      addTearDown(tagController.close);
      final engine = FakeVpnEngine();
      addTearDown(engine.dispose);

      final container = ProviderContainer(
        overrides: [
          vpnEngineProvider.overrideWithValue(engine),
          activeOutboundTagProvider.overrideWith(
            () => _StreamTagNotifier(tagController.stream),
          ),
          sessionCandidateCountriesProvider.overrideWith(
            () => _StaticCandidateCountries(const <String>['US', 'NL', 'ZZ']),
          ),
        ],
      );
      addTearDown(container.dispose);

      // A live listener is what keeps the graph (and therefore the tag
      // notifier's stream subscription) alive; a bare `read` per assertion
      // would rebuild it and miss every event already streamed.
      final resolved = container.listen(
        resolvedActiveCountryCodeProvider,
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(resolved.close);

      expect(container.read(sessionCandidateCountriesProvider), hasLength(3));
      expect(resolved.read(), isNull);

      engine.emit(const Connected());
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      tagController.add('proxy-1');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(resolved.read(), 'NL');

      // Out-of-range index and unknown `ZZ` never resolve to a country.
      tagController.add('proxy-9');
      await Future<void>.delayed(Duration.zero);
      expect(resolved.read(), isNull);

      tagController.add('proxy-2');
      await Future<void>.delayed(Duration.zero);
      expect(resolved.read(), isNull);

      // Not connected: even a valid tag resolves to nothing.
      engine.emit(const Disconnected());
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      tagController.add('proxy-1');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(resolved.read(), isNull);
    });
  });

  group('proxy-<i> index alignment', () {
    test(
      'records the engine-submitted order when the primary is promoted away',
      () async {
        final engine = _PromotingPoolEngine(
          submittedIds: const <String>['nl-ams', 'us-ny'],
        );
        addTearDown(engine.dispose);
        final container = ProviderContainer(
          overrides: [
            vpnEngineProvider.overrideWithValue(engine),
            serverProfileRepositoryProvider.overrideWith(
              (ref) async => FakeServerProfileRepository(_seedCountries()),
            ),
            appPreferencesRepositoryProvider.overrideWithValue(
              FakeAppPreferencesRepository(),
            ),
          ],
        );
        addTearDown(container.dispose);

        final result = await container
            .read(connectionControllerProvider.notifier)
            .connectForTarget(const SmartAutoTarget());

        expect(result, isA<VpnCommandAccepted>());
        expect(
          container.read(sessionCandidateCountriesProvider),
          equals(const <String>['NL', 'US']),
          reason:
              'proxy-<i> must map through the submitted order, '
              'not the requested one',
        );
      },
    );
  });
}
