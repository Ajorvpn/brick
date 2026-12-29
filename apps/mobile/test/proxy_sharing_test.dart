// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core_domain/core_domain.dart' show Connected;
import 'package:core_vpn_engine/core_vpn_engine.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/data/repositories/app_preferences_repository.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';
import 'package:mobile/features/connection/presentation/providers/proxy_sharing_provider.dart';
import 'package:mobile/features/connection/presentation/widgets/proxy_sharing_card.dart';
import 'package:ui_theme/ui_theme.dart' show BrickSemanticColors;

import 'localization_test_harness.dart';

/// Engine that records every proxy-sharing config and can reject specific
/// ones, mirroring a native reload refusal (e.g. port already in use).
class _RecordingProxyEngine extends FakeVpnEngine
    implements ProxySharingEngine {
  _RecordingProxyEngine({this.rejectEnabled = false, this.rejectPort});

  final bool rejectEnabled;
  final int? rejectPort;
  final List<ProxySharingConfig> applied = <ProxySharingConfig>[];
  ProxySharingConfig _config = const ProxySharingConfig();

  ProxySharingConfig get lastProxySharingConfig => _config;

  @override
  Future<bool> setProxySharing(ProxySharingConfig config) async {
    applied.add(config);
    if (rejectEnabled && config.enabled) return false;
    if (rejectPort != null && config.enabled && config.port == rejectPort) {
      return false;
    }
    _config = config;
    return true;
  }
}

