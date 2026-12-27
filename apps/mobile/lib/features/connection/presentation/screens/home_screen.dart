// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:core_domain/core_domain.dart'
    show Connected, Connecting, ConnectionState, Disconnecting, PlatformError;
import 'package:core_domain/core_domain.dart' as domain show Error;
import 'package:core_vpn_engine/core_vpn_engine.dart'
    show UrlTestCandidateResult, VpnCommandAccepted;
// `intl` (re-exported by easy_localization) also defines a `TextDirection`
// whose constants are `LTR`/`RTL`; hide it so this file resolves Flutter's
// `dart:ui` `TextDirection` (with `.ltr`/`.rtl`) instead.
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/presentation/utils/app_feedback.dart';
import 'package:mobile/core/presentation/utils/error_mapper.dart';
import 'package:mobile/features/connection/domain/entities/connection_location_target.dart';
import 'package:mobile/features/connection/domain/formatters/traffic_formatter.dart';
import 'package:mobile/features/connection/presentation/providers/active_outbound_country_provider.dart';
import 'package:mobile/features/connection/presentation/providers/active_server_provider.dart';
import 'package:mobile/features/connection/presentation/providers/auto_reconnect_provider.dart';
import 'package:mobile/features/connection/presentation/providers/connection_controller_provider.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/connection/presentation/providers/kill_switch_provider.dart';
import 'package:mobile/features/connection/presentation/providers/saved_servers_provider.dart';
import 'package:mobile/features/connection/presentation/providers/session_duration_provider.dart';
import 'package:mobile/features/connection/presentation/providers/url_test_results_provider.dart';
import 'package:mobile/features/connection/presentation/widgets/route_radar_card.dart';
import 'package:mobile/features/connection/presentation/widgets/session_info_panel.dart';
import 'package:mobile/features/connection/presentation/widgets/session_traffic_card.dart';
import 'package:mobile/features/connection/presentation/widgets/top_routes_card.dart';
import 'package:mobile/features/servers/domain/models/server_location_group.dart';
import 'package:ui_theme/ui_theme.dart';

/// Home screen for the `connection` feature — the app's primary connection
/// dashboard with the preview "Midnight Ember" layout.
///
/// Layout: a large two-line heading with the active location name, the power
/// dial, the session timer row, a horizontally scrolling location carousel and
/// the isolated telemetry/session leaves below it.
///
/// ### The connection-state invariant
///
/// Every dial state, label and action is derived **only** from authoritative
/// streams (`connectionStateProvider`, `initialConnectionStateProvider`,
/// `autoReconnectProvider`, `killSwitchProvider`). Tapping the dial dispatches
/// an engine command, whose returned `Future` is deliberately never written
/// back into local state: a completed command means "accepted", not
/// "connected" (`VpnEngine` Invariant 1).
///
/// ### Rebuild isolation
///
/// This screen does not watch `sessionDurationProvider` or
/// `sessionTrafficMetricsProvider`; those live inside the leaf timers and the
/// `const` `SessionInfoPanel()` / `SessionTrafficCard()` widgets.
///
/// Every user-facing string comes from `assets/translations/en.json` via
/// `.tr()`; hardcoded strings are forbidden (CODING_STANDARDS.md).
///
/// Layering: `presentation/`. Depends on `domain/` and `presentation/`
/// siblings only — never on `data/` (CODING_STANDARDS.md Section 3.2).
class HomeScreen extends ConsumerStatefulWidget {
  /// Creates the home screen.
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  /// How long the Top Routes card stays focused after the Auto session turns
  /// green (`Connected`), before the carousel glides to the Traffic card. The
  /// Auto card stays on screen until the server is selected and connected.
  static const Duration _connectedLingerDuration = Duration(seconds: 2);

  Timer? _trafficFocusTimer;
  bool _trafficFocusStarted = false;
  bool _trafficFocusDue = false;

  /// Last successful Auto ranking. Kept after disconnect so the Home row does
  /// not collapse to a single card; it is replaced by the next Auto test.
  List<RouteRadarCandidate>? _lastRouteRadarCandidates;

  void _startTrafficFocusLinger() {
    if (_trafficFocusStarted) return;
    _trafficFocusStarted = true;
    _trafficFocusTimer = Timer(_connectedLingerDuration, () {
      if (!mounted) return;
      setState(() => _trafficFocusDue = true);
    });
  }

  void _resetTrafficFocus() {
    _trafficFocusTimer?.cancel();
    _trafficFocusTimer = null;
    _trafficFocusStarted = false;
    _trafficFocusDue = false;
  }

