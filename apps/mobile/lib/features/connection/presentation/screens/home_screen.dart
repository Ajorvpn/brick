// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:core_domain/core_domain.dart'
    show
        AmneziaWgOutbound,
        Connected,
        Connecting,
        ConnectionState,
        Disconnecting,
        PlatformError;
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
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/features/connection/domain/entities/connection_location_target.dart';
import 'package:mobile/features/connection/domain/entities/saved_server.dart';
import 'package:mobile/features/connection/domain/formatters/traffic_formatter.dart';
import 'package:mobile/features/connection/domain/services/connection_candidate_pool_builder.dart';
import 'package:mobile/features/connection/presentation/providers/active_outbound_country_provider.dart';
import 'package:mobile/features/connection/presentation/providers/active_server_provider.dart';
import 'package:mobile/features/connection/presentation/providers/auto_reconnect_provider.dart';
import 'package:mobile/features/connection/presentation/providers/connection_controller_provider.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/connection/presentation/providers/kill_switch_provider.dart';
import 'package:mobile/features/connection/presentation/providers/route_latency_provider.dart';
import 'package:mobile/features/connection/presentation/providers/saved_servers_provider.dart';
import 'package:mobile/features/connection/presentation/providers/session_duration_provider.dart';
import 'package:mobile/features/connection/presentation/providers/url_test_results_provider.dart';
import 'package:mobile/features/connection/presentation/widgets/proxy_sharing_card.dart';
import 'package:mobile/features/connection/presentation/widgets/route_radar_card.dart';
import 'package:mobile/features/connection/presentation/widgets/session_traffic_card.dart';
import 'package:mobile/features/connection/presentation/widgets/top_routes_card.dart';
import 'package:mobile/features/servers/domain/models/server_location_group.dart';
import 'package:mobile/features/updater/presentation/widgets/update_banner.dart';
import 'package:ui_theme/ui_theme.dart';

/// Snappy ease-out shared by the Home card, dot, banner and timer
/// transitions (the preview's `cubic-bezier(.2,.85,.25,1)`).
const Curve _homeTransitionCurve = Cubic(0.2, 0.85, 0.25, 1);

