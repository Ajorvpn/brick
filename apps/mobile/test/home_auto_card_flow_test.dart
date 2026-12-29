// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:core_domain/core_domain.dart'
    show
        Connected,
        Connecting,
        Disconnected,
        Error,
        PlatformError,
        ServerProfile;
import 'package:core_vpn_engine/core_vpn_engine.dart'
    show
        PoolVpnEngine,
        UrlTestCandidateResult,
        UrlTestResultsSource,
        VpnCommandAccepted,
        VpnCommandResult;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/network/network_status_provider.dart';
import 'package:mobile/core/presentation/widgets/launch_splash.dart';
import 'package:mobile/core/providers/server_profile_repository_provider.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';
import 'package:mobile/features/connection/presentation/providers/auto_reconnect_provider.dart';
import 'package:mobile/features/connection/presentation/screens/home_screen.dart';
import 'package:mobile/features/connection/presentation/widgets/route_radar_card.dart';
import 'package:mobile/features/connection/presentation/widgets/top_routes_card.dart';
import 'package:ui_theme/ui_theme.dart';

import 'localization_test_harness.dart';

const String _uuid = '11111111-2222-3333-4444-555555555555';

String _vlessUri(String remark) =>
    'vless://$_uuid@example.com:443?security=none#'
    '${Uri.encodeComponent(remark)}';

FakeServerProfileDataSource _seedCountries() {
  final dataSource = FakeServerProfileDataSource();
  for (final entry in const <String, String>{
    'NL': '🇳🇱 Netherlands · Amsterdam',
    'DE': '🇩🇪 Germany · Frankfurt',
    'US': '🇺🇸 United States · New York',
    'GB': '🇬🇧 United Kingdom · London',
  }.entries) {
    dataSource.records.add(
      SavedServerRecord(
        id: 'server-${entry.key}',
        sourceUri: _vlessUri(entry.value),
        addedAt: DateTime.utc(2026, 11, 21),
      ),
    );
  }
  return dataSource;
}

class _RouteTestEngine extends FakeVpnEngine
    implements UrlTestResultsSource, PoolVpnEngine {
  final StreamController<List<UrlTestCandidateResult>> _resultsController =
      StreamController<List<UrlTestCandidateResult>>.broadcast();

  @override
  Future<VpnCommandResult> startPool(
    ServerProfile primary,
    List<ServerProfile> candidates,
  ) async {
    startCalls.add(primary);
    return const VpnCommandAccepted();
  }

  @override
  Stream<List<UrlTestCandidateResult>> get urlTestResults =>
      _resultsController.stream;

  void emitResults(List<UrlTestCandidateResult> results) =>
      _resultsController.add(results);

  @override
  Future<void> dispose() async {
    await _resultsController.close();
    await super.dispose();
  }
}

