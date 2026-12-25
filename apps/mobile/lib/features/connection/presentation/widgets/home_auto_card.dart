// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:mobile/features/connection/presentation/widgets/route_radar_card.dart';
import 'package:ui_theme/ui_theme.dart';

/// Home carousel card for Smart Auto.
///
/// It uses the same surface language as the Traffic and Top Routes cards:
/// a dark surface tinted by the current connection state. When Smart Auto has
/// resolved a country, the card shows that country's flag and its measured
/// latency from the Top Routes ranking, so the Auto card and the neighbouring
/// route cards tell one consistent story.
class HomeAutoCard extends StatefulWidget {
  /// Creates the Home Smart Auto card.
  const HomeAutoCard({
    super.key,
    required this.state,
    required this.countryCode,
    required this.countryName,
    required this.badgeLabel,
    this.candidate,
    this.selected = false,
    this.activeKey,
    this.onTap,
    this.semanticLabel,
  });

  /// Current authoritative orb state, used only for the card accent color.
  final BrickOrbState state;

  /// Resolved ISO-3166 country code, or empty when Auto has no country yet.
  final String countryCode;

  /// Localized country name, or the Auto title when unresolved.
  final String countryName;

  /// Short state chip label (`Connect`, `Connecting`, `Connected`, ...).
  final String badgeLabel;

  /// Measured route for [countryCode], when the Top Routes test has one.
  final RouteRadarCandidate? candidate;

  /// Whether Smart Auto is the active location target.
  final bool selected;

  /// Optional key applied to the card content while this card is selected.
  final Key? activeKey;

  /// Tap handler.
  final VoidCallback? onTap;

  /// Accessibility label.
  final String? semanticLabel;

  @override
  State<HomeAutoCard> createState() => _HomeAutoCardState();
}

class _HomeAutoCardState extends State<HomeAutoCard> {
  bool _pressed = false;

  Color _accentFor(BrickSemanticColors colors, BrickOrbState state) {
    return switch (state) {
      BrickOrbState.connected => colors.stateConnected,
      BrickOrbState.connecting ||
      BrickOrbState.reconnecting => colors.stateConnecting,
      BrickOrbState.disconnecting => colors.stateDisconnecting,
      BrickOrbState.error || BrickOrbState.killSwitch => colors.stateError,
      BrickOrbState.disconnected => colors.brandBrick,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final accent = _accentFor(colors, widget.state);
    final radius = BorderRadius.circular(BrickRadius.heroCard);
    final pressDuration = reduceMotion ? Duration.zero : BrickMotion.press;
    final selected = widget.selected;

    return Semantics(
      button: widget.onTap != null,
      selected: selected,
      label: widget.semanticLabel,
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1.0,
        duration: pressDuration,
        curve: BrickMotion.curveStandard,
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
              color: accent.withValues(
                alpha: selected
                    ? (isDark ? 0.42 : 0.38)
                    : (isDark ? 0.28 : 0.32),
              ),
            ),
            boxShadow: [
              BoxShadow(
                color: colors.tintedShadow,
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: KeyedSubtree(
            key: selected ? widget.activeKey : null,
            child: ClipRRect(
              borderRadius: radius,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: radius,
                  onTap: widget.onTap,
                  onHighlightChanged: (highlighted) {
                    setState(() => _pressed = highlighted);
                  },
                  splashColor: accent.withValues(alpha: 0.08),
                  highlightColor: Colors.transparent,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(13, 14, 13, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          height: 18,
                          child: Row(
                            children: [
                              BrickIcon(
                                BrickGlyphs.zap,
                                size: 12,
                                color: accent,
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  'servers.route_radar_title'.tr(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style:
                                      BrickTypography.monoCaption(color: accent)
                                          .copyWith(
                                            fontSize: 10,
                                            letterSpacing: 1.15,
                                            fontWeight: FontWeight.w700,
                                          ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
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
                                    widget.badgeLabel,
                                    key: const ValueKey<String>(
                                      'home_auto_badge',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        BrickTypography.monoLog(color: accent)
                                            .copyWith(
                                              fontSize: 8,
                                              letterSpacing: 0.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Expanded(
                          child: Row(
                            children: [
                              SizedBox(
                                width: 64,
                                height: 64,
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Container(
                                      width: 64,
                                      height: 64,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: accent.withValues(alpha: 0.10),
                                        border: Border.all(
                                          color: accent.withValues(alpha: 0.22),
                                        ),
                                      ),
                                      child: _AutoFlag(
                                        countryCode: widget.countryCode,
                                        accent: accent,
                                      ),
                                    ),
                                    if (selected)
                                      Positioned(
                                        top: -2,
                                        right: -2,
                                        child: Container(
                                          width: 18,
                                          height: 18,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: accent,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: colors.surface,
                                              width: 1.5,
                                            ),
                                          ),
                                          child: Icon(
                                            BrickIcons.check,
                                            size: 10,
                                            color: colors.onAccent,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'home.location_label'.tr(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          BrickTypography.monoCaption(
                                            color: colors.textMuted,
                                          ).copyWith(
                                            fontSize: 8,
                                            letterSpacing: 1,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      widget.countryName,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: BrickTypography.uiStyle(
                                        fontSize: 17,
                                        height: 1.08,
                                        fontWeight: FontWeight.w700,
                                        color: colors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    if (widget.candidate != null)
                                      _AutoPing(
                                        candidate: widget.candidate!,
                                        accent: accent,
                                      )
                                    else
                                      Text(
                                        'home.location_best_available'.tr(),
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
                            ],
                          ),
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
    );
  }
}

class _AutoFlag extends StatelessWidget {
  const _AutoFlag({required this.countryCode, required this.accent});

  final String countryCode;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final asset = countryCode.isEmpty ? null : BrickFlags.assetFor(countryCode);
    final fallback = Center(
      child: BrickIcon(BrickGlyphs.globe, size: 18, color: accent),
    );
    return Container(
      width: 48,
      height: 32,
      decoration: BoxDecoration(
        color: colors.controlSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent.withValues(alpha: 0.32)),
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

class _AutoPing extends StatelessWidget {
  const _AutoPing({required this.candidate, required this.accent});

  final RouteRadarCandidate candidate;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final failed = candidate.timedOut;
    final pending = !candidate.isTested;
    final color = failed
        ? colors.stateError
        : pending
        ? colors.textMuted
        : accent;
    final label = failed
        ? 'servers.route_radar_timeout'.tr()
        : pending
        ? '···'
        : candidate.latencyLabel;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        BrickIcon(BrickGlyphs.signal, size: 11, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            key: const ValueKey<String>('home_auto_ping'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: BrickTypography.monoLog(color: color)
                .copyWith(fontSize: 11, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