/// Home screen for the `connection` feature — the app's primary connection
/// dashboard with the preview "Midnight Ember" layout.
///
/// Layout: a large two-line heading and the active location name, the power
/// dial, the session timer row, the kill switch banner when traffic is
/// blocked, and a horizontally scrolling card carousel with page dots below
/// it anchored just above the dock.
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
/// `sessionTrafficMetricsProvider`; those live inside the leaf timer and the
/// `const` `SessionTrafficCard()` widget.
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

  /// Last successful Auto ranking. Kept after disconnect and restored after
  /// an app restart from preferences; replaced by the next Auto test.
  List<RouteRadarCandidate>? _lastRouteRadarCandidates;
  String? _persistedTopRoutesJson;

  @override
  void initState() {
    super.initState();
    final storedJson = ref
        .read(appPreferencesRepositoryProvider)
        .getLastTopRoutesJson();
    _persistedTopRoutesJson = storedJson;
    _lastRouteRadarCandidates = decodeTopRoutesJson(storedJson);
  }

  void _rememberTopRoutes(List<RouteRadarCandidate> candidates) {
    _lastRouteRadarCandidates = candidates;
    final json = encodeTopRoutesJson(candidates);
    if (json == _persistedTopRoutesJson) return;
    _persistedTopRoutesJson = json;
    unawaited(
      ref.read(appPreferencesRepositoryProvider).setLastTopRoutesJson(json),
    );
  }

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
    final savedServerEntries =
        ref.watch(savedServersProvider).value ?? const <SavedServer>[];

    final isSmartAutoTarget = locationTarget is SmartAutoTarget;
    final liveRadarCandidates = isSmartAutoTarget && autoCandidates.isNotEmpty
        ? _buildRouteRadarCandidates(autoCandidates, urlTestResults)
        : null;
    final autoSessionActive =
        liveRadarCandidates != null &&
        liveRadarCandidates.isNotEmpty &&
        (connectionState is Connecting || connectionState is Connected);
    // Remember the ranking as soon as the Auto test has real results. Pending
    // rows during a new test must not overwrite the saved ranking.
    if (autoSessionActive &&
        liveRadarCandidates.any((candidate) => candidate.isTested)) {
      _rememberTopRoutes(liveRadarCandidates);
    }

    final displayRadarCandidates = autoSessionActive
        ? liveRadarCandidates
        : _lastRouteRadarCandidates;
    final isConnected = connectionState is Connected;
    // Top Routes is always first when there is data: live Auto results, the
    // last saved ranking, or a multi-country preview before the first test.
    // It stays in place through connecting/connected for every target.
    final previewTopRoutes = _lastRouteRadarCandidates == null
        ? _buildPreviewTopRoutes(
            activeServer: activeServer,
            savedServers: savedServerEntries,
          )
        : null;
    final visibleTopRoutes = autoSessionActive
        ? liveRadarCandidates
        : (_lastRouteRadarCandidates ?? previewTopRoutes);
    final showTopRoutes =
        visibleTopRoutes != null && visibleTopRoutes.isNotEmpty;
    // Stay on Top Routes through the whole connecting phase, then hold it for
    // 2 seconds after the session turns green before moving to Traffic.
    if (!autoSessionActive || !isConnected) {
      _resetTrafficFocus();
    } else {
      _startTrafficFocusLinger();
    }

    final isConnectedOrConnecting =
        isConnected ||
        connectionState is Connecting ||
        autoReconnect.isReconnecting;

    final orbViewModel = _resolveOrbViewModel(
      connectionState: connectionState,
      isChecking: isChecking,
      autoReconnect: autoReconnect,
      killSwitch: killSwitch,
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
              child: LayoutBuilder(
                builder: (context, viewport) {
                  // `extendBody` floats the dock over this scrollable, so the
                  // bottom inset carries dock + gesture area and leaves 20dp
                  // between the page dots and the dock track.
                  final bottomInset = MediaQuery.paddingOf(context).bottom + 98;
                  // Fill the viewport on tall screens: the dial and timer stay
                  // at the top, while `spaceBetween` anchors the cards (and
                  // dots) right above the dock instead of floating them up
                  // under the timer row.
                  final minHeight = math.max<double>(
                    0,
                    viewport.maxHeight - BrickSpacing.xs - bottomInset,
                  );
                  return SingleChildScrollView(
                    padding: EdgeInsets.only(
                      top: BrickSpacing.xs,
                      bottom: bottomInset,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: minHeight),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildHeading(
                                context,
                                locationName: activeLocation.name,
                              ),
                              const SizedBox(height: 4),
                              Center(
                                child: BrickPowerDial(
                                  key: orbKey,
                                  state: orbViewModel.state,
                                  onTap: orbOnTap,
                                  semanticLabel: orbSemanticLabel,
                                ),
                              ),
                              _TimerRowCollapse(
                                visible:
                                    orbViewModel.state !=
                                    BrickOrbState.killSwitch,
                                child: _buildTimerRow(context),
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const UpdateBanner(),
                              const _HomeKillSwitchBanner(),
                              const SizedBox(height: 8),
                              if (activeServer != null)
                                _buildLocationSlot(
                                  context,
                                  locations: homeLocations,
                                  selectedCountryCode:
                                      activeLocation.countryCode,
                                  visual: visual,
                                  topRoutes: showTopRoutes
                                      ? visibleTopRoutes
                                      : null,
                                  topRoutesLive: autoSessionActive,
                                  showTraffic: true,
                                  trafficFocusDue: _trafficFocusDue,
                                  isConnected: isConnected,
                                  onSelect: (location) => unawaited(
                                    _selectHomeLocation(
                                      ref,
                                      location.countryCode,
                                    ),
                                  ),
                                )
                              else
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                  ),
                                  child: _buildNoServerCard(
                                    context,
                                    status: serversStatus,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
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
    required List<RouteRadarCandidate>? topRoutes,
    required bool topRoutesLive,
    required bool showTraffic,
    required bool trafficFocusDue,
    required bool isConnected,
    required ValueChanged<_HomeLocationView> onSelect,
  }) {
    return _LocationCarousel(
      key: const ValueKey<String>('home_location_slot_carousel'),
      locations: locations,
      selectedCountryCode: selectedCountryCode,
      visual: visual,
      topRoutes: topRoutes,
      topRoutesLive: topRoutesLive,
      showTraffic: showTraffic,
      trafficFocusDue: trafficFocusDue,
      isConnected: isConnected,
      onSelect: onSelect,
    );
  }

  /// `Time` label on the start side and the 40sp mono session clock on the
  /// end side — the dashboard-style row that anchors the session.
  Widget _buildTimerRow(BuildContext context) {
    final colors = context.brickColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 46, 24, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                'home.time_label'.tr(),
                key: const ValueKey<String>('home_time_label'),
                maxLines: 1,
                style: BrickTypography.uiStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w500,
                  color: colors.textPrimary,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerEnd,
              child: _HomeSessionTimer(color: colors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  /// Large two-line heading and the active location name.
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(BrickRadius.carouselCard),
          border: Border.all(color: colors.glassBorder),
        ),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BrickSkeletonBox(width: 84, height: 12, borderRadius: 8),
            SizedBox(height: 10),
            BrickSkeletonBox(width: 124, height: 28, borderRadius: 8),
            Spacer(),
            BrickSkeletonBox(height: 14, borderRadius: 8),
            SizedBox(height: 10),
            BrickSkeletonBox(width: 156, height: 14, borderRadius: 8),
          ],
        ),
      );
    }

    if (status.hasError) {
      return BrickGlassCard(
        isSelected: true,
        accentColor: colors.stateError,
        child: Text('connection.load_failed'.tr()),
      );
    }

    return Container(
      key: const ValueKey<String>('home_empty_server_card'),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(BrickRadius.carouselCard),
        border: Border.all(color: colors.glassBorder),
        boxShadow: [
          BoxShadow(
            color: colors.tintedShadow,
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.brandBrickSoft,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: colors.glassBorder),
            ),
            child: BrickIcon(
              BrickGlyphs.globe,
              size: 20,
              color: colors.brandBrick,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'connection.no_servers'.tr(),
            textAlign: TextAlign.center,
            style: BrickTypography.uiStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'home.choose_server_subtitle'.tr(),
            textAlign: TextAlign.center,
            style: BrickTypography.uiStyle(
              fontSize: 12,
              fontWeight: FontWeight.w400,
              color: colors.textMuted,
              height: 1.75,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const ValueKey<String>('home_browse_servers_button'),
              style: FilledButton.styleFrom(
                backgroundColor: colors.brandBrick,
                foregroundColor: colors.onAccent,
                minimumSize: const Size.fromHeight(BrickSpacing.minTouchTarget),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                textStyle: const TextStyle(
                  fontFamily: BrickTypography.primaryFontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: () => context.go('/servers'),
              icon: const Icon(BrickIcons.public, size: 17),
              label: Text('home.browse_servers'.tr()),
            ),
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

/// Collapses the `Time` row smoothly when the kill switch hides it: the row
/// folds away (height) while fading out, and unfolds when the block clears.
class _TimerRowCollapse extends StatefulWidget {
  const _TimerRowCollapse({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  State<_TimerRowCollapse> createState() => _TimerRowCollapseState();
}

class _TimerRowCollapseState extends State<_TimerRowCollapse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    value: widget.visible ? 1 : 0,
  );
  late final CurvedAnimation _height = CurvedAnimation(
    parent: _controller,
    curve: _homeTransitionCurve,
  );
  late final CurvedAnimation _opacity = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0, 0.76, curve: Curves.easeOut),
  );

  @override
  void didUpdateWidget(covariant _TimerRowCollapse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible == widget.visible) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = widget.visible ? 1 : 0;
      return;
    }
    if (widget.visible) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _height.dispose();
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizeTransition(
      sizeFactor: _height,
      alignment: AlignmentDirectional.topStart,
      child: FadeTransition(opacity: _opacity, child: widget.child),
    );
  }
}

