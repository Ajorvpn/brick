// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_flags.dart';
import 'brick_icon.dart';

/// Rounded 3:2 flag tile showing the bundled flag image for an ISO-2 country
/// code, or a globe glyph when the location is unknown or unbundled.
///
/// The full flag stays visible (no circular crop) so country shapes read
/// correctly.
class BrickFlagBadge extends StatelessWidget {
  /// Creates a flag badge.
  const BrickFlagBadge({
    super.key,
    required this.flagCode,
    this.size = 44.0,
    this.backgroundColor,
    this.borderColor,
  });

  /// ISO 3166-1 alpha-2 country code (e.g. `DE`) or `ZZ` for unknown.
  final String flagCode;

  /// Tile width in logical pixels; height is two thirds of the width (3:2).
  final double size;

  /// Optional circle fill override.
  final Color? backgroundColor;

  /// Optional circle border override.
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final asset = BrickFlags.assetFor(flagCode);
    final fallback = ColoredBox(
      color: backgroundColor ?? colors.surfaceElevated,
      child: Center(
        child: BrickIcon(
          BrickGlyphs.globe,
          size: size * 0.4,
          color: colors.textSecondary,
        ),
      ),
    );
    final height = size * (2 / 3);
    final radius = BorderRadius.circular(size * 0.2);

    return Container(
      width: size,
      height: height,
      decoration: BoxDecoration(
        color: backgroundColor ?? colors.surfaceElevated,
        borderRadius: radius,
        border: Border.all(color: borderColor ?? colors.glassBorder),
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
