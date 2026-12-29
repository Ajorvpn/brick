// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core_domain/core_domain.dart'
    show Connected, Disconnected, Error, PlatformError;
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/data/repositories/app_preferences_repository.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';
import 'package:mobile/features/connection/presentation/screens/home_screen.dart';
import 'package:mobile/main.dart';
import 'package:ui_theme/ui_theme.dart' show BrickOrbState, BrickPowerDial;

import 'localization_test_harness.dart';

/// The state currently driving the Home power dial — Home's single status
/// surface now that the heading carries no status pill.
BrickOrbState _orbState(WidgetTester tester) {
  return tester.widget<BrickPowerDial>(find.byType(BrickPowerDial)).state;
}

/// Simulates the app transitioning into the background / paused state,
/// respecting Flutter's lifecycle state machine:
/// `resumed -> inactive -> hidden -> paused`.
void _simulateAppPaused(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
}

/// Simulates the app returning to the foreground / resumed state,
/// respecting Flutter's lifecycle state machine:
/// `paused -> hidden -> inactive -> resumed`.
void _simulateAppResumed(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

/// Pumps exactly one bounded frame pair instead of `pumpAndSettle()`.
///
/// The redesigned `HomeScreen` intentionally keeps repeating tickers running
/// (`BrickPowerDial` breathing/rotation, `_HomeBeaconIcon` pulse) whenever a
/// tunnel is active or transitioning, so `pumpAndSettle()` can never settle
/// there — it throws after its timeout. Bounded pumps advance the state
/// machine deterministically without waiting for animations to stop.
Future<void> _settleAnimated(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// `pumpConnectionMaterialApp`/`pumpConnectionApp` with bounded pumps.
///
/// The localization harness ends in `pumpAndSettle()`, which deadlocks against
/// the connected orb tickers. The overrides below mirror the harness exactly;
/// only the pump strategy differs, so every lifecycle assertion is unchanged.
Future<void> _pumpBoundedHome(
  WidgetTester tester,
  Widget app, {
  required FakeVpnEngine engine,
  FakeServerProfileDataSource? dataSource,
  AppPreferencesRepository? preferencesRepository,
  bool withRouter = false,
}) async {
  await tester.pumpWidget(
    localizedApp(
      overrides: <Object>[
        vpnEngineProvider.overrideWithValue(engine),
        ...repositoryOverride(dataSource),
        if (preferencesRepository != null)
          appPreferencesRepositoryProvider.overrideWithValue(
            preferencesRepository,
          ),
      ],
      child: withRouter ? app : localizedMaterialApp(home: app),
    ),
  );
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await _settleAnimated(tester);
}

void main() {
  setUpAll(initTestLocalization);

  group('AppLifecycleListener & Native State Resync (P4-T1)', () {
    testWidgets('silent native disconnect while paused reconciles on resume', (
      tester,
    ) async {
      final engine = FakeVpnEngine();
      final dataSource = FakeServerProfileDataSource();
      addTearDown(engine.dispose);

      // 1. Initial state is Connected.
      engine.emit(const Connected());

      await _pumpBoundedHome(
        tester,
        const HomeScreen(),
        engine: engine,
        dataSource: dataSource,
      );

      expect(_orbState(tester), BrickOrbState.connected);

      // 2. Simulate OS suspending the app (going to background/paused).
      _simulateAppPaused(tester);
      await tester.pump();

      // 3. Silently drop the native VPN while suspended (no stream event
      // emitted because the EventChannel was suspended/missed).
      engine.lastState = const Disconnected();

      // The dial must still read Connected while paused (VM was suspended).
      expect(_orbState(tester), BrickOrbState.connected);

      // 4. Simulate app returning to foreground (resumed).
      _simulateAppResumed(tester);

      // Allow microtasks and stream events from getStatus() to resolve.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await _settleAnimated(tester);

      // 5. The tunnel is reconciled to Disconnected without user input and
      // auto-reconnect arms on the drop, so the dial reads Reconnecting.
      expect(_orbState(tester), BrickOrbState.reconnecting);
    });

    testWidgets(
      'silent native connect while paused is reconciled immediately on resume',
      (tester) async {
        final engine = FakeVpnEngine();
        final dataSource = FakeServerProfileDataSource();
        addTearDown(engine.dispose);

        // 1. Initial state is Disconnected.
        engine.emit(const Disconnected());

        await _pumpBoundedHome(
          tester,
          const HomeScreen(),
          engine: engine,
          dataSource: dataSource,
        );

        expect(_orbState(tester), BrickOrbState.disconnected);

        // 2. Simulate app going to background.
        _simulateAppPaused(tester);
        await tester.pump();

        // 3. Native VPN connects in background without Dart event stream.
        engine.lastState = const Connected();

        // 4. Simulate app returning to foreground.
        _simulateAppResumed(tester);

        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await _settleAnimated(tester);

        // 5. Assert dial reconciled to Connected.
        expect(_orbState(tester), BrickOrbState.connected);
      },
    );

    testWidgets(
      'cold start probes getStatus immediately and shows Connected if tunnel '
      'was running',
      (tester) async {
        final engine = FakeVpnEngine();
        final dataSource = FakeServerProfileDataSource();
        addTearDown(engine.dispose);

        // Native engine is already running before Flutter VM started.
        engine.lastState = const Connected();

        await _pumpBoundedHome(
          tester,
          const HomeScreen(),
          engine: engine,
          dataSource: dataSource,
        );

        expect(_orbState(tester), BrickOrbState.connected);
      },
    );

    testWidgets(
      'silent native error while paused is reconciled to connection error upon '
      'resume',
      (tester) async {
        final engine = FakeVpnEngine();
        final dataSource = FakeServerProfileDataSource();
        addTearDown(engine.dispose);

        engine.emit(const Connected());

        await _pumpBoundedHome(
          tester,
          const HomeScreen(),
          engine: engine,
          dataSource: dataSource,
        );

        expect(_orbState(tester), BrickOrbState.connected);

        _simulateAppPaused(tester);
        await tester.pump();

        // Native engine encountered an error while app was suspended
        engine.lastState = const Error(PlatformError('Tunnel killed by OS'));

        _simulateAppResumed(tester);

        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await _settleAnimated(tester);

        // Engine reports the localized connection error; auto-reconnect is
        // armed on the drop, so the dial reads Reconnecting.
        expect(_orbState(tester), BrickOrbState.reconnecting);
      },
    );

    testWidgets(
      'observer initialized at app root (MyApp) reconciles native state on '
      'resume',
      (tester) async {
        final engine = FakeVpnEngine();
        final dataSource = FakeServerProfileDataSource();
        addTearDown(engine.dispose);

        engine.emit(const Connected());

        // Pump full MyApp root
        await _pumpBoundedHome(
          tester,
          const MyApp(),
          engine: engine,
          dataSource: dataSource,
          withRouter: true,
        );

        expect(_orbState(tester), BrickOrbState.connected);

        _simulateAppPaused(tester);
        await tester.pump();

        engine.lastState = const Disconnected();

        _simulateAppResumed(tester);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await _settleAnimated(tester);

        expect(_orbState(tester), BrickOrbState.reconnecting);
      },
    );
  });
}