/// Compact kill-switch banner shown above the carousel while traffic is
/// blocked. Tapping the button disconnects and unblocks in one step.
class _HomeKillSwitchBanner extends ConsumerWidget {
  const _HomeKillSwitchBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final killSwitch = ref.watch(killSwitchProvider);
    if (killSwitch is! KillSwitchBlocking) {
      return const SizedBox.shrink();
    }
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final accent = colors.killSwitchActive;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 400),
      curve: _homeTransitionCurve,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, -8 * (1 - t)),
          child: child,
        ),
      ),
      child: Container(
        key: const ValueKey<String>('kill_switch_blocking_banner'),
        margin: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: isDark ? 0.14 : 0.10),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: accent.withValues(alpha: isDark ? 0.32 : 0.28),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(BrickIcons.warning, size: 15, color: accent),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'connection.kill_switch_blocking_title'.tr(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: BrickTypography.uiStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            FilledButton(
              key: const ValueKey<String>('kill_switch_unblock_button'),
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: colors.onAccent,
                minimumSize: const Size(BrickSpacing.minTouchTarget, 32),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontFamily: BrickTypography.primaryFontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: () {
                unawaited(
                  ref.read(connectionControllerProvider.notifier).disconnect(),
                );
              },
              child: Text('connection.kill_switch_unblock'.tr()),
            ),
          ],
        ),
      ),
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
    required this.topRoutes,
    required this.topRoutesLive,
    required this.showTraffic,
    required this.trafficFocusDue,
    required this.isConnected,
    required this.onSelect,
  });

  final List<_HomeLocationView> locations;
  final String selectedCountryCode;
  final BrickStateVisual visual;

  /// Latest Auto ranking, shown as the first card until the next test replaces
  /// it. `null` hides the card.
  final List<RouteRadarCandidate>? topRoutes;

  /// Whether [topRoutes] are live Auto results for the current session (as
  /// opposed to the idle preview or the last saved ranking). Live results own
  /// the focus; a preview must not pull focus away from a selected country.
  final bool topRoutesLive;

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

