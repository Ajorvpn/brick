// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_tokens.dart';

/// Full-screen scene background: vertical screen gradient plus a state-tinted
/// radial glow behind the hero content.
///
/// The glow only interpolates a color and is guarded by
/// [MediaQueryData.disableAnimations] (reduced motion).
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
                return DecoratedBox(
                  key: glowKey,
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, -0.62),
                      radius: 1.05,
                      colors: [
                        (glowColor ?? glow).withValues(
                          alpha: isDark ? 0.32 : 0.20,
                        ),
                        Colors.transparent,
                      ],
                    ),
                  ),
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
