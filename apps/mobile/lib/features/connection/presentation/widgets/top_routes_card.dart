// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:mobile/features/connection/presentation/widgets/route_radar_card.dart';
import 'package:ui_theme/ui_theme.dart';

/// Compact "Top Routes" card that sits in the Home carousel next to the
/// location cards.
///
/// It uses the same dark surface language as the Traffic and Proxy cards: the
/// surface stays neutral while the session is not connected and turns green
/// once the session is connected, matching the Traffic card. The selected
/// country is pinned to the top with a check marker. A reachable route that is
/// faster than the selected one gets its own "faster" marker, so live ranking
/// changes are easy to read.
/// Rendering only reads the view model it is given — no timers, no network and
/// no engine access.
class BrickTopRoutesCard extends StatelessWidget {
  /// Creates a top routes card.
  const BrickTopRoutesCard({
    super.key,
    required this.candidates,
    this.isConnected = true,
    this.selectedCountryCode = '',
  });

  /// Countries of the last completed (or partial) Auto test.
  final List<RouteRadarCandidate> candidates;

  /// Whether the Auto session is currently connected. When true the card
  /// switches to the green accent, matching the Traffic card.
  final bool isConnected;

  /// ISO-3166 country code currently selected by Smart Auto, if resolved.
  final String selectedCountryCode;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final radius = BorderRadius.circular(BrickRadius.carouselCard);

    final reachable = candidates.where((c) => c.isReachable).toList()
      ..sort((a, b) {
        final byDelay = a.delayMs.compareTo(b.delayMs);
        return byDelay != 0 ? byDelay : a.countryCode.compareTo(b.countryCode);
      });
    final pending = candidates.where((c) => !c.isTested).toList();
    final timeouts = candidates.where((c) => c.timedOut).toList();
    final testedCount = candidates.where((c) => c.isTested).length;
    final allTested = pending.isEmpty && candidates.isNotEmpty;
    // A connected session always wears the same green accent as the Traffic
    // card, even while a slow candidate is still being tested.
    final isGreen = isConnected;
    final targetAccent = isGreen ? colors.stateConnected : colors.textMuted;
    final badgeLabel = isConnected
        ? 'servers.route_radar_badge_active'.tr()
        : !allTested
        ? 'servers.route_radar_tested_count'.tr(
            namedArgs: {
              'done': '$testedCount',
              'total': '${candidates.length}',
            },
          )
        : 'servers.route_radar_badge_saved'.tr();

    RouteRadarCandidate? selected;
    if (selectedCountryCode.isNotEmpty) {
      for (final candidate in candidates) {
        if (candidate.countryCode == selectedCountryCode) {
          selected = candidate;
          break;
        }
      }
    }
    RouteRadarCandidate? faster;
    if (selected != null && selected.isReachable) {
      for (final candidate in reachable) {
        if (candidate.countryCode != selected.countryCode &&
            candidate.delayMs < selected.delayMs) {
          faster = candidate;
          break;
        }
      }
    }

    final selectedCode = selected?.countryCode;
    final ordered = <RouteRadarCandidate>[
      ?selected,
      ...reachable.where((c) => c.countryCode != selectedCode),
      ...pending.where((c) => c.countryCode != selectedCode),
      ...timeouts.where((c) => c.countryCode != selectedCode),
    ];
    final visible = ordered.take(4).toList(growable: false);
    final more = ordered.length - visible.length;
    final listSignature = visible
        .map(
          (c) => [
            c.countryCode,
            c.delayMs,
            c.testedAtSeconds,
            c.countryCode == selectedCode,
            c.countryCode == faster?.countryCode,
          ].join(':'),
        )
        .join('|');

