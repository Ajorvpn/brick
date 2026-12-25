// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:ui_theme/ui_theme.dart';

/// One candidate shown in the inline Auto "Route Radar" card.
@immutable
class RouteRadarCandidate {
  /// Creates a candidate view model.
  const RouteRadarCandidate({
    required this.countryCode,
    required this.countryName,
    required this.delayMs,
    required this.testedAtSeconds,
  });

  /// ISO 3166-1 alpha-2 code, or `ZZ` for unknown.
  final String countryCode;

  /// Localized display name.
  final String countryName;

  /// Measured delay in milliseconds; `0` when unavailable.
  final int delayMs;

  /// Native test timestamp; `<= 0` while still pending.
  final int testedAtSeconds;

  /// Whether the native engine finished testing this candidate.
  bool get isTested => testedAtSeconds > 0;

  /// Tested with no usable delay.
  bool get timedOut => isTested && delayMs <= 0;

  /// Answered with a usable delay.
  bool get isReachable => isTested && delayMs > 0;

  /// Delay formatted for the UI (`1.02s` or `873ms`).
  String get latencyLabel => formatRouteLatency(delayMs);
}

/// Formats a delay as seconds (`1.02s`) when 1000 ms or more, otherwise ms.
String formatRouteLatency(int delayMs) {
  if (delayMs <= 0) return '0ms';
  if (delayMs >= 1000) return '${(delayMs / 1000).toStringAsFixed(2)}s';
  return '${delayMs}ms';
}

/// Full-width inline "Route Radar" card that replaces the location carousel
/// while a Smart Auto pool is being tested.
///
/// Mirrors the approved design: a five-column grid of rounded flag tiles with
/// live latency while routes are tested, then a ranked list sorted by real
/// native `urltest` delay. Stays inside the same 212-pixel slot, so the page
/// never jumps and no bottom sheet opens.
class BrickRouteRadarCard extends StatelessWidget {
  /// Creates an inline route radar card.
  const BrickRouteRadarCard({super.key, required this.candidates});

  /// Candidates in `proxy-<i>` order.
  final List<RouteRadarCandidate> candidates;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(BrickRadius.heroCard);

    final reachable = candidates.where((c) => c.isReachable).toList()
      ..sort((a, b) => a.delayMs.compareTo(b.delayMs));
    final pending = candidates.where((c) => !c.isTested).toList();
    final timeouts = candidates.where((c) => c.timedOut).toList();
    final ordered = <RouteRadarCandidate>[
      ...reachable,
      ...pending,
      ...timeouts,
    ];
    final testedCount = candidates.where((c) => c.isTested).length;
    final allTested = pending.isEmpty && candidates.isNotEmpty;
    // Show the live ranking once at least half the routes answered; before
    // that the flag-grid scanning view is clearer.
    final showRanked =
        reachable.isNotEmpty &&
        (allTested || testedCount * 2 >= candidates.length);

    final String phaseText;
    if (showRanked) {
      phaseText = 'servers.route_radar_winner_phase'.tr(
        namedArgs: {
          'country': reachable.first.countryName,
          'latency': reachable.first.latencyLabel,
        },
      );
    } else {
      phaseText = 'servers.route_radar_testing_phase'.tr(
        namedArgs: {'count': '${candidates.length}'},
      );
    }

