// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_tokens.dart';
import '../brick_typography.dart';
import 'brick_icon.dart';

/// Gradient "Smart Auto" card shown at the top of the Servers list.
class BrickSmartAutoCard extends StatefulWidget {
  /// Creates a Smart Auto card.
  const BrickSmartAutoCard({
    super.key,
    required this.title,
    required this.subtitle,
    this.badgeLabel,
    required this.visual,
    this.selected = false,
    this.onTap,
    this.tapKey,
    this.selectedKey,
    this.semanticLabel,
  });

  /// Card title (`Smart Auto`).
  final String title;

  /// One-line subtitle.
  final String subtitle;

  /// Optional short badge text; hidden when null.
  final String? badgeLabel;

  /// State visual tokens for the gradient.
  final BrickStateVisual visual;

  /// Whether Smart Auto is the active location target.
  final bool selected;

  /// Tap handler.
  final VoidCallback? onTap;

  /// Optional key on the inner [InkWell].
  final Key? tapKey;

  /// Optional key on the selected indicator.
  final Key? selectedKey;

  /// Accessibility label.
  final String? semanticLabel;

  @override
  State<BrickSmartAutoCard> createState() => _BrickSmartAutoCardState();
}

class _BrickSmartAutoCardState extends State<BrickSmartAutoCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final visual = widget.visual;
    final radius = BorderRadius.circular(BrickRadius.autoCard);

    return Semantics(
      button: widget.onTap != null,
      selected: widget.selected,
      label: widget.semanticLabel,
      child: AnimatedScale(
        scale: _pressed ? 0.985 : 1.0,
        duration: reduceMotion ? Duration.zero : BrickMotion.press,
        curve: BrickMotion.curveStandard,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: visual.gradient,
            boxShadow: [
              BoxShadow(
                color: visual.accent.withValues(alpha: isDark ? 0.30 : 0.20),
                blurRadius: 26,
                spreadRadius: -6,
                offset: const Offset(0, 10),
              ),
            ],
          ),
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
                splashColor: visual.ink.withValues(alpha: 0.08),
                highlightColor: visual.ink.withValues(alpha: 0.04),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: BrickSpacing.minTouchTarget + 20,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: visual.ink.withValues(alpha: 0.10),
                          ),
                          child: BrickIcon(
                            BrickGlyphs.zap,
                            size: 24,
                            color: visual.ink,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BrickTypography.uiStyle(
                                  fontSize: BrickTypography.sizeHeadline,
                                  fontWeight: FontWeight.w700,
                                  color: visual.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                widget.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BrickTypography.uiStyle(
                                  fontSize: BrickTypography.sizeLabel,
                                  fontWeight: FontWeight.w400,
                                  color: visual.inkSoft,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (widget.selected)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 8),
                            child: KeyedSubtree(
                              key: widget.selectedKey,
                              child: BrickIcon(
                                BrickGlyphs.check,
                                size: 20,
                                color: visual.ink,
                              ),
                            ),
                          ),
                        if (widget.badgeLabel case final badge?)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: visual.chipBg,
                              borderRadius: BorderRadius.circular(
                                BrickRadius.pill,
                              ),
                            ),
                            child: Text(
                              badge,
                              maxLines: 1,
                              style: BrickTypography.uiStyle(
                                fontSize: BrickTypography.sizeLabel,
                                fontWeight: FontWeight.w500,
                                color: visual.ink,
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