/// Slides, fades and scales a card in when it joins the row and out when it
/// leaves.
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
        final t = _homeTransitionCurve.transform(
          controller.value.clamp(0.0, 1.0),
        );
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 10 * (1 - t)),
            child: Transform.scale(scale: 0.94 + 0.06 * t, child: child),
          ),
        );
      },
      child: child,
    );
  }
}

class _LocationCarouselState extends State<_LocationCarousel>
    with TickerProviderStateMixin {
  static const double _gap = 12;

  /// Card height inside the horizontal carousel.
  static const double _cardHeight = 212;

  /// Vertical padding inside the scroll viewport (the preview's 10 / 20) so
  /// the cards' state glow can fade out naturally instead of being clipped at
  /// the top/bottom edge.
  static const double _glowTop = 10;
  static const double _glowBottom = 20;
  static const Duration _enterDuration = Duration(milliseconds: 460);
  static const Duration _exitDuration = Duration(milliseconds: 180);
  static const String _topRoutesKey = 'top_routes';
  static const String _trafficKey = 'traffic';
  static const String _proxyKey = 'proxy';

  ScrollController? _controller;
  double _cardWidth = 212;
  int? _centeredIndex;
  String? _centeredKey;

  /// Index of the card nearest the centre, driving the page dots.
  int _dotIndex = 0;

  /// True once the row has already glided to the traffic card for this
  /// session, so the card is focused exactly once and never fights the user.
  bool _trafficFocused = false;

  /// True once the row has already glided to the Top Routes card, so it is
  /// focused exactly once per appearance.
  bool _topRoutesFocused = false;

  /// Previous connected state, so a disconnect re-arms Top Routes focus once
  /// without fighting the user while the row stays idle.
  bool _wasConnected = false;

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

  void _onScroll() {
    final controller = _controller;
    if (controller == null || !controller.hasClients || _slots.isEmpty) return;
    final step = _cardWidth + _gap;
    if (step <= 0) return;
    final index = (controller.offset / step).round().clamp(
      0,
      _slots.length - 1,
    );
    if (index != _dotIndex) setState(() => _dotIndex = index);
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
        slot.controller
          ..duration = _exitDuration
          ..reverse();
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
        return const BrickProxySharingCard(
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
    // Keep each one-shot focus marker honest so the next appearance can take
    // focus again. Focus also runs while cards fade out, so a disconnect
    // starts gliding back to Top Routes right away.
    if (!hasTopRoutes) _topRoutesFocused = false;
    if (_wasConnected && !widget.isConnected) _topRoutesFocused = false;
    _wasConnected = widget.isConnected;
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
    //   Connect and lands on the live ranking, first in the row), and again
    //   when the session ends and the row returns to idle.
    // - A selected country session glides to the selected server card once
    //   that card joins the row.
    // - When the selected card or Top Routes leaves the row, the row glides
    //   back to the Traffic card so a neighbour is not left centred.
    // - After these hand-offs the row stays fully under user control.
    if (hasTraffic && widget.trafficFocusDue && !_trafficFocused) {
      focusKey = _trafficKey;
    } else if (hasTopRoutes && !_topRoutesFocused) {
      focusKey = _topRoutesKey;
    } else if (selectionChanged &&
        selectedKey != null &&
        !(hasTopRoutes && widget.topRoutesLive)) {
      focusKey = selectedKey;
    } else if (selectionChanged && selectedKey == null && hasTraffic) {
      focusKey = _trafficKey;
    } else if (trafficIndexChanged && selectedKey == null && hasTraffic) {
      focusKey = _trafficKey;
    } else if (_centeredKey == null && entries.isNotEmpty) {
      focusKey = selectedKey ?? _entryKey(entries.first);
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
          )..addListener(_onScroll);
          _centeredIndex = initialIndex;
          _dotIndex = initialIndex;
          _centeredKey = entries.isEmpty
              ? null
              : _entryKey(
                  entries[initialIndex >= entries.length ? 0 : initialIndex],
                );
          if (_centeredKey != null) _markFocused(_centeredKey!);
        } else if (focusKey != null && focusIndex >= 0) {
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

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: _cardHeight + _glowTop + _glowBottom,
              child: ListView.separated(
                controller: _controller,
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.fromLTRB(
                  sidePadding,
                  _glowTop,
                  sidePadding,
                  _glowBottom,
                ),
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
                        child: _buildCard(
                          context,
                          slot,
                          selectedKey: selectedKey,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 2),
            if (_slots.length > 1)
              _CarouselDots(
                count: _slots.length,
                activeIndex: _dotIndex.clamp(0, _slots.length - 1),
                accent: widget.visual.accent,
              ),
          ],
        );
      },
    );
  }
}

