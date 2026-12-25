// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/bootstrap/app_bootstrap.dart';
import 'package:mobile/core/presentation/widgets/launch_splash.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/core/router/app_router.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:ui_theme/ui_theme.dart';

Future<void> main() async {
  // Execute the explicit, ordered startup sequence behind the glass splash.
  // Bindings + localization are ready before the first frame so the splash
  // can render localized text; the rest of bootstrap runs behind it.
  WidgetsFlutterBinding.ensureInitialized();
  await EasyLocalization.ensureInitialized();

  runApp(
    EasyLocalization(
      supportedLocales: const <Locale>[Locale('en'), Locale('fa')],
      path: 'assets/translations',
      fallbackLocale: const Locale('en'),
      child: const _SplashGate(),
    ),
  );
}

/// Application root.
class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(connectionStateProvider, (_, _) {});

    final router = ref.watch(appRouterProvider);
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      theme: BrickTheme.light(),
      darkTheme: BrickTheme.dark(),
      themeMode: themeMode,
      builder: (context, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            statusBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
            systemNavigationBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            systemNavigationBarDividerColor: Colors.transparent,
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      onGenerateTitle: (context) => 'app_title'.tr(),
    );
  }
}

class _SplashGate extends StatefulWidget {
  const _SplashGate();

  @override
  State<_SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<_SplashGate> {
  static const Duration _minSplashDuration = Duration(milliseconds: 1200);
  static const Duration _splashFadeDuration = Duration(milliseconds: 420);

  ProviderContainer? _container;
  final Stopwatch _elapsed = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    final container = await AppBootstrap.init(
      ensureBinding: false,
      ensureLocalization: false,
    );
    // Keep the animated splash on screen long enough to read as an
    // intentional brand moment, never longer than needed. Bootstrap work
    // still runs in parallel behind it.
    final remaining = _minSplashDuration - _elapsed.elapsed;
    if (remaining > Duration.zero) {
      await Future<void>.delayed(remaining);
    }
    if (!mounted) return;
    setState(() => _container = container);
  }

  @override
  Widget build(BuildContext context) {
    final container = _container;
    return AnimatedSwitcher(
      duration: _splashFadeDuration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        alignment: Alignment.topLeft,
        children: <Widget>[...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      child: container == null
          ? MaterialApp(
              key: const ValueKey<String>('splash_root'),
              debugShowCheckedModeBanner: false,
              theme: BrickTheme.dark(),
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: const LaunchSplash(),
            )
          : UncontrolledProviderScope(
              key: const ValueKey<String>('app_root'),
              container: container,
              child: const MyApp(),
            ),
    );
  }
}
