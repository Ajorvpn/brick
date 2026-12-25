// SPDX-License-Identifier: GPL-3.0-or-later

// `intl` (re-exported by easy_localization) also defines a `TextDirection`
// whose constants are `LTR`/`RTL`; hide it so this file resolves Flutter's
// `dart:ui` `TextDirection` (with `.ltr`/`.rtl`) instead.
import 'package:core_domain/core_domain.dart' show Connected;
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/features/connection/domain/formatters/traffic_formatter.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/connection/presentation/providers/session_duration_provider.dart';
import 'package:mobile/features/connection/presentation/providers/session_traffic_metrics_provider.dart';
import 'package:ui_theme/ui_theme.dart';

/// Session traffic card: the one place on Home that shows live traffic.
///
/// Same 212-pixel square as a location card, so it joins the Home carousel
/// instead of a separate telemetry strip. Shows the session time plus, for each
/// direction, the instantaneous speed and the total since the tunnel came up.
///
/// ### Rebuild isolation
/// Every changing number lives in its own leaf widget that watches only its own
/// formatted string through `sessionTrafficMetricsProvider.select(...)` /
/// `sessionDurationProvider.select(...)`. A traffic tick therefore repaints a
/// small `Text`, never the card, the carousel or `HomeScreen`. This is the same
/// contract the previous throughput strip had (`ROADMAP.md` P6-T2).
///
/// ### Failure isolation
/// A stats-stream error (VpnEngine Invariant 2) only switches this card to a
/// short `connection.traffic_unavailable` note. It never touches connection
/// state, and the zero/error path shows no stale numbers from a previous
/// session, because the provider resets its baseline on every state change.
///
/// Layering: `presentation/`. No engine access, no timers, no network, no
/// storage, and no new permission — it only renders already-presented state.
class SessionTrafficCard extends ConsumerWidget {
  /// Creates the session traffic card.
  const SessionTrafficCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(BrickRadius.heroCard);
    final hasError = ref.watch(
      sessionTrafficMetricsProvider.select((m) => m.hasError),
    );
    final connectionState = ref.watch(connectionStateProvider).value;
    final isActive = connectionState is Connected;
    final accent = hasError
        ? colors.stateError
        : (isActive ? colors.stateConnected : colors.textMuted);