/// Page dots under the carousel: the centred card is a wide accent pill.
///
/// Dots are keyed by position so the active capsule morphs in place while the
/// row is swiped, and a dot that joins the row (a new card was added) scales
/// and fades in instead of popping.
class _CarouselDots extends StatelessWidget {
  const _CarouselDots({
    required this.count,
    required this.activeIndex,
    required this.accent,
  });

  final int count;
  final int activeIndex;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return SizedBox(
      height: 12,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < count; i++) ...[
            if (i > 0) const SizedBox(width: 5),
            _CarouselDot(
              key: ValueKey<int>(i),
              active: i == activeIndex,
              accent: accent,
              idleColor: colors.textMuted.withValues(alpha: 0.35),
            ),
          ],
        ],
      ),
    );
  }
}

/// One page dot: enters with a scale-in, then morphs its width between the
/// small idle dot and the wide accent capsule.
class _CarouselDot extends StatefulWidget {
  const _CarouselDot({
    super.key,
    required this.active,
    required this.accent,
    required this.idleColor,
  });

  final bool active;
  final Color accent;
  final Color idleColor;

  @override
  State<_CarouselDot> createState() => _CarouselDotState();
}

class _CarouselDotState extends State<_CarouselDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  late final CurvedAnimation _enterCurve = CurvedAnimation(
    parent: _enter,
    curve: _homeTransitionCurve,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _enter.value = 1;
    } else {
      _enter.forward();
    }
  }

  @override
  void dispose() {
    _enterCurve.dispose();
    _enter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ScaleTransition(
      scale: _enterCurve,
      child: FadeTransition(
        opacity: _enterCurve,
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 300),
          curve: _homeTransitionCurve,
          width: widget.active ? 16 : 5,
          height: 5,
          decoration: BoxDecoration(
            color: widget.active ? widget.accent : widget.idleColor,
            borderRadius: BorderRadius.circular(BrickRadius.pill),
          ),
        ),
      ),
    );
  }
}

