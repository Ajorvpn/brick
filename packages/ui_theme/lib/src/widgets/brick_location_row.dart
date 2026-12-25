// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_flags.dart';
import '../brick_tokens.dart';
import '../brick_typography.dart';
import 'brick_icon.dart';

/// Preview-theme location row used in the Servers list.
///
/// A clean Windscribe-style card: a crisp rounded flag tile on the leading
/// edge, the country name with a subtle availability status line, and a
/// trailing check circle (selected) or chevron (idle). Selected cards get an
/// accent border, a soft accent wash and glow.
class BrickLocationRow extends StatefulWidget {
  /// Creates a location row.
  const BrickLocationRow({
    super.key,
    required this.flagCode,
    required this.title,
    required this.hint,
    required this.selected,
    required this.accentColor,
    this.onTap,
    this.tapKey,
    this.selectedKey,
    this.dimmed = false,
    this.semanticLabel,
  });

  /// ISO 3166-1 alpha-2 country code (e.g. `DE`) or `ZZ` for unknown.
  final String flagCode;

  /// Location name.
  final String title;

  /// Secondary hint line (e.g. `Available`).
  final String hint;

  /// Whether this row is the active location.
  final bool selected;

  /// Accent color for the selected border, glow and check circle.
  final Color accentColor;

  /// Tap handler.
  final VoidCallback? onTap;

  /// Optional key on the inner [InkWell].
  final Key? tapKey;

  /// Optional key on the selected check circle.
  final Key? selectedKey;

  /// Dims the row (e.g. temporarily unavailable on this network).
  final bool dimmed;

  /// Accessibility label.
  final String? semanticLabel;

  @override
  State<BrickLocationRow> createState() => _BrickLocationRowState();
}

class _BrickLocationRowState extends State<BrickLocationRow> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final selected = widget.selected;
    final accent = widget.accentColor;
    final radius = BorderRadius.circular(22);
    final statusColor = widget.dimmed
        ? colors.stateConnecting
        : colors.stateConnected;

    final row = AnimatedScale(
      scale: _pressed ? 0.985 : 1.0,
      duration: reduceMotion ? Duration.zero : BrickMotion.press,
      curve: BrickMotion.curveStandard,
      child: AnimatedContainer(
        duration: reduceMotion ? Duration.zero : BrickMotion.standard,
        curve: BrickMotion.curveStandard,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: selected
                ? [
                    Color.alphaBlend(
                      accent.withValues(alpha: isDark ? 0.22 : 0.14),
                      colors.surfaceElevated,
                    ),
                    colors.surface,
                  ]
                : [colors.surfaceElevated, colors.surface],
          ),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: isDark ? 0.85 : 0.75)
                : colors.glassBorder,
            width: selected ? 1.25 : 1.0,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: isDark ? 0.24 : 0.16),
                    blurRadius: 24,
                    spreadRadius: -6,
                    offset: const Offset(0, 8),
                  ),
                ]
              : [
                  BoxShadow(
                    color: colors.tintedShadow,
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: widget.tapKey,
              onTap: widget.onTap,
              onHighlightChanged: (highlighted) {
                setState(() => _pressed = highlighted);
              },
              splashColor: accent.withValues(alpha: 0.12),
              highlightColor: colors.textPrimary.withValues(alpha: 0.04),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 76),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 14, 12),
                  child: Row(
                    children: [
                      _FlagTile(flagCode: widget.flagCode),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BrickTypography.uiStyle(
                                fontSize: BrickTypography.sizeHeadline,
                                fontWeight: FontWeight.w700,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: statusColor,
                                    boxShadow: [
                                      BoxShadow(
                                        color: statusColor.withValues(
                                          alpha: 0.55,
                                        ),
                                        blurRadius: 6,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: Text(
                                    widget.hint,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: BrickTypography.uiStyle(
                                      fontSize: BrickTypography.sizeLabel,
                                      fontWeight: FontWeight.w500,
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      AnimatedSwitcher(
                        duration: reduceMotion
                            ? Duration.zero
                            : BrickMotion.tint,
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeIn,
                        child: selected
                            ? Container(
                                key: widget.selectedKey ?? const ValueKey('on'),
                                width: 30,
                                height: 30,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: accent,
                                ),
                                child: BrickIcon(
                                  BrickGlyphs.check,
                                  size: 16,
                                  color: colors.onAccent,
                                ),
                              )
                            : Container(
                                key: const ValueKey('off'),
                                width: 30,
                                height: 30,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: colors.controlSurface,
                                  border: Border.all(color: colors.glassBorder),
                                ),
                                child: BrickDirectionalIcon(
                                  BrickGlyphs.chevronRight,
                                  size: 18,
                                  color: colors.textMuted,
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
    );

    final semantic = Semantics(
      button: widget.onTap != null,
      selected: selected,
      label: widget.semanticLabel ?? widget.title,
      child: row,
    );

    return widget.dimmed ? Opacity(opacity: 0.55, child: semantic) : semantic;
  }
}

/// Crisp rounded-rectangle flag tile with a globe fallback for unknown
/// locations.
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
        child: BrickIcon(BrickGlyphs.globe, size: 22, color: colors.textMuted),
      ),
    );

    return Container(
      width: 58,
      height: 42,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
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
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}
