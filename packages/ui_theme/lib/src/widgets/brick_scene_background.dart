// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_tokens.dart';

/// Full-screen scene background: vertical screen gradient plus a state-tinted
/// glow behind the hero content and a soft floor glow behind the dock.
///
/// The hero glow is stretched vertically (an ellipse) so it fades out near the
/// bottom edge instead of ending in a circle on top of the cards; the floor
/// glow keeps the state tint alive in the lower half of the screen. Both only
/// interpolate a color and are guarded by [MediaQueryData.disableAnimations]
/// (reduced motion).
class BrickSceneBackground extends StatelessWidget {
  /// Creates a scene background.
  const BrickSceneBackground({
    super.key,
    required this.state,
    required this.child,
    this.glowKey,
  });

  /// Current connection state driving the glow color.
  final BrickOrbState state;

  /// Foreground content.
  final Widget child;

  /// Optional key placed on the glow [DecoratedBox].
  final Key? glowKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final glow = state.visual.glow;

    return ColoredBox(
      color: colors.background,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, 0.42, 1],
                colors: [
                  colors.screenTop,
                  colors.screenMid,
                  colors.screenBottom,
                ],
              ),
            ),
          ),
          IgnorePointer(
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: glow),
              duration: reduceMotion ? Duration.zero : BrickMotion.glow,
              curve: BrickMotion.curveStandard,
              builder: (context, glowColor, _) {
                final tint = glowColor ?? glow;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // Floor glow: keeps the state tint alive behind the cards
                    // and the dock so the gradient never dies out in the
                    // lower half of the screen.
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0, 0.9),
                          radius: 0.95,
                          stops: const [0, 0.55, 1],
                          colors: [
                            tint.withValues(alpha: isDark ? 0.12 : 0.072),
                            tint.withValues(alpha: isDark ? 0.05 : 0.03),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                    // Hero glow: stretched vertically into an ellipse so it
                    // fades out near the bottom edge instead of ending in a
                    // circle on top of the cards.
                    Transform.scale(
                      scaleY: 1.55,
                      alignment: Alignment.topCenter,
                      child: DecoratedBox(
                        key: glowKey,
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(0, -0.76),
                            radius: 1.11,
                            stops: const [0, 0.48, 1],
                            colors: [
                              tint.withValues(alpha: isDark ? 0.20 : 0.12),
                              tint.withValues(alpha: isDark ? 0.10 : 0.06),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          child,
        ],
      ),
    );
  }
}
