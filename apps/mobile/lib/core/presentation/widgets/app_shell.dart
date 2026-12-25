// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:core_domain/core_domain.dart'
    show Connected, Connecting, Disconnecting, Error;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/logging/log_manager.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/connection/presentation/providers/kill_switch_provider.dart';
import 'package:mobile/features/servers/presentation/providers/built_in_directory_sync_provider.dart';
import 'package:ui_theme/ui_theme.dart';

/// Root shell widget hosting the 3-tab "Obsidian Glass Floating Dock"
/// and stateful navigation branches via [StatefulNavigationShell].
///
/// Entering the shell is also the app's single trigger point for the built-in
/// server-directory sync. It runs **post-frame**, never inside
/// `AppBootstrap.init()`, so cold start stays network-free and the first frame
/// renders from the encrypted local cache.
class AppShell extends ConsumerStatefulWidget {
  /// Creates the app shell wrapping [navigationShell].
  const AppShell({required this.navigationShell, super.key});

  /// The navigation shell provided by [StatefulShellRoute.indexedStack].
  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  @override
  void initState() {
    super.initState();
    // Deferred to after the first frame: the UI is already interactive and the
    // cached directory is already on screen before any request starts.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref.read(builtInDirectorySyncControllerProvider).syncIfNeeded(),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    // Watched (not read) so the controller outlives individual screens and a
    // completed background sync can never notify a disposed object.
    ref.watch(builtInDirectorySyncControllerProvider);
    // Keep logManagerProvider subscribed from shell mount so first-session
    // logs are captured before visiting LiveLogsScreen (no dock rebuilds).
    ref.listen(logManagerProvider, (_, _) {});

    return Scaffold(
      // Let scrolled content flow behind the floating dock so
      // `BackdropFilter` blurs real page content instead of an opaque canvas.
      extendBody: true,
      body: widget.navigationShell,
      bottomNavigationBar: _ObsidianGlassDock(
        navigationShell: widget.navigationShell,
      ),
    );
  }
}