  @override
  void dispose() {
    _trafficFocusTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<ConnectionState>>(connectionStateProvider, (
      previous,
      next,
    ) {
      next.when(
        data: (state) {
          if (state is domain.Error &&
              state.reason is PlatformError &&
              (state.reason as PlatformError).detail.contains(
                'DATA_PLANE_UNREACHABLE',
              )) {
            if (!TickerMode.valuesOf(context).enabled) return;
            final target = ref.read(resolvedLocationTargetProvider);
            if (target case CountryTarget(:final countryCode)) {
              final countryName =
                  countryCode == ServerLocationParser.unknownCountryCode
                  ? 'servers.other_locations'.tr()
                  : ServerLocationParser.countryNameForCode(countryCode);
              AppFeedback.showError(
                context,
                'error.country_temporarily_unavailable'.tr(
                  namedArgs: {'country': countryName},
                ),
                duration: const Duration(seconds: 6),
                action: SnackBarAction(
                  label: 'servers.smart_auto_title'.tr(),
                  textColor: Theme.of(context).colorScheme.onError,
                  onPressed: () => unawaited(_switchToSmartAuto(ref)),
                ),
              );
            } else {
              AppFeedback.showError(
                context,
                'error.data_plane_unreachable'.tr(),
              );
            }
            return;
          }
          final errorMessage = ErrorMapper.mapConnectionState(state);
          if (errorMessage != null) {
            AppFeedback.showError(context, errorMessage);
          }
        },
        error: (error, _) {
          final errorMessage = ErrorMapper.mapToUserMessage(error);
          AppFeedback.showError(context, errorMessage);
        },
        loading: () {},
      );
    });

    final locationTarget = ref.watch(resolvedLocationTargetProvider);
    final serversStatus = ref.watch(
      savedServersProvider.select(
        (servers) => (isLoading: servers.isLoading, hasError: servers.hasError),
      ),
    );
    final resolvedActiveCountryCode = ref.watch(
      resolvedActiveCountryCodeProvider,
    );
    final activeServer = ref.watch(activeServerProvider);
    final connStateAsync = ref.watch(connectionStateProvider);
    final prewarmed = ref.watch(initialConnectionStateProvider);
    ref.watch(connectionControllerProvider);
    final connectionState = connStateAsync.value ?? prewarmed;
    final isChecking = connStateAsync.isLoading && connectionState == null;
    final autoReconnect = ref.watch(autoReconnectProvider);
    final killSwitch = ref.watch(killSwitchProvider);
    final autoCandidates = ref.watch(sessionCandidateCountriesProvider);
    final urlTestResults = ref.watch(urlTestResultsProvider);

    final isSmartAutoTarget = locationTarget is SmartAutoTarget;
    final liveRadarCandidates = isSmartAutoTarget && autoCandidates.isNotEmpty
        ? _buildRouteRadarCandidates(autoCandidates, urlTestResults)
        : null;
    if (liveRadarCandidates != null && liveRadarCandidates.isNotEmpty) {
      _lastRouteRadarCandidates = liveRadarCandidates;
    }

    // The Auto test card belongs to an active Smart Auto session only. It is
    // shown while connecting and while connected, then removed on teardown.
    final routes = liveRadarCandidates;
    final autoSessionActive =
        routes != null &&
        routes.isNotEmpty &&
        (connectionState is Connecting || connectionState is Connected);
    // Keep the last Auto ranking visible after disconnect/reopen so the row
    // never collapses to Auto alone, while still hiding Top Routes itself.
    final displayRadarCandidates = autoSessionActive
        ? liveRadarCandidates
        : _lastRouteRadarCandidates;
    final showTopRoutes = autoSessionActive;
    final isConnected = connectionState is Connected;
    // Stay on Top Routes through the whole connecting phase, then hold it for
    // 2 seconds after the session turns green before moving to Traffic.
    if (!autoSessionActive || !isConnected) {
      _resetTrafficFocus();
    } else {
      _startTrafficFocusLinger();
    }

    final colors = context.brickColors;
    final isConnectedOrConnecting =
        isConnected ||
        connectionState is Connecting ||
        autoReconnect.isReconnecting;

    final orbViewModel = _resolveOrbViewModel(
      connectionState: connectionState,
      isChecking: isChecking,
      autoReconnect: autoReconnect,
      killSwitch: killSwitch,
      hasActiveServer: activeServer != null,
      colors: colors,
    );
    final visual = orbViewModel.state.visual;

    final VoidCallback? orbOnTap;
    if (orbViewModel.isDisabled) {
      orbOnTap = null;
    } else if (killSwitch is KillSwitchBlocking || isConnectedOrConnecting) {
      orbOnTap = () => unawaited(_disconnect(context, ref));
    } else if (activeServer != null) {
      // Smart Auto is the default mode: the power button connects with the
      // current target, which is Auto unless the user explicitly picked a
      // country on the Servers screen or from a country card.
      orbOnTap = () => unawaited(_connect(context, ref, locationTarget));
    } else {
      orbOnTap = () => context.go('/servers');
    }

    final orbKey =
        activeServer != null ||
            killSwitch is KillSwitchBlocking ||
            isConnectedOrConnecting
        ? const ValueKey<String>('home_connect_toggle_button')
        : const ValueKey<String>('home_connect_orb_idle');

    final orbSemanticLabel = killSwitch is KillSwitchBlocking
        ? 'connection.kill_switch_unblock'.tr()
        : activeServer != null
        ? (isConnectedOrConnecting
              ? 'connection.disconnect'.tr()
              : 'connection.connect'.tr())
        : 'home.browse_servers'.tr();

    final activeLocation = _resolveActiveLocation(
      locationTarget: locationTarget,
      isConnected: isConnected,
      resolvedCountryCode: resolvedActiveCountryCode,
    );
    final homeLocations = isConnected
        ? _buildHomeLocations(rankedCandidates: displayRadarCandidates)
        : <_HomeLocationView>[];
    // Connected only: the selected server card sits right after the Proxy
    // card, followed by the suggested routes. While disconnected the row keeps
    // only Traffic and Proxy; the rest join once the tunnel is up.
    if (isConnected &&
        activeLocation.countryCode.isNotEmpty &&
        !homeLocations.any(
          (view) => view.countryCode == activeLocation.countryCode,
        )) {
      homeLocations.insert(0, activeLocation);
    }

    return Scaffold(
      body: BrickSceneBackground(
        state: orbViewModel.state,
        glowKey: const ValueKey<String>('home_atmosphere_glow'),
        child: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: BrickSpacing.maxReadableWidth,
              ),
              child: SingleChildScrollView(
                // `extendBody` floats the dock over this scrollable, so the
                // bottom inset carries dock + gesture area.
                padding: EdgeInsets.only(
                  top: BrickSpacing.xs,
                  bottom:
                      MediaQuery.paddingOf(context).bottom + BrickSpacing.xl,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeading(context, locationName: activeLocation.name),
                    const SizedBox(height: 4),
                    Center(
                      child: BrickPowerDial(
                        key: orbKey,
                        state: orbViewModel.state,
                        onTap: orbOnTap,
                        semanticLabel: orbSemanticLabel,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  orbViewModel.statusLabel,
                                  key: const ValueKey<String>(
                                    'home_status_label',
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: BrickTypography.uiStyle(
                                    fontSize: BrickTypography.sizeBody,
                                    fontWeight: FontWeight.w500,
                                    color: colors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Text(
                                    'home.time_label'.tr(),
                                    maxLines: 1,
                                    style: BrickTypography.uiStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w500,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: AlignmentDirectional.centerEnd,
                              child: _HomeSessionTimer(
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (activeServer != null)
                      _buildLocationSlot(
                        context,
                        locations: homeLocations,
                        selectedCountryCode: activeLocation.countryCode,
                        visual: visual,
                        chipLabel: _chipLabelFor(orbViewModel.state),
                        topRoutes: showTopRoutes ? liveRadarCandidates : null,
                        showTraffic: true,
                        trafficFocusDue: _trafficFocusDue,
                        isConnected: isConnected,
                        onSelect: (location) => unawaited(
                          _selectHomeLocation(ref, location.countryCode),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: _buildNoServerCard(
                          context,
                          status: serversStatus,
                        ),
                      ),
                    // Keeps the safety leaves below the opaque dock on first
                    // paint; scrolling reveals them above the dock.
                    const SizedBox(height: 96),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 20),
                      child: SessionInfoPanel(),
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

  /// Location area: one horizontally scrolling row of typed cards. Top Routes
  /// is first while an Auto test is active, the live Traffic card follows, then
  /// the simple Proxy card, then country cards.
  Widget _buildLocationSlot(
    BuildContext context, {
    required List<_HomeLocationView> locations,
    required String selectedCountryCode,
    required BrickStateVisual visual,
    required String chipLabel,
    required List<RouteRadarCandidate>? topRoutes,
    required bool showTraffic,
    required bool trafficFocusDue,
    required bool isConnected,
    required ValueChanged<_HomeLocationView> onSelect,
  }) {
    return _LocationCarousel(
      key: ValueKey<String>(
        'home_location_slot_carousel_${isConnected ? 'live' : 'idle'}',
      ),
      locations: locations,
      selectedCountryCode: selectedCountryCode,
      visual: visual,
      chipLabel: chipLabel,
      topRoutes: topRoutes,
      showTraffic: showTraffic,
      trafficFocusDue: trafficFocusDue,
      isConnected: isConnected,
      onSelect: onSelect,
    );
  }

  String _chipLabelFor(BrickOrbState state) {
    return switch (state) {
      BrickOrbState.connected => 'connection.state_connected'.tr(),
      BrickOrbState.connecting => 'connection.state_connecting'.tr(),
      BrickOrbState.reconnecting => 'connection.state_reconnecting'.tr(),
      BrickOrbState.disconnecting => 'connection.state_disconnecting'.tr(),
      BrickOrbState.error => 'connection.state_error'.tr(),
      BrickOrbState.killSwitch => 'home.orb_status_kill_switch'.tr(),
      BrickOrbState.disconnected => 'home.chip_connect'.tr(),
    };
  }

  /// Large two-line heading plus the active location name.
  Widget _buildHeading(BuildContext context, {required String? locationName}) {
    final colors = context.brickColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                'home.heading_line1'.tr(),
                maxLines: 1,
                style: BrickTypography.heroStyle(color: colors.textPrimary),
              ),
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                'home.heading_line2'.tr(),
                maxLines: 1,
                style: BrickTypography.heroStyle(color: colors.textPrimary),
              ),
            ),
          ),
          if (locationName != null) ...[
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: AlignmentDirectional.centerStart,
                  children: [...previousChildren, ?currentChild],
                ),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.18),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: FittedBox(
                  key: ValueKey<String>('active_location_$locationName'),
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    locationName,
                    key: const ValueKey<String>('home_active_server_name'),
                    maxLines: 1,
                    style: BrickTypography.locationStyle(
                      color: colors.textMuted.withValues(alpha: 0.88),
                      fontSize: 34,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Loading, error or empty card shown when no active server exists yet.
  Widget _buildNoServerCard(
    BuildContext context, {
    required ({bool isLoading, bool hasError}) status,
  }) {
    final colors = context.brickColors;

    if (status.isLoading) {
      return Container(
        key: const ValueKey<String>('home_server_loading_skeleton'),
        height: 200,
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(BrickRadius.heroCard),
          border: Border.all(color: colors.glassBorder),
        ),
        child: const Center(child: BrickSkeletonBox(width: 120, height: 20)),
      );
    }

    if (status.hasError) {
      return BrickGlassCard(
        isSelected: true,
        accentColor: colors.stateError,
        child: Text('connection.load_failed'.tr()),
      );
    }

    return BrickGlassCard(
      key: const ValueKey<String>('home_empty_server_card'),
      elevated: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              BrickIcon(BrickGlyphs.globe, size: 20, color: colors.brandBrick),
              const SizedBox(width: BrickSpacing.xs),
              Expanded(
                child: Text(
                  'connection.no_servers'.tr(),
                  style: BrickTypography.uiStyle(
                    fontSize: BrickTypography.sizeBody,
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: BrickSpacing.xxs),
          Text(
            'home.choose_server_subtitle'.tr(),
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: BrickSpacing.md),
          FilledButton.icon(
            key: const ValueKey<String>('home_browse_servers_button'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.brandBrick,
              foregroundColor: colors.onAccent,
              minimumSize: const Size.fromHeight(BrickSpacing.minTouchTarget),
            ),
            onPressed: () => context.go('/servers'),
            icon: const Icon(BrickIcons.public, size: 18),
            label: Text('home.browse_servers'.tr()),
          ),
        ],
      ),
    );
  }
}

/// Session timer leaf: the only Home widget that rebuilds at 1 Hz.
class _HomeSessionTimer extends ConsumerWidget {
  const _HomeSessionTimer({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final duration = ref.watch(
      sessionDurationProvider.select(TrafficFormatter.formatDuration),
    );
    return Text(
      duration,
      key: const ValueKey<String>('home_session_timer'),
      maxLines: 1,
      style: BrickTypography.monoTimer(color: color, fontSize: 40),
    );
  }
}

/// A location shown in the Home carousel.
@immutable
final class _HomeLocationView {
  const _HomeLocationView({required this.countryCode, required this.name});

  final String countryCode;
  final String name;
}

/// Resolves the active location card content from the authoritative target.
_HomeLocationView _resolveActiveLocation({
  required ConnectionLocationTarget locationTarget,
  required bool isConnected,
  required String? resolvedCountryCode,
}) {
  switch (locationTarget) {
    case SmartAutoTarget():
      if (isConnected && resolvedCountryCode != null) {
        return _HomeLocationView(
          countryCode: resolvedCountryCode,
          name: ServerLocationParser.countryNameForCode(resolvedCountryCode),
        );
      }
      return _HomeLocationView(
        countryCode: '',
        name: 'servers.smart_auto_title'.tr(),
      );
    case CountryTarget(:final countryCode):
      final isUnknown = countryCode == ServerLocationParser.unknownCountryCode;
      return _HomeLocationView(
        countryCode: countryCode,
        name: isUnknown
            ? 'servers.other_locations'.tr()
            : ServerLocationParser.countryNameForCode(countryCode),
      );
  }
}

/// Builds the Home carousel country list: only the fastest routes found by the
/// last Auto test (winner plus at most two backups). Saved countries are never
/// dumped here; the user opens the Servers screen when a different location is
/// needed.
List<_HomeLocationView> _buildHomeLocations({
  required List<RouteRadarCandidate>? rankedCandidates,
}) {
  final views = <_HomeLocationView>[];
  if (rankedCandidates != null) {
    final reachable =
        rankedCandidates.where((candidate) => candidate.isReachable).toList()
          ..sort((a, b) => a.delayMs.compareTo(b.delayMs));
    for (final candidate in reachable.take(3)) {
      views.add(
        _HomeLocationView(
          countryCode: candidate.countryCode,
          name: candidate.countryName,
        ),
      );
    }
  }
  return views;
}

/// One slot of the Home carousel.
///
/// A typed entry keeps card order explicit: no raw-list index arithmetic can
/// put the wrong card in the wrong place when a card is added or removed.
sealed class _CarouselEntry {
  const _CarouselEntry();
}

final class _LocationEntry extends _CarouselEntry {
  const _LocationEntry(this.view);

  final _HomeLocationView view;
}

final class _TopRoutesEntry extends _CarouselEntry {
  const _TopRoutesEntry(this.candidates);

  final List<RouteRadarCandidate> candidates;
}

final class _TrafficEntry extends _CarouselEntry {
  const _TrafficEntry();
}

final class _ProxyEntry extends _CarouselEntry {
  const _ProxyEntry();
}

/// Simple placeholder card for the future Proxy feature: a frosted-glass
/// surface with a blurred backdrop and a "Coming Soon" badge.
class _HomeProxyCard extends StatelessWidget {
  const _HomeProxyCard({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(BrickRadius.heroCard);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: colors.tintedShadow,
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  colors.surface.withValues(alpha: isDark ? 0.55 : 0.62),
                  colors.surfaceElevated.withValues(
                    alpha: isDark ? 0.42 : 0.55,
                  ),
                ],
              ),
              border: Border.all(color: colors.glassBorder),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Soft blurred colour blobs give the glass depth.
                Positioned(
                  top: -26,
                  right: -18,
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: Container(
                      width: 110,
                      height: 110,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.brandBrick.withValues(
                          alpha: isDark ? 0.34 : 0.22,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: -30,
                  left: -22,
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                    child: Container(
                      width: 120,
                      height: 120,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.stateConnected.withValues(
                          alpha: isDark ? 0.18 : 0.14,
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'home.proxy_title'.tr(),
                            key: const ValueKey<String>('home_proxy_title'),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BrickTypography.uiStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: colors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: colors.brandBrick.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(
                                BrickRadius.pill,
                              ),
                              border: Border.all(
                                color: colors.brandBrick.withValues(
                                  alpha: 0.32,
                                ),
                              ),
                            ),
                            child: Text(
                              'home.proxy_coming_soon'.tr(),
                              key: const ValueKey<String>(
                                'home_proxy_coming_soon',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BrickTypography.uiStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: colors.brandBrick,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Fades, scales and slides the session traffic card in once when it is
/// inserted after the tunnel comes up. `TweenAnimationBuilder` runs the same
/// 650 ms entrance every time the card mounts and does nothing afterwards, so
/// it never animates on a traffic tick. Reduce-motion users get no motion.
class _TrafficCardEntrance extends StatelessWidget {
  const _TrafficCardEntrance({super.key});

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 650),
      curve: Curves.easeOutCubic,
      builder: (context, progress, child) {
        final t = progress.clamp(0.0, 1.0);
        return Opacity(
          opacity: t,
          child: Transform.scale(scale: 0.86 + 0.14 * t, child: child),
        );
      },
      child: const SessionTrafficCard(),
    );
  }
}

/// Horizontally scrolling location cards.
///
/// Top Routes comes first while an Auto test is active, then the live Traffic
/// card, then the simple Proxy card, and finally the country cards. Selecting
/// a card smoothly scrolls it to the centre and fades its selected styling in
/// place, so nothing jumps around.
class _LocationCarousel extends StatefulWidget {
  const _LocationCarousel({
    super.key,
    required this.locations,
    required this.selectedCountryCode,
    required this.visual,
    required this.chipLabel,
    required this.topRoutes,
    required this.showTraffic,
    required this.trafficFocusDue,
    required this.isConnected,
    required this.onSelect,
  });

  final List<_HomeLocationView> locations;
  final String selectedCountryCode;
  final BrickStateVisual visual;
  final String chipLabel;

  /// Latest Auto ranking, shown as the first card until the next test replaces
  /// it. `null` hides the card.
  final List<RouteRadarCandidate>? topRoutes;

  /// Whether the live session traffic card belongs in the row. It is present
  /// only while the tunnel is up, so a disconnected row never shows zeros.
  final bool showTraffic;

  /// Whether the 2-second post-connect hold has elapsed, allowing the traffic
  /// card to take focus.
  final bool trafficFocusDue;

  /// Whether the Auto session is currently connected, used to color the Top
  /// Routes card green once the test has completed.
  final bool isConnected;

  final ValueChanged<_HomeLocationView> onSelect;

  @override
  State<_LocationCarousel> createState() => _LocationCarouselState();
}

/// One rendered card slot with its own entrance/exit animation controller.
class _CarouselSlot {
  _CarouselSlot({
    required this.key,
    required this.entry,
    required this.controller,
  });

  final String key;
  _CarouselEntry entry;
  final AnimationController controller;
  bool leaving = false;
}

/// Fades and scales a card in when it joins the row and out when it leaves.
class _SlotTransition extends StatelessWidget {
  const _SlotTransition({
    super.key,
    required this.controller,
    required this.child,
  });

  final AnimationController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(
          controller.value.clamp(0.0, 1.0),
        );
        return Opacity(
          opacity: t,
          child: Transform.scale(scale: 0.92 + 0.08 * t, child: child),
        );
      },
      child: child,
    );
  }
}

class _LocationCarouselState extends State<_LocationCarousel>
    with TickerProviderStateMixin {
  static const double _gap = 12;
  static const Duration _enterDuration = Duration(milliseconds: 280);
  static const Duration _exitDuration = Duration(milliseconds: 180);
  static const String _topRoutesKey = 'top_routes';
  static const String _trafficKey = 'traffic';
  static const String _proxyKey = 'proxy';

  ScrollController? _controller;
  double _cardWidth = 212;
  int? _centeredIndex;
  String? _centeredKey;

  /// True once the row has already glided to the traffic card for this
  /// session, so the card is focused exactly once and never fights the user.
  bool _trafficFocused = false;

  /// True once the row has already glided to the Top Routes card, so it is
  /// focused exactly once per appearance.
  bool _topRoutesFocused = false;

  /// Last effective selected-card index, used to re-centre the row when the
  /// user changes location or when session cards leave after a disconnect.
  int? _lastSelectedIndex;

  /// Last Traffic index, so removing Top Routes after a disconnect glides the
  /// row back to the Traffic card instead of leaving a neighbour centred.
  int? _lastTrafficIndex;

  /// Rendered slots, including cards that are currently fading out.
  final List<_CarouselSlot> _slots = <_CarouselSlot>[];

  /// Entries requested while an exit animation is still running.
  List<_CarouselEntry>? _pendingEntries;
  Timer? _exitTimer;
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    _applyEntries(_entriesFromWidget(), animateNew: false);
  }

  @override
  void didUpdateWidget(covariant _LocationCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncEntries(_entriesFromWidget());
  }

  @override
  void dispose() {
    _exitTimer?.cancel();
    for (final slot in _slots) {
      slot.controller.dispose();
    }
    _controller?.dispose();
    super.dispose();
  }

  String _entryKey(_CarouselEntry entry) {
    return switch (entry) {
      _TopRoutesEntry() => _topRoutesKey,
      _TrafficEntry() => _trafficKey,
      _ProxyEntry() => _proxyKey,
      _LocationEntry(:final view) => 'country:${view.countryCode}',
    };
  }

  List<_CarouselEntry> _entriesFromWidget() {
    final locations = widget.locations;
    // The selected country always sits directly after the Proxy card; the
    // remaining suggested routes stay ordered by their ping ranking.
    _HomeLocationView? selectedCountryView;
    final remainingCountries = <_HomeLocationView>[];
    for (final view in locations) {
      if (view.countryCode == widget.selectedCountryCode) {
        selectedCountryView = view;
      } else {
        remainingCountries.add(view);
      }
    }
    final orderedCountries = <_HomeLocationView>[
      ?selectedCountryView,
      ...remainingCountries,
    ];
    final topRoutes = widget.topRoutes;
    return <_CarouselEntry>[
      if (topRoutes != null && topRoutes.isNotEmpty) _TopRoutesEntry(topRoutes),
      if (widget.showTraffic) const _TrafficEntry(),
      const _ProxyEntry(),
      for (final view in orderedCountries) _LocationEntry(view),
    ];
  }

  _CarouselSlot _createSlot(
    String key,
    _CarouselEntry entry, {
    required bool animate,
  }) {
    final shouldAnimate = animate && !MediaQuery.disableAnimationsOf(context);
    final controller = AnimationController(
      vsync: this,
      duration: _enterDuration,
      value: shouldAnimate ? 0 : 1,
    );
    if (shouldAnimate) controller.forward();
    return _CarouselSlot(key: key, entry: entry, controller: controller);
  }

  void _applyEntries(List<_CarouselEntry> entries, {bool animateNew = true}) {
    final oldByKey = <String, _CarouselSlot>{
      for (final slot in _slots) slot.key: slot,
    };
    final nextSlots = <_CarouselSlot>[];
    for (final entry in entries) {
      final key = _entryKey(entry);
      final existing = oldByKey.remove(key);
      if (existing != null) {
        existing.entry = entry;
        nextSlots.add(existing);
      } else {
        nextSlots.add(_createSlot(key, entry, animate: animateNew));
      }
    }
    for (final slot in oldByKey.values) {
      slot.controller.dispose();
    }
    _slots
      ..clear()
      ..addAll(nextSlots);
  }

  /// Reconciles the rendered slots with [next]. Removed cards fade out first;
  /// anything requested during that fade is applied when it finishes.
  void _syncEntries(List<_CarouselEntry> next) {
    if (_exiting) {
      _pendingEntries = next;
      return;
    }
    final nextKeys = next.map(_entryKey).toSet();
    final leaving = _slots
        .where((slot) => !nextKeys.contains(slot.key))
        .toList(growable: false);
    if (leaving.isNotEmpty && !MediaQuery.disableAnimationsOf(context)) {
      for (final slot in leaving) {
        slot.leaving = true;
        slot.controller.reverse();
      }
      _exiting = true;
      _pendingEntries = next;
      _exitTimer?.cancel();
      _exitTimer = Timer(_exitDuration, _finishExit);
      return;
    }
    _applyEntries(next);
  }

  void _finishExit() {
    if (!mounted) return;
    final leaving = _slots
        .where((slot) => slot.leaving)
        .toList(growable: false);
    final pending = _pendingEntries;
    setState(() {
      for (final slot in leaving) {
        _slots.remove(slot);
        slot.controller.dispose();
      }
      _exiting = false;
      _pendingEntries = null;
      _applyEntries(pending ?? _entriesFromWidget());
    });
  }

  void _markFocused(String key) {
    if (key == _trafficKey) _trafficFocused = true;
    if (key == _topRoutesKey) _topRoutesFocused = true;
  }

  double _offsetFor(int index) => index * (_cardWidth + _gap);

  void _animateToIndex(int index) {
    final controller = _controller;
    if (controller == null || !controller.hasClients) return;
    final target = _offsetFor(index)
        .clamp(0.0, controller.position.maxScrollExtent);
    if ((controller.offset - target).abs() < 0.5) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpTo(target);
      return;
    }
    controller.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  void _focusOnSlot(_CarouselSlot slot) {
    final index = _slots.indexOf(slot);
    if (index < 0) return;
    _centeredKey = slot.key;
    _centeredIndex = index;
    _animateToIndex(index);
  }

  Widget _buildCard(
    BuildContext context,
    _CarouselSlot slot, {
    required String? selectedKey,
  }) {
    final entry = slot.entry;
    switch (entry) {
      case _ProxyEntry():
        return const _HomeProxyCard(
          key: ValueKey<String>('home_location_card_proxy'),
        );
      case _TrafficEntry():
        return const _TrafficCardEntrance(
          key: ValueKey<String>('home_session_traffic_card'),
        );
      case _TopRoutesEntry(:final candidates):
        return BrickTopRoutesCard(
          key: const ValueKey<String>('home_top_routes_card'),
          candidates: candidates,
          isConnected: widget.isConnected,
          selectedCountryCode: widget.selectedCountryCode,
        );
      case _LocationEntry(:final view):
        final active = slot.key == selectedKey;
        return BrickLocationCard(
          key: ValueKey<String>('home_location_card_${view.countryCode}'),
          activeKey: const ValueKey<String>('home_active_server_card'),
          flagCode: view.countryCode,
          label: 'home.location_label'.tr(),
          name: view.name,
          selected: active,
          visual: widget.visual,
          chipLabel: active ? widget.chipLabel : null,
          semanticLabel: view.name,
          onTap: () {
            if (active) return;
            _focusOnSlot(slot);
            widget.onSelect(view);
          },
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entriesFromWidget();
    final selectedKey = widget.selectedCountryCode.isEmpty
        ? null
        : 'country:${widget.selectedCountryCode}';
    final selectedIndex = entries.indexWhere(
      (entry) => _entryKey(entry) == selectedKey,
    );
    final hasTopRoutes = entries.any((entry) => entry is _TopRoutesEntry);
    final trafficIndex = entries.indexWhere((entry) => entry is _TrafficEntry);
    final hasTraffic = trafficIndex >= 0;

    String? focusKey;
    if (!_exiting) {
      // Keep each one-shot focus marker honest so the next appearance can take
      // focus again.
      if (!hasTopRoutes) _topRoutesFocused = false;
      if (!hasTraffic || !widget.trafficFocusDue) _trafficFocused = false;

      final trafficIndexChanged =
          _lastTrafficIndex != null && _lastTrafficIndex != trafficIndex;
      _lastTrafficIndex = trafficIndex;
      final selectionChanged =
          _lastSelectedIndex != null && _lastSelectedIndex != selectedIndex;
      _lastSelectedIndex = selectedIndex;

      // Focus order:
      // - Two seconds after the Auto session turns green (`trafficFocusDue`),
      //   the row glides once to the Traffic card and stays there.
      // - Top Routes is focused once as soon as it appears (the user taps
      //   Connect and lands on the live ranking, first in the row).
      // - A selected country session glides to the selected server card once
      //   that card joins the row.
      // - When the selected card or Top Routes leaves the row, the row glides
      //   back to the Traffic card so a neighbour is not left centred.
      // - After these hand-offs the row stays fully under user control.
      if (hasTraffic && widget.trafficFocusDue && !_trafficFocused) {
        focusKey = _trafficKey;
      } else if (hasTopRoutes && !_topRoutesFocused) {
        focusKey = _topRoutesKey;
      } else if (!hasTopRoutes && selectionChanged && selectedKey != null) {
        focusKey = selectedKey;
      } else if (selectionChanged && selectedKey == null && hasTraffic) {
        focusKey = _trafficKey;
      } else if (trafficIndexChanged && selectedKey == null && hasTraffic) {
        focusKey = _trafficKey;
      } else if (_centeredKey == null && entries.isNotEmpty) {
        focusKey = selectedKey ?? _entryKey(entries.first);
      }
    }
    final focusIndex = focusKey == null
        ? -1
        : entries.indexWhere((entry) => _entryKey(entry) == focusKey);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        _cardWidth = math.min<double>(212, maxWidth * 0.56);
        final sidePadding = math.max<double>(20, (maxWidth - _cardWidth) / 2);

        final controller = _controller;
        if (controller == null) {
          final initialIndex = focusIndex >= 0 ? focusIndex : 0;
          _controller = ScrollController(
            initialScrollOffset: _offsetFor(initialIndex),
          );
          _centeredIndex = initialIndex;
          _centeredKey = entries.isEmpty
              ? null
              : _entryKey(
                  entries[initialIndex >= entries.length ? 0 : initialIndex],
                );
        } else if (!_exiting && focusKey != null && focusIndex >= 0) {
          if (focusKey != _centeredKey) {
            // If the previously centred card is still in the row at a new
            // index (e.g. Top Routes inserted in front of Traffic), re-anchor
            // the scroll to it first and then glide, so the row reads as a
            // smooth slide instead of a jump.
            final anchorIndex = _centeredKey == null
                ? -1
                : entries.indexWhere(
                    (entry) => _entryKey(entry) == _centeredKey,
                  );
            final oldCenteredIndex = _centeredIndex;
            if (anchorIndex >= 0 &&
                oldCenteredIndex != null &&
                controller.hasClients &&
                (controller.offset - _offsetFor(oldCenteredIndex)).abs() < 24) {
              final anchorOffset = _offsetFor(anchorIndex)
                  .clamp(0.0, controller.position.maxScrollExtent);
              if ((controller.offset - anchorOffset).abs() > 0.5) {
                controller.jumpTo(anchorOffset);
              }
            }
            _centeredKey = focusKey;
            _centeredIndex = focusIndex;
            _markFocused(focusKey);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _animateToIndex(focusIndex);
            });
          } else {
            final previous = _centeredIndex;
            _centeredIndex = focusIndex;
            _markFocused(focusKey);
            // The centred card's index may have shifted after a removal: glide
            // back when the row was resting on it and is not already there.
            final needsGlide =
                controller.hasClients &&
                (controller.offset - _offsetFor(focusIndex)).abs() > 0.5 &&
                (previous == null ||
                    (controller.offset - _offsetFor(previous)).abs() < 24);
            if (needsGlide) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _animateToIndex(focusIndex);
              });
            }
          }
        } else if (!_exiting && _centeredKey != null) {
          final centeredIndex = entries.indexWhere(
            (entry) => _entryKey(entry) == _centeredKey,
          );
          if (centeredIndex >= 0) _centeredIndex = centeredIndex;
        }

        return SizedBox(
          height: 212,
          child: ListView.separated(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: sidePadding),
            itemCount: _slots.length,
            separatorBuilder: (_, _) => const SizedBox(width: _gap),
            itemBuilder: (context, index) {
              final slot = _slots[index];
              return SizedBox(
                width: _cardWidth,
                child: IgnorePointer(
                  ignoring: slot.leaving,
                  child: _SlotTransition(
                    key: ValueKey<String>('home_carousel_slot_${slot.key}'),
                    controller: slot.controller,
                    child: _buildCard(context, slot, selectedKey: selectedKey),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// Maps the submitted candidate order and live native results into the
/// Route Radar card view model.
List<RouteRadarCandidate> _buildRouteRadarCandidates(
  List<String> countryCodes,
  List<UrlTestCandidateResult> results,
) {
  final byTag = <String, UrlTestCandidateResult>{
    for (final result in results) result.tag: result,
  };
  // Rank countries, not raw server entries: several candidates can share one
  // country, so keep the fastest answering server per country. A country is
  // only shown as timed out once every one of its candidates failed.
  final grouped = <String, RouteRadarCandidate>{};
  for (var index = 0; index < countryCodes.length; index++) {
    final code = countryCodes[index];
    final result = byTag['proxy-$index'];
    final unknown = code == ServerLocationParser.unknownCountryCode;
    final candidate = RouteRadarCandidate(
      countryCode: code,
      countryName: unknown
          ? 'servers.other_locations'.tr()
          : ServerLocationParser.countryNameForCode(code),
      delayMs: result?.delayMs ?? 0,
      testedAtSeconds: result?.testedAtSeconds ?? 0,
    );
    final existing = grouped[code];
    grouped[code] = existing == null
        ? candidate
        : _mergeRouteRadarCandidates(existing, candidate);
  }
  return grouped.values.toList(growable: false);
}

/// Combines two servers of the same country into one country entry.
RouteRadarCandidate _mergeRouteRadarCandidates(
  RouteRadarCandidate a,
  RouteRadarCandidate b,
) {
  if (a.isReachable && b.isReachable) {
    return a.delayMs <= b.delayMs ? a : b;
  }
  if (a.isReachable) return a;
  if (b.isReachable) return b;
  if (!a.isTested || !b.isTested) {
    // At least one server is still being tested: keep the country pending.
    return RouteRadarCandidate(
      countryCode: a.countryCode,
      countryName: a.countryName,
      delayMs: 0,
      testedAtSeconds: 0,
    );
  }
  return a;
}

/// Immutable view model describing exactly how the dial should render.
@immutable
final class _OrbViewModel {
  const _OrbViewModel({
    required this.state,
    required this.statusLabel,
    required this.atmosphereColor,
    this.actionHint,
    this.isDisabled = false,
  });

  final BrickOrbState state;
  final String statusLabel;
  final String? actionHint;
  final Color atmosphereColor;
  final bool isDisabled;
}

/// Maps authoritative engine/safety state to the dial view model.
///
/// Priority order mirrors the peripheral beacon in `app_shell.dart`: the
/// kill switch (fail-closed leak protection) outranks everything, then
/// auto-reconnect, then the engine's own state.
_OrbViewModel _resolveOrbViewModel({
  required ConnectionState? connectionState,
  required bool isChecking,
  required AutoReconnectState autoReconnect,
  required KillSwitchState killSwitch,
  required bool hasActiveServer,
  required BrickSemanticColors colors,
}) {
  final connectHint = hasActiveServer
      ? 'home.tap_to_connect'.tr()
      : 'home.select_server_hint'.tr();

  if (killSwitch is KillSwitchBlocking) {
    return _OrbViewModel(
      state: BrickOrbState.killSwitch,
      statusLabel: 'home.orb_status_kill_switch'.tr(),
      actionHint: 'home.tap_to_unblock'.tr(),
      atmosphereColor: colors.killSwitchActive,
    );
  }

  if (autoReconnect.isReconnecting) {
    return _OrbViewModel(
      state: BrickOrbState.reconnecting,
      statusLabel: 'connection.state_reconnecting'.tr(),
      actionHint: 'home.tap_to_cancel'.tr(),
      atmosphereColor: colors.stateConnecting,
    );
  }

  if (isChecking) {
    return _OrbViewModel(
      state: BrickOrbState.connecting,
      statusLabel: 'connection.state_checking'.tr(),
      atmosphereColor: colors.stateConnecting,
      isDisabled: true,
    );
  }

  if (connectionState is Connected) {
    return _OrbViewModel(
      state: BrickOrbState.connected,
      statusLabel: 'connection.state_connected'.tr(),
      actionHint: 'home.tap_to_disconnect'.tr(),
      atmosphereColor: colors.stateConnected,
    );
  }

  if (connectionState is Connecting) {
    return _OrbViewModel(
      state: BrickOrbState.connecting,
      statusLabel: 'connection.state_connecting'.tr(),
      actionHint: 'home.tap_to_cancel'.tr(),
      atmosphereColor: colors.stateConnecting,
    );
  }

  if (connectionState is Disconnecting) {
    return _OrbViewModel(
      state: BrickOrbState.disconnecting,
      statusLabel: 'connection.state_disconnecting'.tr(),
      atmosphereColor: colors.stateDisconnecting,
      isDisabled: true,
    );
  }

  if (connectionState is domain.Error) {
    return _OrbViewModel(
      state: BrickOrbState.error,
      statusLabel: 'connection.state_error'.tr(),
      actionHint: connectHint,
      atmosphereColor: colors.stateError,
    );
  }

  return _OrbViewModel(
    state: BrickOrbState.disconnected,
    statusLabel: 'connection.state_disconnected'.tr(),
    actionHint: connectHint,
    atmosphereColor: colors.brandBrick,
  );
}

/// Selects a location tapped in the Home carousel.
///
/// Selection is intentionally simple: it only stores the chosen target.
/// Connecting stays an explicit action on the dial button.
Future<void> _selectHomeLocation(WidgetRef ref, String countryCode) async {
  final target = countryCode.isEmpty
      ? const SmartAutoTarget()
      : CountryTarget(countryCode);
  if (ref.read(selectedLocationProvider).storageKey == target.storageKey) {
    return;
  }
  unawaited(HapticFeedback.selectionClick());
  await ref.read(selectedLocationProvider.notifier).selectLocation(target);
}

/// Dispatches a connect command and surfaces diagnostics on rejection.
///
/// The accepted result is intentionally discarded: acceptance is not
/// connection (`VpnEngine` Invariant 1).
Future<void> _connect(
  BuildContext context,
  WidgetRef ref,
  ConnectionLocationTarget locationTarget,
) async {
  final result = await ref
      .read(connectionControllerProvider.notifier)
      .connectForTarget(locationTarget);
  if (context.mounted && result is! VpnCommandAccepted) {
    AppFeedback.showError(context, ErrorMapper.mapToUserMessage(result));
  }
}

Future<void> _switchToSmartAuto(WidgetRef ref) async {
  await ref.read(selectedLocationProvider.notifier).selectAuto();
  await ref
      .read(connectionControllerProvider.notifier)
      .connectForTarget(const SmartAutoTarget());
}

/// Dispatches a disconnect command (which also cancels reconnect and unblocks
/// kill-switch lockdown) and surfaces diagnostics on rejection.
Future<void> _disconnect(BuildContext context, WidgetRef ref) async {
  final result = await ref
      .read(connectionControllerProvider.notifier)
      .disconnect();
  if (context.mounted && result is! VpnCommandAccepted) {
    AppFeedback.showError(context, ErrorMapper.mapToUserMessage(result));
  }
}
