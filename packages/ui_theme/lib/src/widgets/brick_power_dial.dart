// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_tokens.dart';
import 'brick_icon.dart';

/// Preview-theme power dial: concentric signal rings, a state glow and a
/// circular power button (88dp) that drives connect / disconnect.
///
/// Exposes all [BrickOrbState] values through [BrickOrbStateVisual].
/// WCAG 2.1 SC 2.3.3: under reduced motion ([MediaQueryData.disableAnimations])
/// the connecting pulse and the connected ripple never run.
class BrickPowerDial extends StatefulWidget {
  /// Creates a power dial.
  const BrickPowerDial({
    super.key,
    required this.state,
    this.onTap,
    this.semanticLabel,
    this.size = 248.0,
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
    with TickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final AnimationController _rippleController;
  bool _pressed = false;
  bool _reduceMotion = false;

  bool get _isPulsing =>
      widget.state == BrickOrbState.connecting ||
      widget.state == BrickOrbState.reconnecting;

  bool get _isRippling => widget.state == BrickOrbState.connected;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: BrickMotion.pulse,
    );
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    _syncAnimations();
  }

  @override
  void didUpdateWidget(covariant BrickPowerDial oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) _syncAnimations();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _syncAnimations();
  }

  void _syncAnimations() {
    if (!mounted) return;
    if (_isPulsing && !_reduceMotion) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else {
      _pulseController.stop();
      _pulseController.value = 0;
    }
    if (_isRippling && !_reduceMotion) {
      if (!_rippleController.isAnimating) _rippleController.repeat();
    } else {
      _rippleController.stop();
      _rippleController.value = 0;
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _rippleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final visual = widget.state.visual;
    final size = widget.size;
    final buttonSize = math.min(88.0, size * 0.4);

    Widget button = AnimatedContainer(
      duration: _reduceMotion ? Duration.zero : BrickMotion.standard,
      curve: BrickMotion.curveStandard,
      width: buttonSize,
      height: buttonSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Color.alphaBlend(
          visual.accent.withValues(alpha: isDark ? 0.20 : 0.14),
          colors.surface,
        ),
        border: Border.all(
          color: visual.accent.withValues(alpha: isDark ? 0.38 : 0.30),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: visual.accent.withValues(alpha: isDark ? 0.30 : 0.18),
            blurRadius: 36,
            spreadRadius: 2,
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
              size: buttonSize * 0.52,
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

    if (_isPulsing && !_reduceMotion) {
      button = AnimatedBuilder(
        animation: _pulseController,
        builder: (context, child) {
          return Transform.scale(
            scale: 1.0 + (_pulseController.value * 0.06),
            child: child,
          );
        },
        child: button,
      );
    }

    return Semantics(
      button: true,
      enabled: widget.onTap != null,
      label: widget.semanticLabel,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            for (final factor in const <double>[0.97, 0.80, 0.62])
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
            if (_isRippling && !_reduceMotion)
              IgnorePointer(
                child: AnimatedBuilder(
                  animation: _rippleController,
                  builder: (context, _) {
                    final t = _rippleController.value;
                    final diameter = size * (0.42 + 0.50 * t);
                    return Container(
                      width: diameter,
                      height: diameter,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: visual.accent.withValues(
                            alpha: 0.45 * (1.0 - t),
                          ),
                          width: 1.5,
                        ),
                      ),
                    );
                  },
                ),
              ),
            button,
          ],
        ),
      ),
    );
  }
}