    return SizedBox.expand(
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: targetAccent),
        duration: reduceMotion ? Duration.zero : BrickMotion.accent,
        curve: BrickMotion.curveStandard,
        builder: (context, animatedAccent, _) {
          final accent = animatedAccent ?? targetAccent;
          return DecoratedBox(
            key: const ValueKey<String>('home_top_routes_surface'),
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(colors.surface, accent, isDark ? 0.10 : 0.06)!,
                  colors.surfaceElevated,
                ],
              ),
              border: Border.all(
                color: accent.withValues(alpha: isDark ? 0.34 : 0.28),
              ),
              boxShadow: brickCardShadow(
                colors: colors,
                accent: accent,
                active: isGreen,
                isDark: isDark,
              ),
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(13, 13, 13, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 18,
                      child: Row(
                        children: [
                          BrickIcon(
                            BrickGlyphs.signal,
                            size: 12,
                            color: accent,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              'servers.top_routes_title'.tr(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BrickTypography.monoCaption(color: accent)
                                  .copyWith(
                                    fontSize: 10,
                                    letterSpacing: 1.15,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: AlignmentDirectional.centerEnd,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(
                                    BrickRadius.pill,
                                  ),
                                  border: Border.all(
                                    color: accent.withValues(alpha: 0.26),
                                  ),
                                ),
                                child: Text(
                                  badgeLabel,
                                  key: const ValueKey<String>(
                                    'home_top_routes_badge',
                                  ),
                                  maxLines: 1,
                                  style: BrickTypography.monoLog(color: accent)
                                      .copyWith(
                                        fontSize: 9,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                              alignment: Alignment.center,
                              children: [...previousChildren, ?currentChild],
                            ),
                        child: Column(
                          key: ValueKey<String>(
                            'home_top_routes_list_$listSignature',
                          ),
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < visible.length; i++)
                              _TopRouteRow(
                                key: ValueKey<String>(
                                  'home_top_route_row_'
                                  '${visible[i].countryCode}',
                                ),
                                rank: i + 1,
                                candidate: visible[i],
                                isSelected:
                                    visible[i].countryCode == selectedCode,
                                isFaster:
                                    visible[i].countryCode ==
                                    faster?.countryCode,
                                accent: accent,
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (more > 0)
                      Text(
                        'servers.route_radar_more'.tr(
                          namedArgs: {
                            'more': '$more',
                            'timeout': '${timeouts.length}',
                          },
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BrickTypography.uiStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w500,
                          color: colors.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TopRouteRow extends StatelessWidget {
  const _TopRouteRow({
    super.key,
    required this.rank,
    required this.candidate,
    required this.isSelected,
    required this.isFaster,
    required this.accent,
  });

  final int rank;
  final RouteRadarCandidate candidate;
  final bool isSelected;
  final bool isFaster;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final failed = candidate.timedOut;
    final pending = !candidate.isTested;
    final specialAccent = isSelected
        ? accent
        : isFaster
        ? colors.brandBrick
        : null;
    final marker = isSelected ? 'selected' : (isFaster ? 'faster' : null);
    final markerColor = marker == 'selected'
        ? accent
        : marker == 'faster'
        ? colors.brandBrick
        : null;
    final label = failed
        ? 'servers.route_radar_timeout'.tr()
        : pending
        ? '···'
        : candidate.latencyLabel;
    final valueColor =
        markerColor ??
        (failed
            ? colors.stateError
            : pending
            ? colors.textMuted
            : colors.textSecondary);

    return Container(
      height: 29,
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: specialAccent?.withValues(alpha: 0.12) ?? Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: specialAccent?.withValues(alpha: 0.35) ?? Colors.transparent,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: markerColor ?? colors.controlSurface,
              borderRadius: BorderRadius.circular(6),
            ),
            child: markerColor != null
                ? Icon(
                    isSelected ? BrickIcons.check : BrickIcons.bolt,
                    key: ValueKey<String>(
                      isSelected
                          ? 'home_top_route_selected'
                          : 'home_top_route_faster',
                    ),
                    size: 12,
                    color: colors.onAccent,
                  )
                : Text(
                    '$rank',
                    style: BrickTypography.monoLog(color: colors.textMuted)
                        .copyWith(fontSize: 9.5, fontWeight: FontWeight.w700),
                  ),
          ),
          const SizedBox(width: 7),
          Opacity(
            opacity: failed ? 0.55 : (pending ? 0.7 : 1),
            child: BrickFlagBadge(
              flagCode: candidate.countryCode,
              size: 24,
              backgroundColor: colors.controlSurface,
              borderColor:
                  specialAccent?.withValues(alpha: 0.35) ?? colors.glassBorder,
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  candidate.countryName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BrickTypography.uiStyle(
                    fontSize: 11,
                    height: 1.1,
                    fontWeight: markerColor != null
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: markerColor != null
                        ? colors.textPrimary
                        : colors.textSecondary,
                  ),
                ),
                if (markerColor != null && marker != null)
                  Text(
                    marker == 'selected'
                        ? 'servers.route_radar_selected'.tr()
                        : 'servers.route_radar_faster'.tr(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BrickTypography.monoLog(color: markerColor).copyWith(
                      fontSize: 7.5,
                      letterSpacing: 0.6,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            maxLines: 1,
            style: BrickTypography.monoLog(color: valueColor).copyWith(
              fontSize: markerColor != null ? 10 : 9.5,
              fontWeight: markerColor != null
                  ? FontWeight.w700
                  : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