/// Pending Top Routes preview shown on a disconnected Home.
///
/// Mirrors the candidate pool an Auto connect would submit, with every route
/// still pending (`···`). Once a test runs, the live results replace it; the
/// last ranking stays on the card after disconnect until the next test.
List<RouteRadarCandidate> _buildIdleTopRoutes({
  required SavedServerProfile? activeServer,
  required List<SavedServer> savedServers,
  required ConnectionLocationTarget target,
}) {
  final eligible = savedServers
      .whereType<SavedServerProfile>()
      .map((entry) => entry.profile)
      .where((profile) => profile.config is! AmneziaWgOutbound)
      .toList(growable: false);
  final fallback = activeServer?.profile;
  final primary = fallback != null && fallback.config is! AmneziaWgOutbound
      ? fallback
      : (eligible.isNotEmpty ? eligible.first : fallback);
  if (primary == null) return const <RouteRadarCandidate>[];
  final restrictToCountryCode = switch (target) {
    SmartAutoTarget() => null,
    CountryTarget(:final countryCode) => countryCode.trim().toUpperCase(),
  };
  final pool = ConnectionCandidatePoolBuilder.buildCandidatePool(
    primary: primary,
    allServers: eligible,
    restrictToCountryCode: restrictToCountryCode,
  );
  if (pool.isEmpty) return const <RouteRadarCandidate>[];
  final countryCodes = pool
      .map((profile) => ServerLocationParser.parse(profile.name).countryCode)
      .toList(growable: false);
  return _buildRouteRadarCandidates(
    countryCodes,
    const <UrlTestCandidateResult>[],
  );
}

/// Pending Top Routes preview for the disconnected Home before the first test.
///
/// Uses the same multi-country candidate pool a Smart Auto connect would
/// submit, with every route still pending (`···`).
List<RouteRadarCandidate> _buildPreviewTopRoutes({
  required SavedServerProfile? activeServer,
  required List<SavedServer> savedServers,
}) {
  return _buildIdleTopRoutes(
    activeServer: activeServer,
    savedServers: savedServers,
    target: const SmartAutoTarget(),
  );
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
  const _OrbViewModel({required this.state, this.isDisabled = false});

  final BrickOrbState state;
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
}) {
  if (killSwitch is KillSwitchBlocking) {
    return const _OrbViewModel(state: BrickOrbState.killSwitch);
  }

  if (autoReconnect.isReconnecting) {
    return const _OrbViewModel(state: BrickOrbState.reconnecting);
  }

  if (isChecking) {
    return const _OrbViewModel(
      state: BrickOrbState.connecting,
      isDisabled: true,
    );
  }

  if (connectionState is Connected) {
    return const _OrbViewModel(state: BrickOrbState.connected);
  }

  if (connectionState is Connecting) {
    return const _OrbViewModel(state: BrickOrbState.connecting);
  }

  if (connectionState is Disconnecting) {
    return const _OrbViewModel(
      state: BrickOrbState.disconnecting,
      isDisabled: true,
    );
  }

  if (connectionState is domain.Error) {
    return const _OrbViewModel(state: BrickOrbState.error);
  }

  return const _OrbViewModel(state: BrickOrbState.disconnected);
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
