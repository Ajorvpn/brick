// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:core_domain/core_domain.dart'
    show Connected, Connecting, ConnectionState, PlatformError;
import 'package:core_domain/core_domain.dart' as domain show Error;
import 'package:core_vpn_engine/core_vpn_engine.dart' show VpnCommandAccepted;
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/presentation/utils/app_feedback.dart';
import 'package:mobile/core/presentation/utils/error_mapper.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/features/connection/domain/entities/connection_location_target.dart';
import 'package:mobile/features/connection/domain/entities/saved_server.dart';
import 'package:mobile/features/connection/presentation/providers/active_outbound_country_provider.dart';
import 'package:mobile/features/connection/presentation/providers/active_server_provider.dart';
import 'package:mobile/features/connection/presentation/providers/auto_reconnect_provider.dart';
import 'package:mobile/features/connection/presentation/providers/connection_controller_provider.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/connection/presentation/providers/route_latency_provider.dart';
import 'package:mobile/features/connection/presentation/providers/temporarily_unavailable_countries_provider.dart';
import 'package:mobile/features/connection/presentation/widgets/route_radar_card.dart'
    show RouteRadarCandidate;
import 'package:mobile/features/servers/data/services/built_in_directory_sync_service.dart';
import 'package:mobile/features/servers/domain/built_in_feed_config.dart';
import 'package:mobile/features/servers/domain/entities/subscription_metadata.dart';
import 'package:mobile/features/servers/domain/models/server_location_group.dart';
import 'package:mobile/features/servers/presentation/providers/built_in_directory_sync_provider.dart';
import 'package:mobile/features/servers/presentation/providers/server_list_provider.dart';
import 'package:mobile/features/servers/presentation/providers/server_management_controller.dart';
import 'package:mobile/features/servers/presentation/widgets/update_servers_disclosure_sheet.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok;
import 'package:ui_theme/ui_theme.dart';

/// Screen showing high-level VPN location selection (`Smart Auto` + countries).
///
/// Obsidian Glass consumer selector:
/// 1. Reactive Riverpod integration via [groupedServerListProvider] and
///    [resolvedLocationTargetProvider].
/// 2. Header with the screen title and a live connection status pill.
/// 3. Pill search field across `Smart Auto` and country names/codes.
/// 4. Hero `Smart Auto` card with a live state badge and resolved-country
///    subtitle.
/// 5. Linked subscription feeds with refresh and cascade-delete actions.
/// 6. Unreadable-server recovery rows without credential leakage.
/// 7. `LOCATIONS` section with a Fastest / A–Z sort toggle and country rows
///    showing a bundled flag, reachability dot, and measured latency.
class ServersScreen extends ConsumerStatefulWidget {
  /// Creates the servers screen.
  const ServersScreen({super.key});

  @override
  ConsumerState<ServersScreen> createState() => _ServersScreenState();
}

enum _LocationSort { fastest, alphabetical }