/// Floating pill dock in the preview theme: a Home tab, a Servers tab and a
/// round Settings action on one rounded track.
class _ObsidianGlassDock extends StatelessWidget {
  const _ObsidianGlassDock({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(BrickRadius.dockPill);
    final currentIndex = navigationShell.currentIndex;

    // A soft bottom scrim fades page content behind the floating dock so
    // nothing peeks through the gap under the pill.
    return SafeArea(
      top: false,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.35],
            colors: [colors.background.withValues(alpha: 0), colors.background],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: BrickSpacing.maxReadableWidth,
              ),
              child: DecoratedBox(
                key: const ValueKey<String>('brick_bottom_dock'),
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(color: colors.glassBorder),
                  boxShadow: [
                    BoxShadow(
                      color: colors.tintedShadow,
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: DecoratedBox(
                      key: const ValueKey<String>('brick_dock_surface_layer'),
                      decoration: BoxDecoration(color: colors.dock),
                      child: DecoratedBox(
                        key: const ValueKey<String>('brick_dock_sheen_layer'),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0.0, 0.4],
                            colors: [
                              if (isDark)
                                const Color(0x0AFFFFFF)
                              else
                                const Color(0x66FFFFFF),
                              Colors.transparent,
                            ],
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Row(
                            children: [
                              Expanded(
                                child: _DockTabItem(
                                  key: const ValueKey<String>('nav_tab_home'),
                                  label: 'navigation.home'.tr(),
                                  glyph: BrickGlyphs.house,
                                  selected: currentIndex == 0,
                                  badge: const _HomeBeaconIcon(),
                                  onTap: () => _onTabTapped(0),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _DockTabItem(
                                  key: const ValueKey<String>(
                                    'nav_tab_servers',
                                  ),
                                  label: 'navigation.servers'.tr(),
                                  selected: currentIndex == 1,
                                  onTap: () => _onTabTapped(1),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _DockSettingsButton(
                                key: const ValueKey<String>('nav_tab_settings'),
                                label: 'navigation.settings'.tr(),
                                selected: currentIndex == 2,
                                onTap: () => _onTabTapped(2),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _onTabTapped(int index) {
    // A tactile tick confirms a genuine branch change; re-tapping the already
    // active tab is a no-op and must stay silent.
    if (index != navigationShell.currentIndex) {
      unawaited(HapticFeedback.selectionClick());
    }
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }
}

/// A pill tab inside the dock. Selected tabs use the bright capsule and ink.
class _DockTabItem extends StatelessWidget {
  const _DockTabItem({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.glyph,
    this.badge,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? glyph;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final radius = BorderRadius.circular(BrickRadius.dockAction);
    final foreground = selected ? colors.dockActiveInk : colors.textMuted;
    final background = selected ? colors.dockActive : colors.dockTrack;

    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: AnimatedContainer(
        duration: reduceMotion ? Duration.zero : BrickMotion.standard,
        curve: BrickMotion.curveStandard,
        decoration: BoxDecoration(color: background, borderRadius: radius),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            splashColor: foreground.withValues(alpha: 0.12),
            highlightColor: foreground.withValues(alpha: 0.06),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (glyph != null) ...[
                      Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          BrickIcon(glyph!, size: 20, color: foreground),
                          ?badge,
                        ],
                      ),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BrickTypography.uiStyle(
                          fontSize: BrickTypography.sizeBody,
                          fontWeight: FontWeight.w500,
                          color: foreground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Round Settings action at the end of the dock.
class _DockSettingsButton extends StatelessWidget {
  const _DockSettingsButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final foreground = selected ? colors.dockActiveInk : colors.textMuted;
    final background = selected ? colors.dockActive : colors.dockTrack;
    final radius = BorderRadius.circular(BrickRadius.dockAction);

    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: AnimatedContainer(
        duration: reduceMotion ? Duration.zero : BrickMotion.standard,
        curve: BrickMotion.curveStandard,
        width: 52,
        height: 52,
        decoration: BoxDecoration(color: background, borderRadius: radius),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            splashColor: foreground.withValues(alpha: 0.12),
            highlightColor: foreground.withValues(alpha: 0.06),
            child: Center(
              child: BrickIcon(
                BrickGlyphs.settings,
                size: 20,
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Peripheral tunnel status beacon anchored to the Home shield icon.
///
/// Watches ONLY [connectionStateProvider] and [killSwitchProvider] to eliminate
/// redundant dock rebuilds on unrelated global state mutations.
class _HomeBeaconIcon extends ConsumerWidget {
  const _HomeBeaconIcon();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.brickColors;

    // Check Kill Switch lockdown blocking state first (highest safety priority)
    final killSwitch = ref.watch(killSwitchProvider);
    if (killSwitch is KillSwitchBlocking) {
      return Positioned(
        top: -2,
        right: -4,
        child: BrickStatusDot(
          key: const ValueKey<String>('nav_home_beacon_killswitch'),
          color: colors.killSwitchActive,
          size: 6.5,
          pulsing: true,
        ),
      );
    }

    final connectionAsync = ref.watch(connectionStateProvider);
    final state = connectionAsync.value;

    if (state is Connected) {
      return Positioned(
        top: -2,
        right: -4,
        child: BrickStatusDot(
          key: const ValueKey<String>('nav_home_beacon_connected'),
          color: colors.stateConnected,
          size: 6.5,
        ),
      );
    }

    if (state is Connecting || state is Disconnecting) {
      return Positioned(
        top: -2,
        right: -4,
        child: BrickStatusDot(
          key: const ValueKey<String>('nav_home_beacon_connecting'),
          color: colors.stateConnecting,
          size: 6.5,
          pulsing: true,
        ),
      );
    }

    if (state is Error) {
      return Positioned(
        top: -2,
        right: -4,
        child: BrickStatusDot(
          key: const ValueKey<String>('nav_home_beacon_error'),
          color: colors.stateError,
          size: 6.5,
        ),
      );
    }

    // Disconnected or null -> no dot rendered (calm, distraction-free idle)
    return const SizedBox.shrink();
  }
}
