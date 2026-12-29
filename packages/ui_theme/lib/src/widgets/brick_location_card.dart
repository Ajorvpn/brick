// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_elevation.dart';
import '../brick_flags.dart';
import '../brick_tokens.dart';
import '../brick_typography.dart';
import 'brick_icon.dart';

/// Preview-theme location card used in the Home carousel.
///
/// A 46×34 flag tile sits top-left with a 30dp selection badge top-right
/// (accent check when selected, neutral chevron otherwise). The bottom carries
/// the mono caption and the location name. Selected cards paint the soft
/// accent gradient, accent border and accent glow.
class BrickLocationCard extends StatefulWidget {
  /// Creates a location card.
  const BrickLocationCard({
    super.key,
    required this.flagCode,
    required this.label,
    required this.name,
    required this.selected,
    required this.visual,
    this.activeKey,
    this.onTap,
    this.tapKey,
    this.semanticLabel,
  });

  /// ISO 3166-1 alpha-2 country code (e.g. `SG`) or `ZZ` for unknown.
  final String flagCode;

  /// Small caption above the name (e.g. `Location`).
  final String label;

  /// Large location name (e.g. `Singapore`).
  final String name;

  /// Whether this card is the active location.
  final bool selected;

  /// State visual tokens for the selected tint and glow.
  final BrickStateVisual visual;

  /// Optional key applied to the card content while this card is selected.
  ///
  /// It wraps the inner content (not the animated surface), so the card keeps
  /// its element identity and the selection tint animates smoothly.
  final Key? activeKey;

  /// Tap handler.
  final VoidCallback? onTap;

  /// Optional key placed on the inner [InkWell].
  final Key? tapKey;

  /// Accessibility label.
  final String? semanticLabel;

  @override
  State<BrickLocationCard> createState() => _BrickLocationCardState();
}

class _BrickLocationCardState extends State<BrickLocationCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final visual = widget.visual;
    final selected = widget.selected;
    final radius = BorderRadius.circular(BrickRadius.carouselCard);
    final captionColor = selected ? visual.accent : colors.textMuted;
    final accentMotion = reduceMotion ? Duration.zero : BrickMotion.accent;
    final pressMotion = reduceMotion ? Duration.zero : BrickMotion.press;

    return Semantics(
      button: widget.onTap != null,
      selected: selected,
      label: widget.semanticLabel,
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1.0,
        duration: pressMotion,
        curve: BrickMotion.curveStandard,
        child: AnimatedContainer(
          duration: accentMotion,
          curve: BrickMotion.curveStandard,
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: selected
                  ? [
                      Color.lerp(
                        colors.surface,
                        visual.accent,
                        isDark ? 0.14 : 0.10,
                      )!,
                      colors.surfaceElevated,
                    ]
                  : [colors.surface, colors.surface],
            ),
            border: Border.all(
              color: selected
                  ? visual.accent.withValues(alpha: isDark ? 0.34 : 0.28)
                  : colors.glassBorder,
            ),
            boxShadow: brickCardShadow(
              colors: colors,
              accent: visual.accent,
              active: selected,
              isDark: isDark,
            ),
          ),
          child: KeyedSubtree(
            key: selected ? widget.activeKey : null,
            child: ClipRRect(
              borderRadius: radius,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: widget.tapKey,
                  borderRadius: radius,
                  onTap: widget.onTap,
                  onHighlightChanged: (highlighted) {
                    setState(() => _pressed = highlighted);
                  },
                  splashColor: colors.textPrimary.withValues(alpha: 0.08),
                  highlightColor: Colors.transparent,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(13, 13, 13, 11),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _FlagTile(flagCode: widget.flagCode),
                            const Spacer(),
                            _SelectionBadge(
                              selected: selected,
                              visual: visual,
                              duration: accentMotion,
                            ),
                          ],
                        ),
                        const Spacer(),
                        Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              BrickTypography.monoCaption(color: captionColor)
                                  .copyWith(
                                    fontSize: 9,
                                    letterSpacing: 1.1,
                                    fontWeight: FontWeight.w700,
                                  ),
                        ),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            widget.name,
                            maxLines: 1,
                            style: BrickTypography.uiStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: colors.textPrimary,
                              height: 1.25,
                              letterSpacing: -0.1,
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
        ),
      ),
    );
  }
}

/// 46×34 rounded flag tile with a globe fallback for unknown locations.
class _FlagTile extends StatelessWidget {
  const _FlagTile({required this.flagCode});

  final String flagCode;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final asset = BrickFlags.assetFor(flagCode);
    final fallback = ColoredBox(
      color: colors.controlSurface,
      child: Center(
        child: BrickIcon(BrickGlyphs.globe, size: 18, color: colors.textMuted),
      ),
    );
    return Container(
      width: 46,
      height: 34,
      decoration: BoxDecoration(
        color: colors.controlSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.glassBorder),
        boxShadow: [
          BoxShadow(
            color: colors.tintedShadow.withValues(alpha: 0.35),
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
              alignment: Alignment.center,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

/// 30dp selection badge: accent check when selected, neutral chevron when not.
class _SelectionBadge extends StatelessWidget {
  const _SelectionBadge({
    required this.selected,
    required this.visual,
    required this.duration,
  });

  final bool selected;
  final BrickStateVisual visual;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return AnimatedContainer(
      duration: duration,
      curve: BrickMotion.curveStandard,
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? visual.accent : colors.controlSurface,
        border: Border.all(
          color: selected ? Colors.transparent : colors.glassBorder,
        ),
      ),
      child: selected
          ? BrickIcon(
              BrickGlyphs.check,
              key: const ValueKey<String>('location_card_selected_check'),
              size: 16,
              color: colors.onAccent,
            )
          : BrickDirectionalIcon(
              BrickGlyphs.chevronRight,
              key: const ValueKey<String>('location_card_chevron'),
              size: 16,
              color: colors.textMuted,
            ),
    );
  }
}