class _ServersScreenState extends ConsumerState<ServersScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  _LocationSort _sortMode = _LocationSort.fastest;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(connectionControllerProvider);
    ref.listen<AsyncValue<ConnectionState>>(connectionStateProvider, (
      previous,
      next,
    ) {
      final state = next.value;
      if (state is domain.Error &&
          state.reason is PlatformError &&
          (state.reason as PlatformError).detail.contains(
            'DATA_PLANE_UNREACHABLE',
          ) &&
          TickerMode.valuesOf(context).enabled) {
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
              onPressed: () {
                unawaited(() async {
                  await ref
                      .read(selectedLocationProvider.notifier)
                      .selectAuto();
                  await ref
                      .read(connectionControllerProvider.notifier)
                      .connectForTarget(const SmartAutoTarget());
                }());
              },
            ),
          );
        }
      }
    });

    final listAsync = ref.watch(groupedServerListProvider);
    final data = listAsync.value;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context),
            _buildDirectorySyncBanner(context, data),
            Expanded(
              child: listAsync.when(
                loading: () => _buildLoadingSkeleton(context),
                error: (error, _) =>
                    Center(child: Text('connection.load_failed'.tr())),
                data: (data) {
                  if (data.isEmpty) {
                    return _buildEmptyState(context, data);
                  }
                  return _buildPopulatedBrowser(context, data);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Header
  // ---------------------------------------------------------------------------

  Widget _buildHeader(BuildContext context) {
    final colors = context.brickColors;
    final connectionState = ref.watch(connectionStateProvider).value;
    final isConnected = connectionState is Connected;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: BrickSpacing.maxReadableWidth,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'servers.title'.tr(),
                  style: BrickTypography.uiStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                    height: 1.2,
                    letterSpacing: -0.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerEnd,
                  child: _ConnectionStatusPill(isConnected: isConnected),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Runs a manual directory refresh.
  ///
  /// The Play-compliant disclosure is shown once, on the first manual sync;
  /// afterwards `Update Servers` refreshes immediately. Automatic background
  /// refreshes are governed by the same 30-minute throttle either way.
  Future<void> _handleUpdateServers(BuildContext context) async {
    final preferences = ref.read(appPreferencesRepositoryProvider);
    if (!preferences.hasAcceptedDirectorySync()) {
      final accepted = await UpdateServersDisclosureSheet.show(context);
      if (accepted != true) return;
      await preferences.setDirectorySyncAccepted(accepted: true);
      if (!context.mounted) return;
    }

    final result = await ref
        .read(builtInDirectorySyncControllerProvider)
        .forceSync();

    if (!context.mounted) return;

    switch (result) {
      case DirectorySyncSuccess(:final serverCount):
        ref.read(temporarilyUnavailableCountriesProvider.notifier).clearAll();
        AppFeedback.showSuccess(
          context,
          'servers.sync_success'.tr(namedArgs: {'count': '$serverCount'}),
        );
      case DirectorySyncSkipped():
        // Not reachable from a manual tap, but exhaustive by construction.
        break;
      case DirectorySyncFailure():
        // Cached servers are still on screen: say so rather than implying the
        // list is gone. The inline offline/retry banner covers the empty case.
        final controller = ref.read(builtInDirectorySyncControllerProvider);
        AppFeedback.showInfo(
          context,
          (controller.serverCount > 0
                  ? 'servers.sync_cached_notice'
                  : 'servers.sync_failed_offline')
              .tr(),
        );
    }
  }

  /// Calm, non-blocking status line for the built-in server directory.
  ///
  /// Shows progress only while a sync is actually running, and an offline/retry
  /// hint only when the list is completely empty — a cached directory is never
  /// announced with extra chrome the user did not ask for.
  Widget _buildDirectorySyncBanner(
    BuildContext context,
    GroupedServerList? data,
  ) {
    final controller = ref.watch(builtInDirectorySyncControllerProvider);
    final colors = context.brickColors;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final isSyncing = controller.isSyncing;
        final isEmpty = data?.isEmpty ?? true;
        if (!isSyncing && !(controller.hasFailed && isEmpty)) {
          return const SizedBox.shrink();
        }

        final label = isSyncing
            ? 'servers.sync_in_progress'.tr()
            : 'servers.sync_failed_offline'.tr();

        return Padding(
          key: const ValueKey<String>('servers_directory_sync_banner'),
          padding: const EdgeInsets.fromLTRB(
            BrickSpacing.md,
            0,
            BrickSpacing.md,
            BrickSpacing.xs,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: BrickSpacing.maxReadableWidth,
              ),
              child: Row(
                children: [
                  if (isSyncing)
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.brandBrick,
                      ),
                    )
                  else
                    BrickIcon(
                      BrickGlyphs.cloudOff,
                      size: 16,
                      color: colors.textMuted,
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      style: BrickTypography.uiStyle(
                        fontSize: BrickTypography.sizeLabel,
                        fontWeight: FontWeight.w400,
                        color: colors.textSecondary,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Loading skeleton
  // ---------------------------------------------------------------------------

  /// Shimmer placeholders shaped like the populated browser (search pill, Auto
  /// hero card, and country rows) so the first paint matches the loaded layout.
  Widget _buildLoadingSkeleton(BuildContext context) {
    final colors = context.brickColors;
    final radius = BorderRadius.circular(BrickRadius.row);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: BrickSpacing.maxReadableWidth,
        ),
        child: ListView(
          key: const ValueKey<String>('servers_loading_skeleton'),
          padding: const EdgeInsets.fromLTRB(
            BrickSpacing.md,
            0,
            BrickSpacing.md,
            BrickSpacing.xl,
          ),
          children: [
            const BrickSkeletonBox(
              height: 50,
              borderRadius: BrickRadius.searchPill,
            ),
            const SizedBox(height: BrickSpacing.sm),
            const BrickSkeletonBox(height: 118, borderRadius: BrickRadius.row),
            const SizedBox(height: BrickSpacing.sm),
            for (var i = 0; i < 4; i++) ...[
              Container(
                height: 68,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: radius,
                  border: Border.all(color: colors.glassBorder),
                ),
                child: const Row(
                  children: [
                    BrickSkeletonBox(width: 46, height: 34, borderRadius: 10),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FractionallySizedBox(
                            widthFactor: 0.46,
                            alignment: AlignmentDirectional.centerStart,
                            child: BrickSkeletonBox(
                              height: 13,
                              borderRadius: 8,
                            ),
                          ),
                          SizedBox(height: 7),
                          FractionallySizedBox(
                            widthFactor: 0.3,
                            alignment: AlignmentDirectional.centerStart,
                            child: BrickSkeletonBox(
                              height: 10,
                              borderRadius: 8,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: 12),
                    BrickSkeletonBox(width: 30, height: 30, borderRadius: 15),
                  ],
                ),
              ),
              const SizedBox(height: BrickSpacing.xs),
            ],
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Empty state
  // ---------------------------------------------------------------------------

  Widget _buildEmptyState(BuildContext context, GroupedServerList data) {
    final colors = context.brickColors;

    return Center(
      key: const ValueKey<String>('servers_empty_state'),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          BrickSpacing.lg,
          BrickSpacing.lg,
          BrickSpacing.lg,
          MediaQuery.paddingOf(context).bottom + BrickSpacing.lg,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: BrickSpacing.maxReadableWidth,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  color: colors.brandBrickSoft,
                  border: Border.all(
                    color: colors.brandBrick.withValues(alpha: 0.5),
                  ),
                ),
                child: const Center(child: BrickEmblemPlaceholder(size: 54)),
              ),
              const SizedBox(height: 18),
              Text(
                'servers.empty_title'.tr(),
                style: BrickTypography.uiStyle(
                  fontSize: BrickTypography.sizeTitle,
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                  height: 1.4,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Text(
                  'servers.empty_subtitle'.tr(),
                  style: BrickTypography.uiStyle(
                    fontSize: BrickTypography.sizeBody,
                    fontWeight: FontWeight.w400,
                    color: colors.textMuted,
                    height: 1.8,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 22),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: FilledButton.icon(
                  key: const ValueKey<String>('servers_empty_update_button'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      BrickSpacing.minTouchTarget,
                    ),
                    backgroundColor: colors.brandBrick,
                    foregroundColor: colors.onAccent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(BrickRadius.card),
                    ),
                  ),
                  onPressed: () => _handleUpdateServers(context),
                  icon: BrickIcon(
                    BrickGlyphs.refresh,
                    size: 17,
                    color: colors.onAccent,
                  ),
                  label: Text(
                    'servers.update_servers'.tr(),
                    style: BrickTypography.uiStyle(
                      fontSize: BrickTypography.sizeBody,
                      fontWeight: FontWeight.w700,
                      color: colors.onAccent,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Populated browser
  // ---------------------------------------------------------------------------

  Widget _buildPopulatedBrowser(BuildContext context, GroupedServerList data) {
    final locationTarget = ref.watch(resolvedLocationTargetProvider);
    final connectionState = ref.watch(connectionStateProvider).value;
    final isConnected = connectionState is Connected;
    final latencyByCountry = ref.watch(routeLatencyProvider);
    final unavailableMap = ref.watch(temporarilyUnavailableCountriesProvider);
    final now = ref.read(unavailableCountriesClockProvider)();

    bool isUnavailable(String countryCode) {
      final expiresAt = unavailableMap[countryCode.trim().toUpperCase()];
      return expiresAt != null && expiresAt.isAfter(now);
    }

    final allValidServers = <SavedServerProfile>[
      ...data.standalone,
      for (final servers in data.subscriptionGroups.values) ...servers,
    ];

    // The official directory has its own sync path (mirror failover, throttle
    // and acceptance disclosure) and must never be presented as a user-owned
    // feed with its own refresh and delete actions.
    final userSubscriptions = data.subscriptionGroups.entries
        .where((entry) => entry.key.id != kBuiltInDirectorySubscriptionId)
        .toList(growable: false);

    final allCountryGroups = ServerLocationGrouper.group(allValidServers);
    final query = _searchQuery.trim().toLowerCase();
    final isSearching = query.isNotEmpty;

    final filteredCountryGroups = isSearching
        ? allCountryGroups
              .where((group) {
                final displayName =
                    group.countryCode == ServerLocationParser.unknownCountryCode
                    ? 'servers.other_locations'.tr().toLowerCase()
                    : group.countryName.toLowerCase();
                final codeMatch =
                    group.countryCode !=
                        ServerLocationParser.unknownCountryCode &&
                    group.countryCode.toLowerCase().contains(query);
                // City/state match keeps search useful for remarks such as
                // "Germany · Frankfurt" while the list stays country-grouped.
                final cityMatch = group.cities.any(
                  (city) =>
                      (city.cityOrState ?? '').toLowerCase().contains(query),
                );
                return displayName.contains(query) || codeMatch || cityMatch;
              })
              .toList(growable: false)
        : allCountryGroups;

    final sortedCountryGroups = _sortCountryGroups(
      filteredCountryGroups,
      latencyByCountry: latencyByCountry,
      isUnavailable: isUnavailable,
    );

    final showSmartAuto =
        allValidServers.isNotEmpty &&
        (!isSearching || _matchesSmartAutoQuery(query));

    final showNoMatches =
        isSearching && !showSmartAuto && sortedCountryGroups.isEmpty;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: BrickSpacing.maxReadableWidth,
        ),
        child: RefreshIndicator(
          color: context.brickColors.brandBrick,
          backgroundColor: context.brickColors.surfaceElevated,
          onRefresh: () => _handleUpdateServers(context),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            // `extendBody` floats the dock over the list, so the bottom inset
            // carries the dock height + gesture area.
            padding: EdgeInsets.fromLTRB(
              BrickSpacing.md,
              0,
              BrickSpacing.md,
              MediaQuery.paddingOf(context).bottom + BrickSpacing.xl,
            ),
            children: [
              _buildSearchField(context),
              if (showNoMatches)
                _buildNoMatchesState(context)
              else ...[
                if (showSmartAuto) ...[
                  const SizedBox(height: BrickSpacing.sm),
                  _buildSmartAutoCard(
                    context,
                    isSelected: locationTarget is SmartAutoTarget,
                    isConnected: isConnected,
                  ),
                ],
                if (!isSearching && userSubscriptions.isNotEmpty) ...[
                  _buildSectionHeader(
                    context,
                    icon: BrickIcon(
                      BrickGlyphs.rss,
                      size: 14,
                      color: context.brickColors.textMuted,
                    ),
                    label: 'servers.subscriptions_title'.tr(),
                  ),
                  for (var i = 0; i < userSubscriptions.length; i++) ...[
                    if (i > 0) const SizedBox(height: BrickSpacing.xs),
                    _buildSubscriptionCard(context, userSubscriptions[i]),
                  ],
                ],
                if (!isSearching && data.broken.isNotEmpty) ...[
                  _buildSectionHeader(
                    context,
                    icon: Icon(
                      BrickIcons.warning,
                      size: 14,
                      color: context.brickColors.stateConnecting,
                    ),
                    label: 'servers.broken_section_title'.tr(),
                  ),
                  for (var i = 0; i < data.broken.length; i++) ...[
                    if (i > 0) const SizedBox(height: BrickSpacing.xs),
                    _buildBrokenRow(context, data.broken[i]),
                  ],
                ],
                if (sortedCountryGroups.isNotEmpty) ...[
                  _buildLocationsHeader(context),
                  for (var i = 0; i < sortedCountryGroups.length; i++) ...[
                    if (i > 0) const SizedBox(height: BrickSpacing.xs),
                    _buildCountryGroupCard(
                      context,
                      sortedCountryGroups[i],
                      isSelected:
                          locationTarget is CountryTarget &&
                          locationTarget.countryCode ==
                              sortedCountryGroups[i].countryCode,
                      isConnected: isConnected,
                      latency:
                          latencyByCountry[sortedCountryGroups[i].countryCode],
                      isTemporarilyUnavailable: isUnavailable(
                        sortedCountryGroups[i].countryCode,
                      ),
                    ),
                  ],
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Orders the country rows for the active sort mode.
  ///
  /// `Fastest` puts countries with a measured, reachable delay first (lowest
  /// delay wins), then untested countries alphabetically, then countries that
  /// recently failed the data-plane gate. `A–Z` is purely alphabetical.
  List<CountryLocationGroup> _sortCountryGroups(
    List<CountryLocationGroup> groups, {
    required Map<String, RouteRadarCandidate> latencyByCountry,
    required bool Function(String countryCode) isUnavailable,
  }) {
    String displayName(CountryLocationGroup group) =>
        group.countryCode == ServerLocationParser.unknownCountryCode
        ? 'servers.other_locations'.tr()
        : group.countryName;

    int rank(CountryLocationGroup group) {
      if (isUnavailable(group.countryCode)) return 2;
      final latency = latencyByCountry[group.countryCode];
      if (latency != null && latency.isReachable) return 0;
      return 1;
    }

    final sorted = List<CountryLocationGroup>.of(groups)
      ..sort((a, b) {
        if (_sortMode == _LocationSort.alphabetical) {
          return displayName(a)
              .toLowerCase()
              .compareTo(displayName(b).toLowerCase());
        }
        final rankA = rank(a);
        final rankB = rank(b);
        if (rankA != rankB) return rankA.compareTo(rankB);
        if (rankA == 0) {
          final delayA = latencyByCountry[a.countryCode]!.delayMs;
          final delayB = latencyByCountry[b.countryCode]!.delayMs;
          if (delayA != delayB) return delayA.compareTo(delayB);
        }
        return displayName(a)
            .toLowerCase()
            .compareTo(displayName(b).toLowerCase());
      });
    return sorted;
  }

  static bool _matchesSmartAutoQuery(String normalizedQuery) {
    final localizedTitle = 'servers.smart_auto_title'.tr().toLowerCase();
    return localizedTitle.contains(normalizedQuery) ||
        'auto'.contains(normalizedQuery) ||
        'smart auto'.contains(normalizedQuery) ||
        'automatic'.contains(normalizedQuery) ||
        'fastest'.contains(normalizedQuery) ||
        'هوشمند'.contains(normalizedQuery) ||
        'خودکار'.contains(normalizedQuery);
  }

  Widget _buildSearchField(BuildContext context) {
    return BrickSearchField(
      controller: _searchController,
      hintText: 'servers.search_hint'.tr(),
      fieldKey: const ValueKey<String>('servers_search_field'),
      onChanged: (value) => setState(() => _searchQuery = value),
      onClear: _searchQuery.isEmpty ? null : _clearSearch,
      clearKey: const ValueKey<String>('servers_search_clear'),
      clearTooltip: 'servers.clear_search'.tr(),
    );
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
  }

  TextStyle _sectionCaptionStyle(BuildContext context, {required bool rtl}) {
    final colors = context.brickColors;
    if (rtl) {
      return BrickTypography.uiStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: colors.textMuted,
        height: 1.3,
      );
    }
    return BrickTypography.monoCaption(
      color: colors.textMuted,
    ).copyWith(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2);
  }

  Widget _buildSectionHeader(
    BuildContext context, {
    required Widget icon,
    required String label,
  }) {
    final rtl = Directionality.of(context) == TextDirection.rtl;

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(4, 18, 4, 8),
      child: Row(
        children: [
          icon,
          const SizedBox(width: 7),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                label.toUpperCase(),
                style: _sectionCaptionStyle(context, rtl: rtl),
                maxLines: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationsHeader(BuildContext context) {
    final colors = context.brickColors;
    final rtl = Directionality.of(context) == TextDirection.rtl;

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(4, 18, 4, 8),
      child: Row(
        children: [
          BrickIcon(BrickGlyphs.globe, size: 14, color: colors.textMuted),
          const SizedBox(width: 7),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                'servers.locations_title'.tr().toUpperCase(),
                style: _sectionCaptionStyle(context, rtl: rtl),
                maxLines: 1,
              ),
            ),
          ),
          const SizedBox(width: 8),
          _SortToggle(
            mode: _sortMode,
            onChanged: (mode) {
              if (mode == _sortMode) return;
              setState(() => _sortMode = mode);
            },
          ),
        ],
      ),
    );
  }

  String _subscriptionMeta(SubscriptionMetadata subscription, int serverCount) {
    final refreshedAt = subscription.lastRefreshedAt;
    if (refreshedAt == null || refreshedAt.millisecondsSinceEpoch <= 0) {
      return serverCount == 1
          ? 'servers.subscription_server_one'.tr()
          : 'servers.subscription_servers'.tr(
              namedArgs: {'count': '$serverCount'},
            );
    }
    return 'servers.subscription_meta'.tr(
      namedArgs: {'count': '$serverCount', 'when': _relativeTime(refreshedAt)},
    );
  }

  String _relativeTime(DateTime timestamp) {
    final elapsed = DateTime.now().toUtc().difference(timestamp.toUtc());
    if (elapsed.inMinutes < 1) return 'servers.time_just_now'.tr();
    if (elapsed.inHours < 1) {
      return 'servers.time_minutes_ago'.tr(
        namedArgs: {'count': '${elapsed.inMinutes}'},
      );
    }
    if (elapsed.inDays < 1) {
      return 'servers.time_hours_ago'.tr(
        namedArgs: {'count': '${elapsed.inHours}'},
      );
    }
    return 'servers.time_days_ago'.tr(
      namedArgs: {'count': '${elapsed.inDays}'},
    );
  }

  Widget _buildSubscriptionCard(
    BuildContext context,
    MapEntry<SubscriptionMetadata, List<SavedServerProfile>> entry,
  ) {
    final colors = context.brickColors;
    final radius = BorderRadius.circular(BrickRadius.row);
    final refreshingIds =
        ref.watch(serverManagementControllerProvider).value ?? const <String>{};
    final isRefreshing = refreshingIds.contains(entry.key.id);
    final meta = _subscriptionMeta(entry.key, entry.value.length);

    return Container(
      key: ValueKey<String>('subscription_card_${entry.key.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [colors.surfaceElevated, colors.surface],
        ),
        border: Border.all(color: colors.glassBorder),
        boxShadow: [
          BoxShadow(
            color: colors.tintedShadow,
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.brandBrickSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.glassBorder),
            ),
            child: Center(
              child: BrickIcon(
                BrickGlyphs.rss,
                size: 19,
                color: colors.brandBrick,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  entry.key.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BrickTypography.uiStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BrickTypography.uiStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    color: colors.textMuted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isRefreshing)
            SizedBox(
              width: BrickSpacing.minTouchTarget,
              height: BrickSpacing.minTouchTarget,
              child: Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.textMuted,
                  ),
                ),
              ),
            )
          else
            _IconActionButton(
              key: ValueKey<String>('subscription_refresh_${entry.key.id}'),
              icon: BrickGlyphs.refresh,
              tooltip: 'servers.refresh_subscription'.tr(),
              onTap: () => _handleRefreshSubscription(context, entry.key),
            ),
          _IconActionButton(
            key: ValueKey<String>('subscription_delete_${entry.key.id}'),
            icon: BrickGlyphs.trash,
            tooltip: 'servers.delete_subscription'.tr(),
            onTap: () => _showConfirmDeleteDialog(
              context,
              title: 'servers.delete_subscription_title'.tr(),
              message: 'servers.delete_subscription_message'.tr(),
              onConfirm: () => _handleDeleteSubscription(context, entry.key.id),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBrokenRow(BuildContext context, SavedServerBroken broken) {
    final colors = context.brickColors;
    final radius = BorderRadius.circular(BrickRadius.row);
    final amber = colors.stateConnecting;

    return Container(
      key: ValueKey<String>('server_broken_tile_${broken.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [colors.surfaceElevated, colors.surface],
        ),
        border: Border.all(color: colors.glassBorder),
        boxShadow: [
          BoxShadow(
            color: colors.tintedShadow,
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: amber.withValues(alpha: 0.32)),
            ),
            child: Center(
              child: Icon(BrickIcons.warning, size: 19, color: amber),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'connection.broken_title'.tr(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BrickTypography.uiStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  broken.reason,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BrickTypography.uiStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    color: colors.textMuted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _IconActionButton(
            key: ValueKey<String>('server_delete_${broken.id}'),
            icon: BrickGlyphs.trash,
            tooltip: 'connection.remove'.tr(),
            onTap: () => _showConfirmDeleteDialog(
              context,
              title: 'servers.delete_server_title'.tr(),
              message: 'servers.delete_server_message'.tr(),
              onConfirm: () => _handleDeleteServer(context, broken.id),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoMatchesState(BuildContext context) {
    final colors = context.brickColors;
    final radius = BorderRadius.circular(BrickRadius.row);

    return Container(
      key: const ValueKey<String>('servers_no_matches_state'),
      margin: const EdgeInsets.only(top: BrickSpacing.sm),
      padding: const EdgeInsets.fromLTRB(18, 34, 18, 34),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: radius,
        border: Border.all(color: colors.glassBorder),
        boxShadow: [
          BoxShadow(
            color: colors.tintedShadow,
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: colors.controlSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.glassBorder),
            ),
            child: Center(
              child: BrickIcon(BrickGlyphs.search, color: colors.textMuted),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'servers.no_matches_title'.tr(),
            style: BrickTypography.uiStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
              height: 1.3,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          OutlinedButton(
            key: const ValueKey<String>('servers_clear_search_button'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, BrickSpacing.minTouchTarget),
              side: BorderSide(color: colors.glassBorder),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(BrickRadius.pill),
              ),
              foregroundColor: colors.textPrimary,
            ),
            onPressed: _clearSearch,
            child: Text(
              'servers.clear_search'.tr(),
              style: BrickTypography.uiStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSmartAutoCard(
    BuildContext context, {
    required bool isSelected,
    required bool isConnected,
  }) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final accent = isSelected && isConnected
        ? colors.stateConnected
        : colors.brandBrick;
    final radius = BorderRadius.circular(BrickRadius.row);

    final resolvedCountry = ref.watch(resolvedActiveCountryCodeProvider);
    // Count-free by design: a live selected session names the winning country
    // `urltest` actually chose, otherwise the generic subtitle. No server count
    // is ever rendered here.
    final autoSubtitle = isSelected && isConnected && resolvedCountry != null
        ? 'servers.smart_auto_connected_country'.tr(
            namedArgs: {'country': resolvedCountryLabel(resolvedCountry)},
          )
        : 'servers.smart_auto_subtitle'.tr();

    final badge = isSelected
        ? (isConnected
              ? 'servers.smart_auto_badge_connected'.tr()
              : 'servers.smart_auto_badge_active'.tr())
        : 'servers.smart_auto_badge_recommended'.tr();

    final captionColor = isSelected ? accent : colors.textMuted;
    final badgeBackground = isSelected
        ? accent.withValues(alpha: 0.12)
        : colors.controlSurface;
    final badgeBorder = isSelected
        ? accent.withValues(alpha: 0.26)
        : colors.glassBorder;
    final badgeForeground = isSelected ? accent : colors.textSecondary;

    final captionStyle = rtl
        ? BrickTypography.uiStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: captionColor,
            height: 1.2,
          )
        : BrickTypography.monoCaption(color: captionColor).copyWith(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.15,
          );
    final badgeStyle = rtl
        ? BrickTypography.uiStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: badgeForeground,
            height: 1.2,
          )
        : BrickTypography.monoCaption(color: badgeForeground).copyWith(
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
          );

    return AnimatedContainer(
      key: const ValueKey<String>('server_location_auto'),
      duration: reduceMotion ? Duration.zero : BrickMotion.standard,
      curve: BrickMotion.curveStandard,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: isSelected ? Alignment.topLeft : Alignment.topCenter,
          end: isSelected ? Alignment.bottomRight : Alignment.bottomCenter,
          colors: isSelected
              ? <Color>[
                  Color.alphaBlend(
                    accent.withValues(alpha: isDark ? 0.15 : 0.10),
                    colors.surface,
                  ),
                  colors.surfaceElevated,
                ]
              : <Color>[colors.surfaceElevated, colors.surface],
        ),
        border: Border.all(
          color: isSelected
              ? accent.withValues(alpha: isDark ? 0.55 : 0.45)
              : colors.glassBorder,
          width: isSelected ? 1.25 : 1.0,
        ),
        boxShadow: [
          if (isSelected)
            BoxShadow(
              color: accent.withValues(alpha: isDark ? 0.18 : 0.14),
              blurRadius: 24,
              spreadRadius: -4,
              offset: const Offset(0, 12),
            ),
          BoxShadow(
            color: colors.tintedShadow,
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: const ValueKey<String>('server_location_auto_tap'),
            borderRadius: radius,
            onTap: () {
              unawaited(HapticFeedback.selectionClick());
              unawaited(
                _handleSelectLocation(context, const SmartAutoTarget()),
              );
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      BrickIcon(BrickGlyphs.zap, size: 12, color: captionColor),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            'servers.smart_auto_caption'.tr(),
                            style: captionStyle,
                            maxLines: 1,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 20),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: badgeBackground,
                              borderRadius: BorderRadius.circular(
                                BrickRadius.pill,
                              ),
                              border: Border.all(color: badgeBorder),
                            ),
                            child: Text(badge, style: badgeStyle, maxLines: 1),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 11),
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? accent.withValues(alpha: 0.12)
                              : colors.brandBrickSoft,
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: isSelected
                                ? accent.withValues(alpha: 0.26)
                                : colors.glassBorder,
                          ),
                        ),
                        child: Center(
                          child: BrickIcon(
                            BrickGlyphs.zap,
                            size: 22,
                            color: isSelected ? accent : colors.brandBrick,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'servers.smart_auto_title'.tr(),
                              style: BrickTypography.uiStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: colors.textPrimary,
                                height: 1.3,
                                letterSpacing: -0.1,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              autoSubtitle,
                              style: BrickTypography.uiStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w400,
                                color: colors.textMuted,
                                height: 1.5,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      _SelectionIndicator(
                        isSelected: isSelected,
                        accentColor: accent,
                        selectedKey: isSelected
                            ? const ValueKey<String>(
                                'server_location_auto_selected',
                              )
                            : null,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCountryGroupCard(
    BuildContext context,
    CountryLocationGroup group, {
    required bool isSelected,
    required bool isConnected,
    required RouteRadarCandidate? latency,
    required bool isTemporarilyUnavailable,
  }) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final accent = isSelected && isConnected
        ? colors.stateConnected
        : colors.brandBrick;
    final radius = BorderRadius.circular(BrickRadius.row);
    final displayName =
        group.countryCode == ServerLocationParser.unknownCountryCode
        ? 'servers.other_locations'.tr()
        : group.countryName;
    final hasLatency = latency != null && latency.isReachable;
    final statusColor = isTemporarilyUnavailable
        ? colors.stateConnecting
        : colors.stateConnected;

    final Widget status;
    if (isTemporarilyUnavailable) {
      status = Text(
        'servers.temporarily_unavailable_network'.tr(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: BrickTypography.uiStyle(
          fontSize: 12,
          fontWeight: FontWeight.w400,
          color: colors.textMuted,
          height: 1.4,
        ),
      );
    } else if (hasLatency) {
      status = Text(
        latency.latencyLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: BrickTypography.monoLog(color: colors.textSecondary)
            .copyWith(fontSize: 12, fontWeight: FontWeight.w700),
      );
    } else {
      status = Text(
        'servers.location_available'.tr(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: BrickTypography.uiStyle(
          fontSize: 12,
          fontWeight: FontWeight.w400,
          color: colors.textMuted,
          height: 1.4,
        ),
      );
    }

    return Opacity(
      key: ValueKey<String>('country_group_${group.countryCode}'),
      opacity: isTemporarilyUnavailable ? 0.55 : 1.0,
      child: AnimatedContainer(
        duration: reduceMotion ? Duration.zero : BrickMotion.standard,
        curve: BrickMotion.curveStandard,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: isSelected ? Alignment.topLeft : Alignment.topCenter,
            end: isSelected ? Alignment.bottomRight : Alignment.bottomCenter,
            colors: isSelected
                ? <Color>[
                    Color.alphaBlend(
                      accent.withValues(alpha: isDark ? 0.16 : 0.10),
                      colors.surface,
                    ),
                    colors.surfaceElevated,
                  ]
                : <Color>[colors.surfaceElevated, colors.surface],
          ),
          border: Border.all(
            color: isSelected
                ? accent.withValues(alpha: isDark ? 0.55 : 0.45)
                : colors.glassBorder,
            width: isSelected ? 1.25 : 1.0,
          ),
          boxShadow: [
            if (isSelected)
              BoxShadow(
                color: accent.withValues(alpha: isDark ? 0.20 : 0.14),
                blurRadius: 22,
                spreadRadius: -4,
                offset: const Offset(0, 10),
              ),
            BoxShadow(
              color: colors.tintedShadow,
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey<String>('country_header_${group.countryCode}'),
              borderRadius: radius,
              onTap: () {
                unawaited(HapticFeedback.selectionClick());
                unawaited(
                  _handleSelectLocation(
                    context,
                    CountryTarget(group.countryCode),
                  ),
                );
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 68),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      _FlagTile(countryCode: group.countryCode),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BrickTypography.uiStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: colors.textPrimary,
                                height: 1.3,
                                letterSpacing: -0.1,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _StatusDot(color: statusColor),
                                const SizedBox(width: 6),
                                Flexible(child: status),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      _SelectionIndicator(
                        isSelected: isSelected,
                        accentColor: accent,
                        selectedKey: isSelected
                            ? ValueKey<String>(
                                'country_selected_${group.countryCode}',
                              )
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Handles tapping `Smart Auto` or a country card.
  ///
  /// Selecting a location updates the local preference when disconnected or
  /// re-tapping the already-active target. Only when a live session is active
  /// (or reconnecting) and the tapped target differs does it hot-switch the
  /// tunnel via [ConnectionController.connectForTarget], persisting the
  /// preference only after [VpnCommandAccepted].
  Future<void> _handleSelectLocation(
    BuildContext context,
    ConnectionLocationTarget target,
  ) async {
    final controller = ref.read(connectionControllerProvider.notifier);
    if (controller.isBusy) {
      // A command is already dispatching; ignore overlapping taps before they
      // can race selectedLocationProvider or draw a RejectedBusy error.
      return;
    }

    final connState =
        ref.read(connectionStateProvider).value ??
        ref.read(initialConnectionStateProvider);
    final isReconnecting = ref.read(autoReconnectProvider).isReconnecting;
    final hasLiveSession =
        connState is Connected || connState is Connecting || isReconnecting;
    final activeTargetKey =
        controller.activeConnectingTargetKey ??
        ref.read(resolvedLocationTargetProvider).storageKey;
    final isLiveSwitch = hasLiveSession && target.storageKey != activeTargetKey;

    if (!isLiveSwitch) {
      await ref.read(selectedLocationProvider.notifier).selectLocation(target);
      return;
    }

    // Capture the notifier before the async switch so persistence still runs
    // safely if the user leaves this screen before `connectForTarget()`
    // resolves.
    final selectedLocationNotifier = ref.read(
      selectedLocationProvider.notifier,
    );
    final result = await controller.connectForTarget(target);
    if (result is VpnCommandAccepted) {
      await selectedLocationNotifier.selectLocation(target);
    } else if (context.mounted) {
      AppFeedback.showError(context, ErrorMapper.mapToUserMessage(result));
    }
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  Future<void> _handleRefreshSubscription(
    BuildContext context,
    SubscriptionMetadata subscription,
  ) async {
    final result = await ref
        .read(serverManagementControllerProvider.notifier)
        .refreshSubscription(subscription);

    if (!context.mounted) return;

    switch (result) {
      case Ok(:final value):
        if (value.skippedCount > 0) {
          AppFeedback.showSuccess(
            context,
            'add_subscription.partial_success_message'.tr(
              namedArgs: {
                'count': value.importedCount.toString(),
                'skipped': value.skippedCount.toString(),
              },
            ),
          );
        } else {
          AppFeedback.showSuccess(
            context,
            'add_subscription.success_message'.tr(
              namedArgs: {'count': value.importedCount.toString()},
            ),
          );
        }
      case Err(:final error):
        AppFeedback.showError(context, ErrorMapper.mapToUserMessage(error));
    }
  }

  Future<void> _handleDeleteSubscription(
    BuildContext context,
    String subscriptionId,
  ) async {
    final result = await ref
        .read(serverManagementControllerProvider.notifier)
        .deleteSubscription(subscriptionId);

    if (!context.mounted) return;

    if (result case Err(:final error)) {
      AppFeedback.showError(context, ErrorMapper.mapToUserMessage(error));
    }
  }

  Future<void> _handleDeleteServer(
    BuildContext context,
    String serverId,
  ) async {
    final result = await ref
        .read(serverManagementControllerProvider.notifier)
        .deleteServer(serverId);

    if (!context.mounted) return;

    if (result case Err(:final error)) {
      AppFeedback.showError(context, ErrorMapper.mapToUserMessage(error));
    }
  }

  Future<void> _showConfirmDeleteDialog(
    BuildContext context, {
    required String title,
    required String message,
    required Future<void> Function() onConfirm,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey<String>('confirm_delete_dialog'),
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            key: const ValueKey<String>('confirm_delete_cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('servers.cancel'.tr()),
          ),
          FilledButton(
            key: const ValueKey<String>('confirm_delete_confirm'),
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              await onConfirm();
            },
            child: Text('servers.confirm_delete'.tr()),
          ),
        ],
      ),
    );
  }
}

/// Live connection status pill in the screen header.
class _ConnectionStatusPill extends StatelessWidget {
  const _ConnectionStatusPill({required this.isConnected});

  final bool isConnected;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final foreground = isConnected
        ? colors.stateConnected
        : colors.textSecondary;
    final background = isConnected
        ? colors.stateConnected.withValues(alpha: 0.14)
        : colors.controlSurface;
    final border = isConnected
        ? colors.stateConnected.withValues(alpha: 0.34)
        : colors.glassBorder;

    return Container(
      constraints: const BoxConstraints(minHeight: 26),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: foreground,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            isConnected
                ? 'servers.status_connected'.tr()
                : 'servers.status_disconnected'.tr(),
            style: BrickTypography.uiStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: foreground,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// Fastest / A–Z segmented sort control for the country list.
class _SortToggle extends StatelessWidget {
  const _SortToggle({required this.mode, required this.onChanged});

  final _LocationSort mode;
  final ValueChanged<_LocationSort> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.controlSurface,
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        border: Border.all(color: colors.glassBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SortButton(
            key: const ValueKey<String>('servers_sort_fastest'),
            label: 'servers.sort_fastest'.tr(),
            isSelected: mode == _LocationSort.fastest,
            onTap: () => onChanged(_LocationSort.fastest),
          ),
          const SizedBox(width: 2),
          _SortButton(
            key: const ValueKey<String>('servers_sort_az'),
            label: 'servers.sort_az'.tr(),
            isSelected: mode == _LocationSort.alphabetical,
            onTap: () => onChanged(_LocationSort.alphabetical),
          ),
        ],
      ),
    );
  }
}

class _SortButton extends StatelessWidget {
  const _SortButton({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          onTap();
        },
        child: AnimatedContainer(
          duration: reduceMotion ? Duration.zero : BrickMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: isSelected ? colors.brandBrickSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(BrickRadius.pill),
          ),
          child: Text(
            label,
            style: BrickTypography.uiStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: isSelected ? colors.brandBrick : colors.textMuted,
              height: 1.3,
            ),
          ),
        ),
      ),
    );
  }
}

/// 36px circular action button with a 48px touch target.
class _IconActionButton extends StatelessWidget {
  const _IconActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final String icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;

    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(
        minWidth: BrickSpacing.minTouchTarget,
        minHeight: BrickSpacing.minTouchTarget,
      ),
      icon: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: colors.controlSurface,
          border: Border.all(color: colors.glassBorder),
        ),
        child: Center(
          child: BrickIcon(icon, size: 16, color: colors.textMuted),
        ),
      ),
    );
  }
}

/// 3:2 bundled flag tile with a globe fallback for unknown locations.
class _FlagTile extends StatelessWidget {
  const _FlagTile({required this.countryCode});

  final String countryCode;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final asset = BrickFlags.assetFor(countryCode);
    final fallback = ColoredBox(
      color: colors.controlSurface,
      child: Center(
        child: BrickIcon(BrickGlyphs.globe, size: 20, color: colors.textMuted),
      ),
    );

    return Container(
      width: 46,
      height: 34,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.glassBorder),
        boxShadow: [
          BoxShadow(
            color: colors.tintedShadow,
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: asset == null
          ? fallback
          : Image.asset(
              asset,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

/// 7px reachability dot with a soft glow.
class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 6),
        ],
      ),
    );
  }
}

/// 30px selection control shared by the Smart Auto and country rows: a filled
/// accent check when selected, a neutral chevron when not.
class _SelectionIndicator extends StatelessWidget {
  const _SelectionIndicator({
    required this.isSelected,
    required this.accentColor,
    this.selectedKey,
  });

  final bool isSelected;
  final Color accentColor;
  final Key? selectedKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final Widget indicator = isSelected
        ? Container(
            key: selectedKey ?? const ValueKey<String>('selection_on'),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: accentColor,
            ),
            child: Center(
              child: BrickIcon(
                BrickGlyphs.check,
                size: 16,
                color: colors.onAccent,
              ),
            ),
          )
        : Container(
            key: const ValueKey<String>('selection_off'),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.controlSurface,
              border: Border.all(color: colors.glassBorder),
            ),
            child: Center(
              child: BrickDirectionalIcon(
                BrickGlyphs.chevronRight,
                size: 17,
                color: colors.textMuted,
              ),
            ),
          );

    return AnimatedSwitcher(
      duration: reduceMotion ? Duration.zero : BrickMotion.tint,
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: indicator,
    );
  }
}
