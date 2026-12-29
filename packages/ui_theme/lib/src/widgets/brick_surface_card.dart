// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_elevation.dart';
import '../brick_tokens.dart';

/// Preview-theme grouped card: rounded 22, a soft diffuse shadow and a top
/// sheen over the elevated surface.
///
/// When [accent] is given the card wears the state-tinted gradient, accent
/// border and glow of the active cards on Home and the Proxy Sharing sheet.
class BrickSurfaceCard extends StatelessWidget {
  const BrickSurfaceCard({
    super.key,
    required this.child,
    this.accent,
    this.padding = EdgeInsets.zero,
    this.borderRadius = 22,
  });

  /// Card content.
  final Widget child;

  /// State accent; non-null tints the card gradient, border and glow.
  final Color? accent;

  /// Padding around [child].
  final EdgeInsetsGeometry padding;

  /// Corner radius (22 by default, matching the Proxy Sharing sheet cards).
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final radius = BorderRadius.circular(borderRadius);
    final tint = accent;
    final active = tint != null;
    final sheen = isDark
        ? Colors.white.withValues(alpha: 0.035)
        : Colors.transparent;

    return AnimatedContainer(
      duration: reduceMotion ? Duration.zero : BrickMotion.accent,
      curve: BrickMotion.curveStandard,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: active
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  Color.lerp(colors.surface, tint, isDark ? 0.14 : 0.10)!,
                  colors.surfaceElevated,
                ],
              )
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const <double>[0, 0.42, 1],
                colors: <Color>[
                  Color.alphaBlend(sheen, colors.surface),
                  colors.surface,
                  colors.surface,
                ],
              ),
        border: Border.all(
          color: active
              ? tint.withValues(alpha: isDark ? 0.34 : 0.28)
              : colors.glassBorder,
        ),
        boxShadow: brickCardShadow(
          colors: colors,
          accent: tint ?? colors.brandBrick,
          active: active,
          isDark: isDark,
        ),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
