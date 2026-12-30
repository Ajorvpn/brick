// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/presentation/widgets/app_shell.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';

import '../localization_test_harness.dart';
import 'update_ui_test_support.dart';

class _HangingUpdateController extends UpdateController {
  @override
  UpdateState build() => const UpdateIdle();

  @override
  Future<void> reconcileOnStartup() => Completer<void>().future;

  @override
  Future<void> check({bool force = false}) => Completer<void>().future;
}

GoRouter _router({required WidgetBuilder rootBuilder}) {
  return GoRouter(
    initialLocation: '/',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => rootBuilder(context),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/servers',
                builder: (context, state) =>
                    const Scaffold(body: Text('servers')),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) =>
                    const Scaffold(body: Text('settings')),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

Widget _app(GoRouter router) {
  return Builder(
    builder: (context) => MaterialApp.router(
      routerConfig: router,
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
    ),
  );
}

void main() {
  setUpAll(initTestLocalization);

  testWidgets(
    'AppShell runs updater startup after the first frame without blocking it',
    (tester) async {
      var startupCalls = 0;
      int? callsDuringFirstBuild;
      final startupGate = Completer<void>();

      await pumpLocalizedApp(
        tester,
        _app(
          _router(
            rootBuilder: (context) {
              callsDuringFirstBuild ??= startupCalls;
              return const Scaffold(body: Text('home probe'));
            },
          ),
        ),
        assetLoader: updaterTestAssetLoader(),
        hermeticUpdater: false,
        overrides: <Object>[
          updaterStartupTaskProvider.overrideWithValue(() async {
            startupCalls++;
            await startupGate.future;
          }),
        ],
      );

      expect(callsDuringFirstBuild, equals(0));
      expect(startupCalls, equals(1));
      expect(find.text('home probe'), findsOneWidget);

      startupGate.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('default startup task reconciles then runs the throttled check', (
    tester,
  ) async {
    final fake = FakeUpdateController(const UpdateIdle());
    await pumpLocalizedApp(
      tester,
      _app(
        _router(
          rootBuilder: (context) => const Scaffold(body: Text('home probe')),
        ),
      ),
      assetLoader: updaterTestAssetLoader(),
      hermeticUpdater: false,
      overrides: <Object>[updateControllerProvider.overrideWith(() => fake)],
    );

    expect(fake.calls, equals(<String>['reconcileOnStartup', 'check']));
    expect(find.text('home probe'), findsOneWidget);
  });

  testWidgets('startup task enforces a 10 second deadline', (tester) async {
    final container = ProviderContainer(
      overrides: [
        updateControllerProvider.overrideWith(_HangingUpdateController.new),
      ],
    );
    addTearDown(container.dispose);

    final task = container.read(updaterStartupTaskProvider);
    final future = task();
    var completed = false;
    unawaited(
      future.then((_) => completed = true, onError: (_) => completed = true),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 9));
    expect(completed, isFalse);

    await tester.pump(const Duration(seconds: 1));
    await expectLater(future, throwsA(isA<TimeoutException>()));
  });

  testWidgets('AppShell swallows startup task failures', (tester) async {
    await pumpLocalizedApp(
      tester,
      _app(
        _router(
          rootBuilder: (context) => const Scaffold(body: Text('home probe')),
        ),
      ),
      assetLoader: updaterTestAssetLoader(),
      hermeticUpdater: false,
      overrides: <Object>[
        updaterStartupTaskProvider.overrideWithValue(
          () async => throw StateError('startup failed'),
        ),
      ],
    );

    expect(tester.takeException(), isNull);
    expect(find.text('home probe'), findsOneWidget);
  });
}
