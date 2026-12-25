// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_tokens.dart';
import '../brick_typography.dart';
import 'brick_flag_badge.dart';
import 'brick_icon.dart';

/// Preview-theme location card used in the Home carousel.
///
/// Selected cards paint the state tint gradient, a chip and a soft glow.
/// Unselected cards stay on the neutral surface with a decorative power badge.
class BrickLocationCard extends StatefulWidget {
  /// Creates a location card.
  const BrickLocationCard({
    super.key,
    required this.flagCode,
    required this.label,
    required this.name,
    required this.selected,
    required this.visual,
    this.chipLabel,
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

  /// Chip text shown on the selected card (e.g. `Connected`).
  final String? chipLabel;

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
    final radius = BorderRadius.circular(BrickRadius.heroCard);
    final foreground = selected ? visual.ink : colors.textPrimary;
    final soft = selected ? visual.inkSoft : colors.textMuted;

    final tintDuration = reduceMotion ? Duration.zero : BrickMotion.tint;
    final pressDuration = reduceMotion ? Duration.zero : BrickMotion.press;

    return Semantics(
      button: widget.onTap != null,
      selected: selected,
      label: widget.semanticLabel,
      child: AnimatedScale(
        scale: _pressed ? 0.96 : (selected ? 1.0 : 0.94),
        duration: _pressed ? pressDuration : tintDuration,
        curve: BrickMotion.curveStandard,
        child: AnimatedContainer(
          duration: tintDuration,
          curve: BrickMotion.curveStandard,
          decoration: BoxDecoration(
            borderRadius: radius,
            color: colors.surface,
            border: Border.all(
              color: selected
                  ? visual.accent.withValues(alpha: isDark ? 0.40 : 0.30)
                  : colors.glassBorder,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: visual.accent.withValues(
                        alpha: isDark ? 0.34 : 0.22,
                      ),
                      blurRadius: 34,
                      spreadRadius: -4,
                      offset: const Offset(0, 12),
                    ),
                  ]
                : [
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
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedOpacity(
                    opacity: selected ? 1.0 : 0.0,
                    duration: tintDuration,
                    curve: BrickMotion.curveStandard,
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: visual.gradient),
                    ),
                  ),
                  Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      key: widget.tapKey,
                      borderRadius: radius,
                      onTap: widget.onTap,
                      onHighlightChanged: (highlighted) {
                        setState(() => _pressed = highlighted);
                      },
                      splashColor: (selected ? visual.ink : colors.textPrimary)
                          .withValues(alpha: 0.08),
                      highlightColor: Colors.transparent,
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                BrickFlagBadge(
                                  flagCode: widget.flagCode,
                                  size: 48,
                                  backgroundColor: selected
                                      ? colors.surface.withValues(
                                          alpha: isDark ? 0.55 : 0.85,
                                        )
                                      : colors.surfaceElevated,
                                  borderColor: selected
                                      ? visual.accent.withValues(alpha: 0.35)
                                      : colors.glassBorder,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Align(
                                    alignment: AlignmentDirectional.centerEnd,
                                    child: selected && widget.chipLabel != null
                                        ? _Chip(
                                            label: widget.chipLabel!,
                                            visual: visual,
                                          )
                                        : !selected
                                        ? Container(
                                            width: 40,
                                            height: 40,
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: colors.dockActive,
                                            ),
                                            child: BrickIcon(
                                              BrickGlyphs.power,
                                              size: 20,
                                              color: visual.accent,
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ),
                              ],
                            ),
                            const Spacer(),
                            Text(
                              widget.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BrickTypography.uiStyle(
                                fontSize: BrickTypography.sizeLabel,
                                fontWeight: FontWeight.w500,
                                color: soft,
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(
                                widget.name,
                                maxLines: 1,
                                style: BrickTypography.locationStyle(
                                  color: foreground,
                                  fontSize: BrickTypography.sizeCardName,
                                  fontWeight: FontWeight.w500,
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
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.visual});

  final String label;
  final BrickStateVisual visual;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: visual.chipBg,
        borderRadius: BorderRadius.circular(BrickRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: visual.ink,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BrickTypography.uiStyle(
                fontSize: BrickTypography.sizeLabel,
                fontWeight: FontWeight.w500,
                color: visual.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
