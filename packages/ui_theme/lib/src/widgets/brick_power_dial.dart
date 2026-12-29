// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_tokens.dart';
import 'brick_icon.dart';

/// Preview-theme power dial: concentric signal rings, a soft state halo and a
/// circular gradient power button (88dp) that drives connect / disconnect.
///
/// Exposes all [BrickOrbState] values through [BrickOrbStateVisual].
/// WCAG 2.1 SC 2.3.3: under reduced motion ([MediaQueryData.disableAnimations])
/// the connecting halo never breathes.
class BrickPowerDial extends StatefulWidget {
  /// Creates a power dial.
  const BrickPowerDial({
    super.key,
    required this.state,
    this.onTap,
    this.semanticLabel,
    this.size = 212.0,
  });

  /// Current visual state.
  final BrickOrbState state;

  /// Tap handler. `null` disables the button.
  final VoidCallback? onTap;

  /// Accessibility label for the button.
  final String? semanticLabel;

  /// Outer diameter of the ring stack in logical pixels.
  final double size;

  @override
  State<BrickPowerDial> createState() => _BrickPowerDialState();
}

class _BrickPowerDialState extends State<BrickPowerDial>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breatheController;
  late final Animation<double> _breatheOpacity;
  bool _pressed = false;
  bool _reduceMotion = false;

  bool get _isBreathing =>
      widget.state == BrickOrbState.connecting ||
      widget.state == BrickOrbState.reconnecting;

  @override
  void initState() {
    super.initState();
    _breatheController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );
    _breatheOpacity = Tween<double>(begin: 0.55, end: 1.0).animate(
      CurvedAnimation(parent: _breatheController, curve: Curves.easeInOut),
    );
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant BrickPowerDial oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) _syncAnimation();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _syncAnimation();
  }

  void _syncAnimation() {
    if (!mounted) return;
    if (_isBreathing && !_reduceMotion) {
      if (!_breatheController.isAnimating) {
        _breatheController.repeat(reverse: true);
      }
    } else {
      _breatheController.stop();
      _breatheController.value = 0;
    }
  }

  @override
  void dispose() {
    _breatheController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final visual = widget.state.visual;
    final size = widget.size;
    final buttonSize = math.min(88.0, size * 0.42);
    final accentMotion = _reduceMotion ? Duration.zero : BrickMotion.accent;

    final halo = AnimatedContainer(
      duration: accentMotion,
      curve: BrickMotion.curveStandard,
      width: size + 20,
      height: size + 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            visual.accent.withValues(alpha: 0.18),
            visual.accent.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.68],
        ),
      ),
    );

    Widget button = AnimatedContainer(
      duration: accentMotion,
      curve: BrickMotion.curveStandard,
      width: buttonSize,
      height: buttonSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          center: const Alignment(-0.3, -0.44),
          radius: 0.95,
          colors: [
            Color.alphaBlend(
              visual.accent.withValues(alpha: 0.40),
              colors.surface,
            ),
            Color.alphaBlend(
              visual.accent.withValues(alpha: 0.16),
              colors.surface,
            ),
            colors.surface,
          ],
          stops: const [0.0, 0.55, 1.0],
        ),
        border: Border.all(
          color: visual.accent.withValues(alpha: 0.45),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: visual.accent.withValues(alpha: 0.34),
            blurRadius: 38,
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: widget.onTap,
          onHighlightChanged: (highlighted) {
            setState(() => _pressed = highlighted);
          },
          splashColor: visual.accent.withValues(alpha: 0.18),
          highlightColor: visual.accent.withValues(alpha: 0.08),
          child: Center(
            child: BrickIcon(
              BrickGlyphs.power,
              size: buttonSize * 0.5,
              color: colors.textPrimary,
            ),
          ),
        ),
      ),
    );

    button = AnimatedScale(
      scale: _pressed ? 0.94 : 1.0,
      duration: _reduceMotion ? Duration.zero : BrickMotion.press,
      curve: BrickMotion.curveStandard,
      child: button,
    );

    return Semantics(
      button: true,
      enabled: widget.onTap != null,
      label: widget.semanticLabel,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            IgnorePointer(
              child: _isBreathing && !_reduceMotion
                  ? FadeTransition(opacity: _breatheOpacity, child: halo)
                  : halo,
            ),
            for (final factor in const <double>[1.0, 0.79, 0.585])
              IgnorePointer(
                child: Container(
                  width: size * factor,
                  height: size * factor,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.ring, width: 1.0),
                  ),
                ),
              ),
            button,
          ],
        ),
      ),
    );
  }
}