ProviderContainer _container({
  required FakeAppPreferencesRepository prefs,
  VpnEngine? engine,
}) {
  final container = ProviderContainer(
    overrides: <Object>[
      appPreferencesRepositoryProvider.overrideWithValue(prefs),
      if (engine != null) vpnEngineProvider.overrideWithValue(engine),
    ].cast(),
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> _pumpCard(
  WidgetTester tester, {
  required FakeVpnEngine engine,
  required FakeAppPreferencesRepository prefs,
  String? lanIp = '192.168.1.42',
}) async {
  await pumpLocalizedApp(
    tester,
    localizedMaterialApp(
      home: const Scaffold(
        body: Center(
          child: SizedBox(
            width: 212,
            height: 212,
            child: BrickProxySharingCard(),
          ),
        ),
      ),
    ),
    overrides: <Object>[
      vpnEngineProvider.overrideWithValue(engine),
      appPreferencesRepositoryProvider.overrideWithValue(prefs),
      lanIpv4AddressProvider.overrideWith((ref) async => lanIp),
    ],
  );
}

void main() {
  setUpAll(initTestLocalization);

  group('generateProxySharingPassword', () {
    test('produces a 12-character unambiguous password', () {
      final password = generateProxySharingPassword();
      expect(password.length, kProxySharingPasswordLength);
      expect(RegExp(r'^[A-HJ-NP-Za-km-z2-9]+$').hasMatch(password), isTrue);
      expect(password, isNot(generateProxySharingPassword()));
    });
  });

  group('proxySharingAddress', () {
    const state = ProxySharingState(
      enabled: true,
      allowLan: true,
      password: 'k7Xm2Qp9',
    );

    test('uses loopback while disconnected or LAN is off', () {
      expect(
        proxySharingAddress(connected: false, state: state, lanIp: '10.0.0.5'),
        '127.0.0.1:10808',
      );
      expect(
        proxySharingAddress(
          connected: true,
          state: state.copyWith(allowLan: false),
          lanIp: '10.0.0.5',
        ),
        '127.0.0.1:10808',
      );
    });

    test('uses the LAN address when live on the LAN', () {
      expect(
        proxySharingAddress(connected: true, state: state, lanIp: '10.0.0.5'),
        '10.0.0.5:10808',
      );
      expect(
        proxySharingAddress(connected: true, state: state, lanIp: null),
        '0.0.0.0:10808',
      );
    });
  });

  group('ProxySharingController', () {
    test('generates and persists a password, then pushes the config', () async {
      final prefs = FakeAppPreferencesRepository(
        initialProxySharingEnabled: true,
        initialProxySharingPort: 10809,
        initialProxySharingAllowLan: true,
      );
      final container = _container(prefs: prefs);
      final controller = container.read(
        proxySharingControllerProvider.notifier,
      );
      final initial = container.read(proxySharingControllerProvider);
      expect(initial.enabled, isTrue);
      expect(initial.port, 10809);
      expect(initial.allowLan, isTrue);
      expect(initial.requireAuth, isTrue);
      expect(initial.password, isEmpty);

      await controller.ensureReady();

      final state = container.read(proxySharingControllerProvider);
      expect(state.passwordReady, isTrue);
      expect(state.password.length, kProxySharingPasswordLength);
      expect(await prefs.getProxySharingPassword(), state.password);
      final engine = container.read(vpnEngineProvider) as MockVpnEngine;
      expect(engine.lastProxySharingConfig.enabled, isTrue);
      expect(engine.lastProxySharingConfig.port, 10809);
      expect(engine.lastProxySharingConfig.allowLan, isTrue);
      expect(engine.lastProxySharingConfig.requireAuth, isTrue);
      expect(engine.lastProxySharingConfig.password, state.password);
    });

    test('loads a stored password instead of generating a new one', () async {
      final prefs = FakeAppPreferencesRepository(
        initialProxySharingPassword: 'StoredPass12',
      );
      final container = _container(prefs: prefs);
      final controller = container.read(
        proxySharingControllerProvider.notifier,
      );

      await controller.ensureReady();

      expect(
        container.read(proxySharingControllerProvider).password,
        'StoredPass12',
      );
      expect(await prefs.getProxySharingPassword(), 'StoredPass12');
    });

    test('setEnabled persists and pushes to the engine', () async {
      final prefs = FakeAppPreferencesRepository();
      final engine = _RecordingProxyEngine();
      final container = _container(prefs: prefs, engine: engine);
      final controller = container.read(
        proxySharingControllerProvider.notifier,
      );
      await controller.ensureReady();

      final ok = await controller.setEnabled(enabled: true);

      expect(ok, isTrue);
      expect(prefs.isProxySharingEnabled(), isTrue);
      expect(container.read(proxySharingControllerProvider).enabled, isTrue);
      expect(engine.lastProxySharingConfig.enabled, isTrue);
    });

    test(
      'reverts to the last accepted config when the engine rejects',
      () async {
        final prefs = FakeAppPreferencesRepository();
        final engine = _RecordingProxyEngine(rejectEnabled: true);
        final container = _container(prefs: prefs, engine: engine);
        final controller = container.read(
          proxySharingControllerProvider.notifier,
        );
        await controller.ensureReady();

        final ok = await controller.setEnabled(enabled: true);

        expect(ok, isFalse);
        final state = container.read(proxySharingControllerProvider);
        expect(state.enabled, isFalse);
        expect(state.applyError, ProxySharingApplyError.failed);
        expect(prefs.isProxySharingEnabled(), isFalse);
      },
    );

    test('setAllowLan persists and pushes to the engine', () async {
      final prefs = FakeAppPreferencesRepository(
        initialProxySharingEnabled: true,
      );
      final engine = _RecordingProxyEngine();
      final container = _container(prefs: prefs, engine: engine);
      final controller = container.read(
        proxySharingControllerProvider.notifier,
      );
      await controller.ensureReady();

      final ok = await controller.setAllowLan(allowLan: true);

      expect(ok, isTrue);
      expect(prefs.isProxySharingAllowLan(), isTrue);
      expect(engine.lastProxySharingConfig.allowLan, isTrue);
      expect(engine.lastProxySharingConfig.enabled, isTrue);
    });

    test('setPort clamps the range and debounces the engine apply', () async {
      final prefs = FakeAppPreferencesRepository(
        initialProxySharingEnabled: true,
      );
      final engine = _RecordingProxyEngine();
      final container = _container(prefs: prefs, engine: engine);
      final controller = container.read(
        proxySharingControllerProvider.notifier,
      );
      await controller.ensureReady();
      final callsBefore = engine.applied.length;

      await controller.setPort(80);
      expect(container.read(proxySharingControllerProvider).port, 1024);
      expect(prefs.getProxySharingPort(), 1024);

      await controller.setPort(10809);
      await controller.setPort(10810);
      // Debounced: nothing reached the engine yet.
      expect(engine.applied.length, callsBefore);

      await Future<void>.delayed(
        ProxySharingController.applyDebounce + const Duration(milliseconds: 80),
      );

      expect(engine.applied.length, callsBefore + 1);
      expect(engine.lastProxySharingConfig.port, 10810);
    });

    test('setRequireAuth persists and pushes to the engine', () async {
      final prefs = FakeAppPreferencesRepository(
        initialProxySharingEnabled: true,
        initialProxySharingAllowLan: true,
        initialProxySharingPassword: 'k7Xm2Qp9',
      );
      final engine = _RecordingProxyEngine();
      final container = _container(prefs: prefs, engine: engine);
      final controller = container.read(
        proxySharingControllerProvider.notifier,
      );
      await controller.ensureReady();

      final ok = await controller.setRequireAuth(requireAuth: false);

      expect(ok, isTrue);
      expect(prefs.isProxySharingRequireAuth(), isFalse);
      final state = container.read(proxySharingControllerProvider);
      expect(state.requireAuth, isFalse);
      // LAN stays exposed without credentials once auth is off.
      expect(state.exposesLan, isTrue);
      expect(state.exposesLanWithAuth, isFalse);
      expect(engine.lastProxySharingConfig.requireAuth, isFalse);
      expect(engine.lastProxySharingConfig.exposesLan, isTrue);
    });

    test('setUsername updates, persists and applies after debounce', () async {
      final prefs = FakeAppPreferencesRepository(
        initialProxySharingEnabled: true,
        initialProxySharingAllowLan: true,
        initialProxySharingPassword: 'k7Xm2Qp9',
      );
      final engine = _RecordingProxyEngine();
      final container = _container(prefs: prefs, engine: engine);
      final controller = container.read(
        proxySharingControllerProvider.notifier,
      );
      await controller.ensureReady();
      final callsBefore = engine.applied.length;

      await controller.setUsername('  amir  ');

      expect(container.read(proxySharingControllerProvider).username, 'amir');
      expect(prefs.getProxySharingUsername(), 'amir');
      expect(engine.applied.length, callsBefore);

      await Future<void>.delayed(
        ProxySharingController.applyDebounce + const Duration(milliseconds: 80),
      );

      expect(engine.applied.length, callsBefore + 1);
      expect(engine.lastProxySharingConfig.username, 'amir');
    });

    test('setPassword updates, persists and applies after debounce', () async {
      final prefs = FakeAppPreferencesRepository(
        initialProxySharingEnabled: true,
        initialProxySharingAllowLan: true,
        initialProxySharingPassword: 'k7Xm2Qp9',
      );
      final engine = _RecordingProxyEngine();
      final container = _container(prefs: prefs, engine: engine);
      final controller = container.read(
        proxySharingControllerProvider.notifier,
      );
      await controller.ensureReady();
      final callsBefore = engine.applied.length;

      await controller.setPassword('NewPass123');

      expect(
        container.read(proxySharingControllerProvider).password,
        'NewPass123',
      );
      expect(await prefs.getProxySharingPassword(), 'NewPass123');
      expect(engine.applied.length, callsBefore);

      await Future<void>.delayed(
        ProxySharingController.applyDebounce + const Duration(milliseconds: 80),
      );

      expect(engine.applied.length, callsBefore + 1);
      expect(engine.lastProxySharingConfig.password, 'NewPass123');
    });

    test('blank username and password edits are ignored', () async {
      final prefs = FakeAppPreferencesRepository(
        initialProxySharingPassword: 'StoredPass12',
      );
      final container = _container(prefs: prefs);
      final controller = container.read(
        proxySharingControllerProvider.notifier,
      );
      await controller.ensureReady();

      await controller.setUsername('   ');
      await controller.setPassword('   ');

      final state = container.read(proxySharingControllerProvider);
      expect(state.username, 'brick');
      expect(state.password, 'StoredPass12');
      expect(prefs.getProxySharingUsername(), 'brick');
      expect(await prefs.getProxySharingPassword(), 'StoredPass12');
    });

    test('regeneratePassword replaces and persists the password', () async {
      final prefs = FakeAppPreferencesRepository(
        initialProxySharingPassword: 'StoredPass12',
      );
      final container = _container(prefs: prefs);
      final controller = container.read(
        proxySharingControllerProvider.notifier,
      );
      await controller.ensureReady();

      await controller.regeneratePassword();

      final state = container.read(proxySharingControllerProvider);
      expect(state.password, isNot('StoredPass12'));
      expect(state.password.length, kProxySharingPasswordLength);
      expect(await prefs.getProxySharingPassword(), state.password);
    });
  });

  group('BrickProxySharingCard', () {
    testWidgets('shows the disconnected state with a muted VPN off pill', (
      tester,
    ) async {
      final engine = FakeVpnEngine();
      addTearDown(engine.dispose);
      await _pumpCard(
        tester,
        engine: engine,
        prefs: FakeAppPreferencesRepository(),
      );

      expect(find.text('PROXY SHARING'), findsOneWidget);
      expect(find.text('OFF'), findsOneWidget);
      expect(find.text('Connect VPN first'), findsOneWidget);
      expect(find.text('Proxy runs while the VPN is on'), findsOneWidget);
      expect(find.text('VPN off'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('home_proxy_sharing_address')),
        findsNothing,
      );
    });

    testWidgets('connected + off shows Turn on, which shares on loopback', (
      tester,
    ) async {
      final engine = FakeVpnEngine()..lastState = const Connected();
      addTearDown(engine.dispose);
      final prefs = FakeAppPreferencesRepository();
      await _pumpCard(tester, engine: engine, prefs: prefs);

      expect(find.text('Share this VPN'), findsOneWidget);
      expect(find.text('Turn on'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('home_proxy_sharing_turn_on')),
      );
      await tester.pumpAndSettle();

      expect(find.text('127.0.0.1:10808'), findsOneWidget);
      expect(find.text('SOCKS5 · HTTP'), findsOneWidget);
      expect(find.text('ACTIVE'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('Manage'), findsOneWidget);
      expect(prefs.isProxySharingEnabled(), isTrue);
    });

    testWidgets('LAN sharing shows the LAN address and auth caption', (
      tester,
    ) async {
      final engine = FakeVpnEngine()..lastState = const Connected();
      addTearDown(engine.dispose);
      await _pumpCard(
        tester,
        engine: engine,
        prefs: FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingAllowLan: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        ),
      );

      expect(find.text('192.168.1.42:10808'), findsOneWidget);
      expect(find.text('SOCKS5 · HTTP · AUTH'), findsOneWidget);
      expect(find.text('LAN'), findsOneWidget);
    });

    testWidgets('LAN sharing without auth shows the address without AUTH', (
      tester,
    ) async {
      final engine = FakeVpnEngine()..lastState = const Connected();
      addTearDown(engine.dispose);
      await _pumpCard(
        tester,
        engine: engine,
        prefs: FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingAllowLan: true,
          initialProxySharingRequireAuth: false,
          initialProxySharingPassword: 'k7Xm2Qp9',
        ),
      );

      expect(find.text('192.168.1.42:10808'), findsOneWidget);
      expect(find.text('SOCKS5 · HTTP'), findsOneWidget);
      expect(find.text('SOCKS5 · HTTP · AUTH'), findsNothing);
      expect(find.text('LAN'), findsOneWidget);
    });

    testWidgets('tapping the card opens the management sheet', (tester) async {
      final engine = FakeVpnEngine()..lastState = const Connected();
      addTearDown(engine.dispose);
      await _pumpCard(
        tester,
        engine: engine,
        prefs: FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        ),
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('home_proxy_sharing_tap')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_sheet')),
        findsOneWidget,
      );
      expect(find.text('Proxy Sharing'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_sheet_address')),
        findsOneWidget,
      );
    });
  });

  group('ProxySharingSheet', () {
    Future<void> openSheet(
      WidgetTester tester, {
      required FakeVpnEngine engine,
      required FakeAppPreferencesRepository prefs,
    }) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);
      await _pumpCard(tester, engine: engine, prefs: prefs);
      await tester.tap(
        find.byKey(const ValueKey<String>('home_proxy_sharing_tap')),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Allow LAN reveals the warning and credentials; Done closes', (
      tester,
    ) async {
      final engine = FakeVpnEngine()..lastState = const Connected();
      addTearDown(engine.dispose);
      final prefs = FakeAppPreferencesRepository(
        initialProxySharingEnabled: true,
        initialProxySharingPassword: 'k7Xm2Qp9',
      );
      await openSheet(tester, engine: engine, prefs: prefs);

      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_lan_warning')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_credentials')),
        findsNothing,
      );

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey<String>('proxy_sharing_lan_row')),
          matching: find.byType(Switch),
        ),
      );
      await tester.pumpAndSettle();

      expect(prefs.isProxySharingAllowLan(), isTrue);
      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_lan_warning')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_credentials')),
        findsOneWidget,
      );
      // Both the card behind the sheet and the sheet itself show the address.
      expect(find.text('192.168.1.42:10808'), findsWidgets);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('proxy_sharing_sheet_address')),
            )
            .data,
        '192.168.1.42:10808',
      );
      expect(find.text('brick'), findsOneWidget);
      expect(find.text('k7Xm2Qp9'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('proxy_sharing_regenerate')),
      );
      await tester.pumpAndSettle();
      expect(find.text('k7Xm2Qp9'), findsNothing);
      expect(find.text('New password generated'), findsOneWidget);

      final done = find.byKey(const ValueKey<String>('proxy_sharing_done'));
      await tester.ensureVisible(done);
      await tester.pumpAndSettle();
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_sheet')),
        findsNothing,
      );
    });

    testWidgets('live sheet wears the state accent and the ink Done capsule', (
      tester,
    ) async {
      final engine = FakeVpnEngine()..lastState = const Connected();
      addTearDown(engine.dispose);
      await openSheet(
        tester,
        engine: engine,
        prefs: FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        ),
      );

      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('proxy_sharing_status')),
            )
            .data,
        'Sharing on this phone',
      );
      expect(find.text('SOCKS5'), findsOneWidget);
      expect(find.text('HTTP'), findsOneWidget);
      expect(find.text('AUTH'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_off_note')),
        findsNothing,
      );

      // Done is the high-contrast ink capsule (dockActive / dockActiveInk),
      // never the brand orange fill.
      final done = find.byKey(const ValueKey<String>('proxy_sharing_done'));
      final surface = tester.widget<Material>(
        find.ancestor(of: done, matching: find.byType(Material)).first,
      );
      expect(surface.color, BrickSemanticColors.dark.dockActive);
      expect(
        tester
            .widget<Text>(
              find.descendant(of: done, matching: find.byType(Text)),
            )
            .style
            ?.color,
        BrickSemanticColors.dark.dockActiveInk,
      );
    });

    testWidgets('LAN sheet shows the Wi-Fi status and the AUTH chip', (
      tester,
    ) async {
      final engine = FakeVpnEngine()..lastState = const Connected();
      addTearDown(engine.dispose);
      await openSheet(
        tester,
        engine: engine,
        prefs: FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingAllowLan: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        ),
      );

      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('proxy_sharing_status')),
            )
            .data,
        'Sharing on your Wi-Fi',
      );
      expect(find.text('AUTH'), findsOneWidget);
    });

    testWidgets('connected but off shows the muted status and off note', (
      tester,
    ) async {
      final engine = FakeVpnEngine()..lastState = const Connected();
      addTearDown(engine.dispose);
      await openSheet(
        tester,
        engine: engine,
        prefs: FakeAppPreferencesRepository(
          initialProxySharingPassword: 'k7Xm2Qp9',
        ),
      );

      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('proxy_sharing_status')),
            )
            .data,
        'Not sharing',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('proxy_sharing_off_note')),
            )
            .data,
        'Not sharing',
      );
    });

    testWidgets('VPN off disables the switches and explains why', (
      tester,
    ) async {
      final engine = FakeVpnEngine();
      addTearDown(engine.dispose);
      await openSheet(
        tester,
        engine: engine,
        prefs: FakeAppPreferencesRepository(),
      );

      final switches = tester
          .widgetList<Switch>(find.byType(Switch))
          .toList(growable: false);
      expect(switches, hasLength(2));
      expect(switches.every((s) => s.onChanged == null), isTrue);
      expect(find.text('Connect the VPN first'), findsOneWidget);
      expect(find.text('VPN is off'), findsOneWidget);
      expect(
        find.text(
          'Connect the VPN first. The proxy runs while the VPN is connected.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('typing a port commits on Done and applies after debounce', (
      tester,
    ) async {
      final engine = _RecordingProxyEngine()..lastState = const Connected();
      addTearDown(engine.dispose);
      await openSheet(
        tester,
        engine: engine,
        prefs: FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        ),
      );

      final portField = find.byKey(
        const ValueKey<String>('proxy_sharing_port_value'),
      );
      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_port_minus')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_port_plus')),
        findsNothing,
      );

      await tester.enterText(portField, '10809');
      await tester.pump();
      expect(find.text('10809'), findsOneWidget);
      // Editing alone does not apply: clearing the digits of 10808 must
      // never switch the listener to an intermediate port like 1080.
      expect(find.text('127.0.0.1:10809'), findsNothing);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('127.0.0.1:10809'), findsWidgets);

      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(engine.lastProxySharingConfig.port, 10809);
    });

    testWidgets(
      'clearing the digits of the port never applies an intermediate port',
      (tester) async {
        final engine = _RecordingProxyEngine()..lastState = const Connected();
        addTearDown(engine.dispose);
        final prefs = FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        );
        await openSheet(tester, engine: engine, prefs: prefs);
        final callsBefore = engine.applied.length;
        final portField = find.byKey(
          const ValueKey<String>('proxy_sharing_port_value'),
        );

        await tester.enterText(portField, '1080');
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(engine.applied.length, callsBefore);
        expect(prefs.getProxySharingPort(), 10808);

        // Leaving the field with a valid value commits it.
        await tester.tap(find.text('Proxy Sharing'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(prefs.getProxySharingPort(), 1080);
        expect(engine.lastProxySharingConfig.port, 1080);
      },
    );

    testWidgets(
      'an out-of-range port shows the range error and is not applied',
      (tester) async {
        final engine = _RecordingProxyEngine()..lastState = const Connected();
        addTearDown(engine.dispose);
        final prefs = FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        );
        await openSheet(tester, engine: engine, prefs: prefs);
        final callsBefore = engine.applied.length;
        final portField = find.byKey(
          const ValueKey<String>('proxy_sharing_port_value'),
        );

        await tester.enterText(portField, '80');
        await tester.pump();
        expect(
          find.text('Enter a port between 1024 and 65535.'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('proxy_sharing_port_error')),
          findsOneWidget,
        );

        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(engine.applied.length, callsBefore);
        expect(prefs.getProxySharingPort(), 10808);

        // Leaving the field restores the accepted port.
        await tester.tap(find.text('Proxy Sharing'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(portField).controller?.text, '10808');
        expect(
          find.byKey(const ValueKey<String>('proxy_sharing_port_error')),
          findsNothing,
        );
      },
    );

    testWidgets('a rejected port reverts and shows an inline error', (
      tester,
    ) async {
      final engine = _RecordingProxyEngine(rejectPort: 10809)
        ..lastState = const Connected();
      addTearDown(engine.dispose);
      await openSheet(
        tester,
        engine: engine,
        prefs: FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        ),
      );
      final portField = find.byKey(
        const ValueKey<String>('proxy_sharing_port_value'),
      );

      await tester.enterText(portField, '10809');
      await tester.pump();
      expect(find.text('10809'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('127.0.0.1:10809'), findsWidgets);

      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(portField).controller?.text, '10808');
      expect(find.text('10808'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('proxy_sharing_port_error')),
        findsOneWidget,
      );
      expect(
        find.text('This port is in use. Try another one.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'turning authentication off shares on the LAN without credentials',
      (tester) async {
        final engine = _RecordingProxyEngine()..lastState = const Connected();
        addTearDown(engine.dispose);
        final prefs = FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingAllowLan: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        );
        await openSheet(tester, engine: engine, prefs: prefs);

        expect(find.text('AUTH'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('proxy_sharing_username')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('proxy_sharing_password')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Only on networks you trust. Other devices must enter the '
            'username and password below.',
          ),
          findsOneWidget,
        );

        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey<String>('proxy_sharing_auth_row')),
            matching: find.byType(Switch),
          ),
        );
        await tester.pumpAndSettle();

        expect(prefs.isProxySharingRequireAuth(), isFalse);
        expect(engine.lastProxySharingConfig.requireAuth, isFalse);
        expect(engine.lastProxySharingConfig.allowLan, isTrue);
        expect(engine.lastProxySharingConfig.exposesLan, isTrue);
        expect(find.text('AUTH'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('proxy_sharing_username')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('proxy_sharing_password')),
          findsNothing,
        );
        expect(
          find.text(
            'Only on networks you trust. Anyone on this Wi-Fi can use your '
            'proxy without a password.',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('proxy_sharing_status')),
              )
              .data,
          'Sharing on your Wi-Fi',
        );
        // The LAN section stays visible so authentication can be turned back
        // on without leaving the sheet.
        expect(
          find.byKey(const ValueKey<String>('proxy_sharing_auth_row')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'editing username and password persists and reloads the engine',
      (tester) async {
        final engine = _RecordingProxyEngine()..lastState = const Connected();
        addTearDown(engine.dispose);
        final prefs = FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingAllowLan: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        );
        await openSheet(tester, engine: engine, prefs: prefs);

        await tester.enterText(
          find.byKey(const ValueKey<String>('proxy_sharing_username')),
          'amir',
        );
        await tester.pump();
        // Typing alone does not commit; the field commits on Done / blur.
        expect(prefs.getProxySharingUsername(), 'brick');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(prefs.getProxySharingUsername(), 'amir');

        await tester.enterText(
          find.byKey(const ValueKey<String>('proxy_sharing_password')),
          'NewPass123',
        );
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();

        expect(prefs.getProxySharingUsername(), 'amir');
        expect(await prefs.getProxySharingPassword(), 'NewPass123');
        expect(engine.lastProxySharingConfig.username, 'amir');
        expect(engine.lastProxySharingConfig.password, 'NewPass123');
        expect(find.text('amir'), findsOneWidget);
        expect(find.text('NewPass123'), findsOneWidget);
      },
    );

    testWidgets(
      'clearing a credential shows the required error and restores it',
      (tester) async {
        final engine = _RecordingProxyEngine()..lastState = const Connected();
        addTearDown(engine.dispose);
        final prefs = FakeAppPreferencesRepository(
          initialProxySharingEnabled: true,
          initialProxySharingAllowLan: true,
          initialProxySharingPassword: 'k7Xm2Qp9',
        );
        await openSheet(tester, engine: engine, prefs: prefs);
        final usernameField = find.byKey(
          const ValueKey<String>('proxy_sharing_username'),
        );

        await tester.enterText(usernameField, '');
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('proxy_sharing_credentials_error')),
          findsOneWidget,
        );
        expect(
          find.text("Username and password can't be empty."),
          findsOneWidget,
        );
        expect(prefs.getProxySharingUsername(), 'brick');

        // Leaving the field restores the stored username.
        await tester.tap(find.text('Proxy Sharing'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(usernameField).controller?.text,
          'brick',
        );
        expect(
          find.byKey(const ValueKey<String>('proxy_sharing_credentials_error')),
          findsNothing,
        );
      },
    );
  });
}