    return SizedBox.expand(
      child: DecoratedBox(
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
            color: accent.withValues(alpha: isDark ? 0.28 : 0.32),
          ),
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
          child: Padding(
            padding: const EdgeInsets.fromLTRB(13, 14, 13, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(hasError: hasError, active: isActive),
                const SizedBox(height: 6),
                const _SessionTimeRow(),
                const SizedBox(height: 7),
                Container(height: 1, color: colors.glassBorder),
                const SizedBox(height: 6),
                if (hasError)
                  const Expanded(child: _TrafficUnavailable())
                else ...[
                  Expanded(
                    child: _DirectionBlock(
                      downlink: true,
                      active: isActive,
                      speedKey: const ValueKey<String>(
                        'session_traffic_down_speed',
                      ),
                      totalKey: const ValueKey<String>(
                        'session_traffic_down_total',
                      ),
                    ),
                  ),
                  Expanded(
                    child: _DirectionBlock(
                      downlink: false,
                      active: isActive,
                      speedKey: const ValueKey<String>(
                        'session_traffic_up_speed',
                      ),
                      totalKey: const ValueKey<String>(
                        'session_traffic_up_total',
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `TRAFFIC` caption plus the live/error pill.
class _Header extends StatelessWidget {
  const _Header({required this.hasError, required this.active});

  final bool hasError;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final accent = hasError
        ? colors.stateError
        : (active ? colors.stateConnected : colors.textMuted);
    return SizedBox(
      height: 18,
      child: Row(
        children: [
          Icon(BrickIcons.speed, size: 12, color: accent),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              'connection.traffic_title'.tr(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BrickTypography.monoCaption(color: accent).copyWith(
                fontSize: 10,
                letterSpacing: 1.15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 6),
          // Flexible + ellipsis: a longer translation or a large system font
          // shrinks the badge instead of overflowing the card header.
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(BrickRadius.pill),
                border: Border.all(color: accent.withValues(alpha: 0.26)),
              ),
              child: Text(
                hasError
                    ? 'connection.traffic_badge_error'.tr()
                    : active
                    ? 'connection.traffic_badge_live'.tr()
                    : 'connection.traffic_badge_idle'.tr(),
                key: const ValueKey<String>('session_traffic_badge'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BrickTypography.monoLog(color: accent).copyWith(
                  fontSize: 8,
                  letterSpacing: 0.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// `SESSION` caption and the 1 Hz duration. The only leaf on this card that
/// rebuilds every second, and only while a session runs.
class _SessionTimeRow extends ConsumerWidget {
  const _SessionTimeRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.brickColors;
    final duration = ref.watch(
      sessionDurationProvider.select(TrafficFormatter.formatDuration),
    );
    return Row(
      children: [
        Expanded(
          child: Text(
            'connection.traffic_session_label'.tr(),
            key: const ValueKey<String>('session_traffic_session_label'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: BrickTypography.monoCaption(color: colors.textMuted)
                .copyWith(
                  fontSize: 8,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
        const SizedBox(width: 6),
        // `00:00:00` is technical data: a locked LTR island under Persian RTL.
        // Wrapped in FittedBox so the timer scales down instead of overflowing
        // the row at large text scales (accessibility).
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerEnd,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                duration,
                key: const ValueKey<String>('session_traffic_timer'),
                maxLines: 1,
                style: BrickTypography.monoLog(color: colors.textPrimary)
                    .copyWith(
                      fontSize: 20,
                      height: 1.05,
                      letterSpacing: -0.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// One direction of the session: arrow, label, live speed and running total.
class _DirectionBlock extends StatelessWidget {
  const _DirectionBlock({
    required this.downlink,
    required this.active,
    required this.speedKey,
    required this.totalKey,
  });

  final bool downlink;
  final bool active;
  final Key speedKey;
  final Key totalKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final accent = active
        ? (downlink ? colors.stateConnected : colors.brandBrick)
        : colors.textMuted;
    final valueColor = active ? colors.textPrimary : colors.textSecondary;
    final arrow = downlink ? '\u2193' : '\u2191';
    final label = downlink
        ? 'connection.traffic_download'.tr()
        : 'connection.traffic_upload'.tr();

    return Padding(
      padding: EdgeInsets.only(top: downlink ? 2 : 0),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 17,
                height: 17,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: accent.withValues(alpha: 0.24)),
                ),
                // The arrow is decoration; the label carries the meaning.
                child: ExcludeSemantics(
                  child: Text(
                    arrow,
                    style: BrickTypography.monoLog(color: accent).copyWith(
                      fontSize: 10.5,
                      height: 1,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BrickTypography.monoCaption(color: colors.textMuted)
                      .copyWith(
                        fontSize: 9,
                        letterSpacing: 0.85,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              const SizedBox(width: 4),
              _SpeedText(
                downlink: downlink,
                valueKey: speedKey,
                color: valueColor,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 22),
            child: _TotalText(
              downlink: downlink,
              valueKey: totalKey,
              color: colors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

/// Instantaneous speed leaf: selects only its own formatted string.
class _SpeedText extends ConsumerWidget {
  const _SpeedText({
    required this.downlink,
    required this.valueKey,
    required this.color,
  });

  final bool downlink;
  final Key? valueKey;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speed = ref.watch(
      sessionTrafficMetricsProvider.select(
        (m) => TrafficFormatter.formatSpeed(
          downlink ? m.rxBytesPerSec : m.txBytesPerSec,
        ),
      ),
    );
    return _MonoValue(
      valueKey: valueKey,
      text: speed,
      color: color,
      fontSize: 13,
    );
  }
}

/// Running total leaf: selects only its own formatted string.
class _TotalText extends ConsumerWidget {
  const _TotalText({
    required this.downlink,
    required this.valueKey,
    required this.color,
  });

  final bool downlink;
  final Key? valueKey;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final total = ref.watch(
      sessionTrafficMetricsProvider.select(
        (m) => TrafficFormatter.formatBytes(downlink ? m.rxBytes : m.txBytes),
      ),
    );
    return Row(
      children: [
        Flexible(
          child: _MonoValue(
            valueKey: valueKey,
            text: total,
            color: color,
            fontSize: 9.5,
          ),
        ),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            'connection.traffic_total_label'.tr(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: BrickTypography.uiStyle(
              fontSize: 9,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

/// Shared mono value with locked digits, so a changing number never jitters.
class _MonoValue extends StatelessWidget {
  const _MonoValue({
    required this.valueKey,
    required this.text,
    required this.color,
    required this.fontSize,
  });

  /// Key placed on the value [Text] itself, so tests and accessibility tools
  /// can read the exact string a direction is showing.
  final Key? valueKey;
  final String text;
  final Color color;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerEnd,
      // Transfer rates are technical data: LTR island under Persian RTL.
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Text(
          text,
          key: valueKey,
          maxLines: 1,
          style: BrickTypography.monoLog(color: color).copyWith(
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// Shown when the engine reports a stats error; connection state stays as is.
class _TrafficUnavailable extends StatelessWidget {
  const _TrafficUnavailable();

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          BrickIcons.signalCellularNodata,
          size: 18,
          color: colors.textMuted,
        ),
        const SizedBox(height: 6),
        Text(
          'connection.traffic_unavailable'.tr(),
          key: const ValueKey<String>('session_traffic_error'),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: BrickTypography.uiStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: colors.textSecondary,
          ),
        ),
      ],
    );
  }
}
