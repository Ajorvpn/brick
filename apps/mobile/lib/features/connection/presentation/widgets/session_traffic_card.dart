// SPDX-License-Identifier: GPL-3.0-or-later

// `intl` (re-exported by easy_localization) also defines a `TextDirection`
// whose constants are `LTR`/`RTL`; hide it so this file resolves Flutter's
// `dart:ui` `TextDirection` (with `.ltr`/`.rtl`) instead.
import 'dart:math' as math;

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
/// instead of a separate telemetry strip. A donut ring splits the session's
/// total consumption into download (green) and upload (orange) shares, with
/// the total in the centre, per-direction totals and live speeds beside it,
/// and the session clock in the footer.
///
/// ### Rebuild isolation
/// Every changing number lives in its own leaf widget that watches only its own
/// formatted string through `sessionTrafficMetricsProvider.select(...)` /
/// `sessionDurationProvider.select(...)`. A traffic tick therefore repaints a
/// small `Text` or the ring painter, never the card, the carousel or
/// `HomeScreen`. This is the same contract the previous throughput strip had
/// (`ROADMAP.md` P6-T2).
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
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final radius = BorderRadius.circular(BrickRadius.carouselCard);
    final hasError = ref.watch(
      sessionTrafficMetricsProvider.select((m) => m.hasError),
    );
    final connectionState = ref.watch(connectionStateProvider).value;
    final isActive = connectionState is Connected;
    final accent = hasError
        ? colors.stateError
        : (isActive ? colors.stateConnected : colors.textMuted);

    return SizedBox.expand(
      child: AnimatedContainer(
        duration: reduceMotion ? Duration.zero : BrickMotion.accent,
        curve: BrickMotion.curveStandard,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(colors.surface, accent, isDark ? 0.14 : 0.10)!,
              colors.surfaceElevated,
            ],
          ),
          border: Border.all(
            color: accent.withValues(alpha: isDark ? 0.34 : 0.28),
          ),
          boxShadow: brickCardShadow(
            colors: colors,
            accent: accent,
            active: isActive,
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
                _Header(hasError: hasError, active: isActive),
                const SizedBox(height: 2),
                if (hasError)
                  const Expanded(child: _TrafficUnavailable())
                else
                  Expanded(child: _TrafficBody(active: isActive)),
                const SizedBox(height: 4),
                const _Footer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `TRAFFIC` caption plus the ACTIVE / IDLE / ERROR pill.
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

/// Donut ring with the total in the centre, plus the legend beside it.
class _TrafficBody extends StatelessWidget {
  const _TrafficBody({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _TrafficDonut(active: active),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _LegendRow(downlink: true, active: active),
              const SizedBox(height: 7),
              _LegendRow(downlink: false, active: active),
              const SizedBox(height: 7),
              _SpeedRow(downlink: true, active: active),
              const SizedBox(height: 3),
              _SpeedRow(downlink: false, active: active),
            ],
          ),
        ),
      ],
    );
  }
}