    return SizedBox(
      height: 212,
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(
                colors.surface,
                colors.brandBrick,
                isDark ? 0.15 : 0.08,
              )!,
              colors.surfaceElevated,
            ],
          ),
          border: Border.all(
            color: colors.brandBrick.withValues(alpha: isDark ? 0.30 : 0.34),
          ),
          boxShadow: [
            BoxShadow(
              color: colors.tintedShadow,
              blurRadius: 20,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 13, 15, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(context),
                const SizedBox(height: 6),
                Expanded(
                  child: showRanked
                      ? _buildRanked(context, ordered)
                      : _buildScanGrid(context, ordered),
                ),
                const SizedBox(height: 4),
                _buildFooter(context, phaseText, testedCount, allTested),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final colors = context.brickColors;
    final testedCount = candidates.where((c) => c.isTested).length;
    final allTested = candidates.isNotEmpty && testedCount == candidates.length;
    final accent = allTested ? colors.stateConnected : colors.stateConnecting;

    return SizedBox(
      height: 20,
      child: Row(
        children: [
          Expanded(
            child: Text(
              'servers.route_radar_title'.tr(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BrickTypography.monoCaption(color: colors.textSecondary)
                  .copyWith(
                    fontSize: 10,
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(BrickRadius.pill),
              border: Border.all(color: accent.withValues(alpha: 0.24)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'servers.route_radar_tested_count'.tr(
                    namedArgs: {
                      'done': '$testedCount',
                      'total': '${candidates.length}',
                    },
                  ),
                  style: BrickTypography.monoLog(color: accent)
                      .copyWith(fontSize: 10, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScanGrid(
    BuildContext context,
    List<RouteRadarCandidate> ordered,
  ) {
    const columns = 5;
    const gap = 8.0;
    final rows = <List<RouteRadarCandidate>>[];
    for (var i = 0; i < ordered.length; i += columns) {
      rows.add(ordered.sublist(i, math.min(i + columns, ordered.length)));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) ...[
              if (rowIndex > 0) const SizedBox(height: 8),
              Row(
                children: [
                  for (var col = 0; col < columns; col++) ...[
                    if (col > 0) const SizedBox(width: gap),
                    Expanded(
                      child: col < rows[rowIndex].length
                          ? _ScanTile(
                              candidate: rows[rowIndex][col],
                              maxWidth: tileWidth,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildRanked(BuildContext context, List<RouteRadarCandidate> ordered) {
    final colors = context.brickColors;
    final reachable = ordered.where((c) => c.isReachable).length;
    final visible = ordered.take(4).toList(growable: false);
    final more = ordered.length - visible.length;
    final timeoutCount = ordered.where((c) => c.timedOut).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < visible.length; i++)
          _RankRow(
            rank: i + 1,
            candidate: visible[i],
            highlighted: i == 0 && reachable > 0,
          ),
        if (more > 0)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              'servers.route_radar_more'.tr(
                namedArgs: {'more': '$more', 'timeout': '$timeoutCount'},
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BrickTypography.uiStyle(
                fontSize: 10,
                fontWeight: FontWeight.w500,
                color: colors.textMuted,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildFooter(
    BuildContext context,
    String phaseText,
    int testedCount,
    bool allTested,
  ) {
    final colors = context.brickColors;
    final progress = candidates.isEmpty
        ? 0.0
        : (testedCount / candidates.length).clamp(0.0, 1.0);
    final accent = allTested ? colors.stateConnected : colors.stateConnecting;
    return SizedBox(
      height: 18,
      child: Row(
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 7),
          Flexible(
            flex: 3,
            child: Text(
              phaseText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BrickTypography.uiStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: colors.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: SizedBox(
              height: 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(BrickRadius.pill),
                child: LinearProgressIndicator(
                  value: allTested ? 1.0 : progress,
                  backgroundColor: colors.glassBorder,
                  valueColor: AlwaysStoppedAnimation<Color>(accent),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScanTile extends StatelessWidget {
  const _ScanTile({required this.candidate, required this.maxWidth});

  final RouteRadarCandidate candidate;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final pending = !candidate.isTested;
    final failed = candidate.timedOut;
    final flagWidth = math.min<double>(38, maxWidth * 72 / 100);
    final flagHeight = flagWidth * 2 / 3;

    return Opacity(
      opacity: pending ? 0.45 : (failed ? 0.72 : 1.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              _FlagTile(
                flagCode: candidate.countryCode,
                width: flagWidth,
                height: flagHeight,
                dimmed: failed,
                failed: failed,
              ),
              if (failed)
                Positioned(
                  top: -5,
                  right: -5,
                  child: Container(
                    width: 15,
                    height: 15,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.stateError,
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.surface, width: 1.5),
                    ),
                    child: Text(
                      '×',
                      style: BrickTypography.uiStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: colors.onAccent,
                      ).copyWith(height: 1),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            candidate.isReachable
                ? candidate.latencyLabel
                : failed
                ? '×'
                : '···',
            maxLines: 1,
            overflow: TextOverflow.clip,
            textAlign: TextAlign.center,
            style: BrickTypography.monoLog(
              color: candidate.isReachable
                  ? colors.textSecondary
                  : failed
                  ? colors.stateError
                  : colors.stateConnecting,
            ).copyWith(fontSize: 10, height: 1.2),
          ),
        ],
      ),
    );
  }
}

class _RankRow extends StatelessWidget {
  const _RankRow({
    required this.rank,
    required this.candidate,
    required this.highlighted,
  });

  final int rank;
  final RouteRadarCandidate candidate;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final failed = candidate.timedOut;
    return Container(
      height: 25,
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: highlighted
            ? colors.brandBrick.withValues(alpha: 0.13)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: highlighted
              ? colors.brandBrick.withValues(alpha: 0.35)
              : Colors.transparent,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: highlighted
                  ? colors.stateConnecting
                  : colors.controlSurface,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '$rank',
              style: BrickTypography.monoLog(
                color: highlighted ? colors.onAccent : colors.textMuted,
              ).copyWith(fontSize: 10, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 9),
          _FlagTile(
            flagCode: candidate.countryCode,
            width: 27,
            height: 18,
            dimmed: failed,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              candidate.countryName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BrickTypography.uiStyle(
                fontSize: 12.5,
                fontWeight: highlighted ? FontWeight.w700 : FontWeight.w600,
                color: highlighted
                    ? colors.textPrimary
                    : failed
                    ? colors.textMuted
                    : colors.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            failed
                ? 'servers.route_radar_timeout'.tr()
                : candidate.isTested
                ? candidate.latencyLabel
                : '···',
            maxLines: 1,
            style:
                BrickTypography.monoLog(
                  color: highlighted
                      ? colors.stateConnecting
                      : failed
                      ? colors.stateError
                      : colors.textSecondary,
                ).copyWith(
                  fontSize: 11,
                  fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
                ),
          ),
        ],
      ),
    );
  }
}

class _FlagTile extends StatelessWidget {
  const _FlagTile({
    required this.flagCode,
    required this.width,
    required this.height,
    this.dimmed = false,
    this.failed = false,
  });

  final String flagCode;
  final double width;
  final double height;
  final bool dimmed;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final asset = BrickFlags.assetFor(flagCode);
    final fallback = ColoredBox(
      color: colors.controlSurface,
      child: Center(
        child: BrickIcon(
          BrickGlyphs.globe,
          size: height * 0.65,
          color: colors.textMuted,
        ),
      ),
    );
    final image = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(width * 0.2),
        border: Border.all(
          color: failed
              ? colors.stateError.withValues(alpha: 0.5)
              : colors.glassBorder,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(width * 0.18),
        child: asset == null
            ? fallback
            : Image.asset(
                asset,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
    if (!dimmed) return image;
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(<double>[
        0.2126,
        0.7152,
        0.0722,
        0,
        0,
        0.2126,
        0.7152,
        0.0722,
        0,
        0,
        0.2126,
        0.7152,
        0.0722,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
      ]),
      child: image,
    );
  }
}