Future<void> _tick(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _pumpHome(
  WidgetTester tester, {
  required _RouteTestEngine engine,
  required FakeServerProfileDataSource dataSource,
}) async {
  final connectivity = FakeConnectivitySource();
  addTearDown(connectivity.dispose);
  await pumpLocalizedApp(
    tester,
    Builder(
      builder: (context) => MaterialApp(
        theme: BrickTheme.light(),
        darkTheme: BrickTheme.dark(),
        themeMode: ThemeMode.dark,
        localizationsDelegates: context.localizationDelegates,
        supportedLocales: context.supportedLocales,
        locale: context.locale,
        home: const HomeScreen(),
      ),
    ),
    overrides: <Object>[
      vpnEngineProvider.overrideWithValue(engine),
      serverProfileRepositoryProvider.overrideWith(
        (ref) async => FakeServerProfileRepository(dataSource),
      ),
      connectivitySourceProvider.overrideWithValue(connectivity),
    ],
  );
}

void main() {
  setUpAll(initTestLocalization);

  testWidgets(
    'Home row: Top Routes, Traffic, then Proxy while disconnected; Top Routes '
    'focused on Auto connect, then Traffic 2s after green, and stays there',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);

      final engine = _RouteTestEngine();
      addTearDown(engine.dispose);
      await _pumpHome(tester, engine: engine, dataSource: _seedCountries());

      const proxyKey = ValueKey<String>('home_location_card_proxy');
      const topRoutesKey = ValueKey<String>('home_top_routes_card');
      const trafficKey = ValueKey<String>('home_session_traffic_card');

      double centerX(Key key) =>
          tester.getCenter(find.byKey(key, skipOffstage: false)).dx;
      double leftX(Key key) =>
          tester.getTopLeft(find.byKey(key, skipOffstage: false)).dx;
      const center = 206.0;

      // Fresh disconnected Home shows Top Routes first, then Traffic, then
      // the simple Proxy placeholder card.
      expect(find.byKey(topRoutesKey), findsOneWidget);
      expect(find.byKey(trafficKey), findsOneWidget);
      expect(find.byKey(proxyKey, skipOffstage: false), findsOneWidget);
      expect(find.text('PROXY SHARING', skipOffstage: false), findsOneWidget);
      expect(
        find.text('Connect VPN first', skipOffstage: false),
        findsOneWidget,
      );
      expect(leftX(topRoutesKey), lessThan(leftX(trafficKey)));
      expect(leftX(trafficKey), lessThan(leftX(proxyKey)));
      expect((centerX(topRoutesKey) - center).abs(), lessThan(2));
      // Idle traffic card must stay neutral, never green, when disconnected.
      Color trafficBadgeColor() => tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('session_traffic_badge')),
          )
          .style!
          .color!;
      expect(trafficBadgeColor(), BrickSemanticColors.dark.textMuted);
      // Reopening the app must not dump every saved location into the row.
      expect(
        find.byKey(const ValueKey<String>('home_location_card_DE')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('home_location_card_GB')),
        findsNothing,
      );

      // Tap Connect: Top Routes joins the row as the first card and takes
      // focus; Traffic moves to second and Proxy to third.
      await tester.tap(
        find.byKey(const ValueKey<String>('home_connect_toggle_button')),
      );
      await tester.pump();
      engine.emit(const Connecting());
      await _tick(tester);
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(topRoutesKey), findsOneWidget);
      expect(find.byKey(proxyKey, skipOffstage: false), findsOneWidget);
      expect(leftX(topRoutesKey), lessThan(leftX(trafficKey)));
      expect(leftX(trafficKey), lessThan(leftX(proxyKey)));
      expect((centerX(topRoutesKey) - center).abs(), lessThan(2));

      // Top Routes uses the same neutral surface as the other cards while the
      // session is not connected.
      Color topRoutesAccent() => tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('home_top_routes_badge')),
          )
          .style!
          .color!;

      expect(topRoutesAccent(), BrickSemanticColors.dark.textMuted);
      final topRoutesSurface = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey<String>('home_top_routes_surface')),
      );
      final topRoutesBox = topRoutesSurface.decoration as BoxDecoration;
      expect(topRoutesBox.border, isNot(BrickStateVisual.connecting.gradient));
      expect(
        (topRoutesBox.gradient! as LinearGradient).colors.first,
        Color.lerp(
          BrickSemanticColors.dark.surface,
          BrickSemanticColors.dark.textMuted,
          0.10,
        ),
      );
      // Pending routes show the waiting marker, not a fake 0ms latency.
      expect(
        find.descendant(
          of: find.byKey(topRoutesKey),
          matching: find.text('···'),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: find.byKey(topRoutesKey),
          matching: find.text('0ms'),
        ),
        findsNothing,
      );
      expect(trafficBadgeColor(), BrickSemanticColors.dark.textMuted);

      // Connected keeps Traffic second (after Top Routes), with Proxy third,
      // and Top Routes holds focus for 2 seconds after the session turns green.
      engine.emit(const Connected());
      await _tick(tester);
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(trafficKey), findsOneWidget);
      expect(find.byKey(proxyKey, skipOffstage: false), findsOneWidget);
      expect(leftX(topRoutesKey), lessThan(leftX(trafficKey)));
      expect(leftX(trafficKey), lessThan(leftX(proxyKey)));
      expect((centerX(topRoutesKey) - center).abs(), lessThan(2));
      expect(trafficBadgeColor(), BrickSemanticColors.dark.stateConnected);
      // Connected wears the same green accent as Traffic even while a slow
      // candidate is still being tested (the accent fades in over 480ms).
      await tester.pump(const Duration(milliseconds: 500));
      expect(topRoutesAccent(), BrickSemanticColors.dark.stateConnected);

      // Route tests finishing early must NOT move focus before green + 2s.
      engine.emitResults(const <UrlTestCandidateResult>[
        UrlTestCandidateResult(
          tag: 'proxy-0',
          delayMs: 120,
          testedAtSeconds: 1,
        ),
        UrlTestCandidateResult(tag: 'proxy-1', delayMs: 80, testedAtSeconds: 1),
        UrlTestCandidateResult(
          tag: 'proxy-2',
          delayMs: 200,
          testedAtSeconds: 1,
        ),
        // 4th saved country (GB) is the slowest, so it must stay off the row.
        UrlTestCandidateResult(
          tag: 'proxy-3',
          delayMs: 400,
          testedAtSeconds: 1,
        ),
      ]);
      await _tick(tester);
      await tester.pump(const Duration(milliseconds: 900));
      expect((centerX(topRoutesKey) - center).abs(), lessThan(2));
      // Test finished and session connected: the card stays green.
      expect(topRoutesAccent(), BrickSemanticColors.dark.stateConnected);

      // After the 2-second hold from Connected the row glides to Traffic.
      await tester.pump(const Duration(milliseconds: 700));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect((centerX(trafficKey) - center).abs(), lessThan(2));

      // Suggested routes follow the Proxy card, fastest first. Unranked saved
      // countries stay hidden.
      expect(
        find.byKey(
          const ValueKey<String>('home_location_card_GB'),
          skipOffstage: false,
        ),
        findsNothing,
      );
      expect(
        leftX(proxyKey),
        lessThan(leftX(const ValueKey<String>('home_location_card_DE'))),
      );

      // It stays on Traffic and does not jump back.
      await tester.pump(const Duration(seconds: 2));
      expect((centerX(trafficKey) - center).abs(), lessThan(2));

      // The ranked routes are real cards the user can swipe to, fastest first:
      // DE (80ms), NL (120ms), US (200ms).
      await tester.drag(
        find.byKey(const ValueKey<String>('home_location_slot_carousel')),
        const Offset(-720, 0),
      );
      await tester.pump(const Duration(milliseconds: 500));
      final deCard = find.byKey(
        const ValueKey<String>('home_location_card_DE'),
      );
      final nlCard = find.byKey(
        const ValueKey<String>('home_location_card_NL'),
      );
      final usCard = find.byKey(
        const ValueKey<String>('home_location_card_US'),
      );
      expect(deCard, findsOneWidget);
      expect(nlCard, findsOneWidget);
      expect(usCard, findsOneWidget);
      expect(
        tester.getTopLeft(deCard).dx,
        lessThan(tester.getTopLeft(nlCard).dx),
      );
      expect(
        tester.getTopLeft(nlCard).dx,
        lessThan(tester.getTopLeft(usCard).dx),
      );
      expect(
        find.byKey(
          const ValueKey<String>('home_location_card_GB'),
          skipOffstage: false,
        ),
        findsNothing,
      );

      // Disconnect removes the country cards and keeps Top Routes first and
      // focused, then Traffic, then Proxy.
      engine.emit(const Disconnected());
      await _tick(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(topRoutesKey), findsOneWidget);
      expect(leftX(topRoutesKey), lessThan(leftX(trafficKey)));
      expect(leftX(trafficKey), lessThan(leftX(proxyKey)));
      expect((centerX(topRoutesKey) - center).abs(), lessThan(2));
      // Disconnected rows keep Top Routes, Traffic, and Proxy: the selected
      // and suggested country cards leave with the session.
      expect(
        find.byKey(
          const ValueKey<String>('home_location_card_DE'),
          skipOffstage: false,
        ),
        findsNothing,
      );
      expect(
        find.byKey(
          const ValueKey<String>('home_location_card_NL'),
          skipOffstage: false,
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Initial Auto connect error keeps red background and does not auto-retry',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);

      final engine = _RouteTestEngine();
      addTearDown(engine.dispose);
      await _pumpHome(tester, engine: engine, dataSource: _seedCountries());
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen)),
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('home_connect_toggle_button')),
      );
      await tester.pump();
      engine.emit(const Connecting());
      await _tick(tester);
      engine.emit(const Error(PlatformError('DATA_PLANE_UNREACHABLE: failed')));
      await _tick(tester);
      await tester.pump(const Duration(milliseconds: 600));

      final orb = tester.widget<BrickPowerDial>(
        find.byKey(const ValueKey<String>('home_connect_toggle_button')),
      );
      expect(orb.state, BrickOrbState.error);

      final glow = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey<String>('home_atmosphere_glow')),
      );
      final gradient =
          (glow.decoration as BoxDecoration).gradient! as RadialGradient;
      final errorGlow = gradient.colors.first;
      final expectedGlow = BrickStateVisual.danger.glow.withValues(alpha: 0.20);
      expect(errorGlow.r, closeTo(expectedGlow.r, 0.01));
      expect(errorGlow.g, closeTo(expectedGlow.g, 0.01));
      expect(errorGlow.b, closeTo(expectedGlow.b, 0.01));
      expect(errorGlow.a, closeTo(expectedGlow.a, 0.01));

      // The failed initial connect must not become a yellow retry loop and
      // connect by itself minutes later.
      await tester.pump(const Duration(seconds: 3));
      expect(engine.startCalls.length, equals(1));
      expect(container.read(autoReconnectProvider), isA<AutoReconnectIdle>());
      expect(
        tester
            .widget<BrickPowerDial>(
              find.byKey(const ValueKey<String>('home_connect_toggle_button')),
            )
            .state,
        BrickOrbState.error,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Top Routes pins the selected country and marks a faster alternative',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.reset);

      await pumpLocalizedApp(
        tester,
        Builder(
          builder: (context) => MaterialApp(
            theme: BrickTheme.dark(),
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.1)),
              child: child!,
            ),
            home: const Scaffold(
              body: Center(
                child: SizedBox(
                  width: 187,
                  height: 212,
                  child: BrickTopRoutesCard(
                    selectedCountryCode: 'NL',
                    candidates: <RouteRadarCandidate>[
                      RouteRadarCandidate(
                        countryCode: 'DE',
                        countryName: 'Germany',
                        delayMs: 80,
                        testedAtSeconds: 1,
                      ),
                      RouteRadarCandidate(
                        countryCode: 'NL',
                        countryName: 'Netherlands',
                        delayMs: 120,
                        testedAtSeconds: 1,
                      ),
                      RouteRadarCandidate(
                        countryCode: 'US',
                        countryName: 'United States',
                        delayMs: 200,
                        testedAtSeconds: 1,
                      ),
                      RouteRadarCandidate(
                        countryCode: 'GB',
                        countryName: 'United Kingdom',
                        delayMs: 240,
                        testedAtSeconds: 1,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey<String>('home_top_route_selected')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('home_top_route_faster')),
        findsOneWidget,
      );
      expect(find.text('Selected'), findsOneWidget);
      expect(find.text('Faster'), findsOneWidget);
      final nlTop = tester
          .getTopLeft(
            find.byKey(const ValueKey<String>('home_top_route_row_NL')),
          )
          .dy;
      final deTop = tester
          .getTopLeft(
            find.byKey(const ValueKey<String>('home_top_route_row_DE')),
          )
          .dy;
      expect(nlTop, lessThan(deTop));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('LaunchSplash renders the new brick-shield loading screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(412, 915);
    addTearDown(tester.view.reset);

    await pumpLocalizedApp(
      tester,
      Builder(
        builder: (context) => MaterialApp(
          theme: BrickTheme.dark(),
          localizationsDelegates: context.localizationDelegates,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          home: const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: LaunchSplash(),
          ),
        ),
      ),
    );

    expect(find.text('BRICK VPN'), findsOneWidget);
    expect(find.text('Loading...'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