/// 96dp donut: green download share, orange upload share, total in the centre.
class _TrafficDonut extends ConsumerWidget {
  const _TrafficDonut({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.brickColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final totals = ref.watch(
      sessionTrafficMetricsProvider.select(
        (m) => (down: m.rxBytes, up: m.txBytes),
      ),
    );
    final total = totals.down + totals.up;
    final downShare = total > 0 ? totals.down / total : 0.0;
    final upShare = total > 0 ? totals.up / total : 0.0;
    final parts = _splitBytes(TrafficFormatter.formatBytes(total));
    final trackColor = colors.controlSurface;
    final downColor = active
        ? colors.stateConnected
        : colors.textMuted.withValues(alpha: 0.5);
    final upColor = active
        ? colors.brandBrick
        : colors.textMuted.withValues(alpha: 0.3);

    return SizedBox(
      width: 96,
      height: 96,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: TweenAnimationBuilder<Offset>(
              tween: Tween<Offset>(end: Offset(downShare, upShare)),
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              builder: (context, shares, _) {
                return CustomPaint(
                  painter: _DonutPainter(
                    downShare: shares.dx.clamp(0.0, 1.0),
                    upShare: shares.dy.clamp(0.0, 1.0),
                    trackColor: trackColor,
                    downColor: downColor,
                    upColor: upColor,
                  ),
                );
              },
            ),
          ),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  parts.value,
                  key: const ValueKey<String>('session_traffic_total_value'),
                  maxLines: 1,
                  style:
                      BrickTypography.monoLog(
                        color: active
                            ? colors.textPrimary
                            : colors.textSecondary,
                      ).copyWith(
                        fontSize: 17,
                        height: 1,
                        letterSpacing: -0.4,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
                const SizedBox(height: 1),
                Text(
                  parts.unit,
                  key: const ValueKey<String>('session_traffic_total_unit'),
                  maxLines: 1,
                  style: BrickTypography.monoLog(color: colors.textMuted)
                      .copyWith(
                        fontSize: 8.5,
                        height: 1.1,
                        letterSpacing: 0.3,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Splits `33.0 KiB` into its numeric value and unit for the donut centre.
({String value, String unit}) _splitBytes(String formatted) {
  final space = formatted.lastIndexOf(' ');
  if (space < 0) return (value: formatted, unit: '');
  return (
    value: formatted.substring(0, space),
    unit: formatted.substring(space + 1),
  );
}

/// Paints the track, the download arc and the upload arc with rounded caps.
class _DonutPainter extends CustomPainter {
  _DonutPainter({
    required this.downShare,
    required this.upShare,
    required this.trackColor,
    required this.downColor,
    required this.upColor,
  });

  static const double _stroke = 9;
  static const double _radius = 38;
  static const double _gap = 3;
  static const double _circumference = 2 * math.pi * _radius;

  final double downShare;
  final double upShare;
  final Color trackColor;
  final Color downColor;
  final Color upColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(center: center, radius: _radius);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..color = trackColor;
    canvas.drawCircle(center, _radius, track);

    final hasBoth = downShare > 0 && upShare > 0;
    final gap = hasBoth ? _gap : 0;
    final downLen = math.max(0, _circumference * downShare - gap);
    final upLen = math.max(0, _circumference * upShare - gap);
    const startAngle = -math.pi / 2;

    if (downLen > 0) {
      final downPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..strokeCap = StrokeCap.round
        ..color = downColor;
      canvas.drawArc(
        rect,
        startAngle,
        downLen / _circumference * 2 * math.pi,
        false,
        downPaint,
      );
    }
    if (upLen > 0) {
      final upPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..strokeCap = StrokeCap.round
        ..color = upColor;
      canvas.drawArc(
        rect,
        startAngle + downShare * 2 * math.pi,
        upLen / _circumference * 2 * math.pi,
        false,
        upPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) {
    return oldDelegate.downShare != downShare ||
        oldDelegate.upShare != upShare ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.downColor != downColor ||
        oldDelegate.upColor != upColor;
  }
}

/// One direction: arrow tile, label and the running total leaf.
class _LegendRow extends StatelessWidget {
  const _LegendRow({required this.downlink, required this.active});

  final bool downlink;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final accent = downlink ? colors.stateConnected : colors.brandBrick;
    final arrowColor = active ? accent : colors.textMuted;
    final label = downlink
        ? 'connection.traffic_download'.tr()
        : 'connection.traffic_upload'.tr();

    return Row(
      children: [
        Container(
          width: 16,
          height: 16,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: arrowColor.withValues(alpha: active ? 0.14 : 0.10),
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: arrowColor.withValues(alpha: active ? 0.34 : 0.20),
            ),
          ),
          // The arrow is decoration; the label carries the meaning.
          child: ExcludeSemantics(
            child: Text(
              downlink ? '\u2193' : '\u2191',
              style: BrickTypography.monoLog(
                color: arrowColor,
              ).copyWith(fontSize: 9, height: 1, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BrickTypography.uiStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w500,
                  color: colors.textMuted,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 1),
              _TotalText(
                downlink: downlink,
                valueKey: ValueKey<String>(
                  downlink
                      ? 'session_traffic_down_total'
                      : 'session_traffic_up_total',
                ),
                color: active ? colors.textPrimary : colors.textSecondary,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One direction's live speed: arrow plus the speed leaf.
class _SpeedRow extends StatelessWidget {
  const _SpeedRow({required this.downlink, required this.active});

  final bool downlink;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final arrowColor = active
        ? (downlink ? colors.stateConnected : colors.brandBrick)
        : colors.textMuted;
    return Row(
      children: [
        ExcludeSemantics(
          child: Text(
            downlink ? '\u2193' : '\u2191',
            style: BrickTypography.monoLog(color: arrowColor)
                .copyWith(fontSize: 8, height: 1, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: _SpeedText(
            downlink: downlink,
            valueKey: ValueKey<String>(
              downlink
                  ? 'session_traffic_down_speed'
                  : 'session_traffic_up_speed',
            ),
            color: colors.textMuted,
          ),
        ),
      ],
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
      fontSize: 8.5,
      fontWeight: FontWeight.w500,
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
    return _MonoValue(
      valueKey: valueKey,
      text: total,
      color: color,
      fontSize: 11,
      fontWeight: FontWeight.w700,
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
    required this.fontWeight,
  });

  /// Key placed on the value [Text] itself, so tests and accessibility tools
  /// can read the exact string a direction is showing.
  final Key? valueKey;
  final String text;
  final Color color;
  final double fontSize;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      // Transfer rates are technical data: LTR island under Persian RTL.
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Text(
          text,
          key: valueKey,
          maxLines: 1,
          style: BrickTypography.monoLog(color: color).copyWith(
            fontSize: fontSize,
            height: 1.15,
            fontWeight: fontWeight,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// `SESSION` caption and the 1 Hz clock. The only leaf on this card that
/// rebuilds every second, and only while a session runs.
class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return Container(
      padding: const EdgeInsets.only(top: 7),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.glassBorder)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'connection.traffic_session_label'.tr(),
              key: const ValueKey<String>('session_traffic_session_label'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BrickTypography.monoCaption(color: colors.textMuted)
                  .copyWith(
                    fontSize: 8.5,
                    letterSpacing: 1,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          const SizedBox(width: 6),
          const Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerEnd,
              child: _SessionClock(),
            ),
          ),
        ],
      ),
    );
  }
}

/// 1 Hz session clock leaf: selects only its own formatted duration.
class _SessionClock extends ConsumerWidget {
  const _SessionClock();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.brickColors;
    final duration = ref.watch(
      sessionDurationProvider.select(TrafficFormatter.formatDuration),
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Text(
        duration,
        key: const ValueKey<String>('session_traffic_timer'),
        maxLines: 1,
        style: BrickTypography.monoLog(color: colors.textSecondary).copyWith(
          fontSize: 11,
          height: 1.15,
          letterSpacing: -0.2,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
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
