// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:ui_theme/ui_theme.dart';

/// Midnight Ember launch splash shown while bootstrap finishes.
///
/// Design: a glass "brick shield" built from staggered rounded bricks,
/// breathing in an ember glow with two orbit arcs and a brick-pulse loader.
/// Everything is painted on a single canvas per animated element, so no widget
/// rebuilds happen at 60 fps. All motion stops under reduced motion.
class LaunchSplash extends StatefulWidget {
  const LaunchSplash({super.key});

  @override
  State<LaunchSplash> createState() => _LaunchSplashState();
}

class _LaunchSplashState extends State<LaunchSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _motionEnabled = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _motionEnabled = false;
      _controller
        ..stop()
        ..value = 0;
    } else if (!_motionEnabled) {
      _motionEnabled = true;
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final appTitle = 'app_title'.tr();
    final message = 'launch.message'.tr();
    return Scaffold(
      backgroundColor: const Color(0xFF0B0E13),
      body: Semantics(
        container: true,
        liveRegion: true,
        label: '$appTitle — $message',
        child: ExcludeSemantics(
          child: Stack(
            fit: StackFit.expand,
            children: [
              const RepaintBoundary(
                child: CustomPaint(painter: _BackdropPainter()),
              ),
              SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 24,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          RepaintBoundary(
                            child: SizedBox(
                              width: 224,
                              height: 224,
                              child: _Emblem(animation: _controller),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            appTitle.toUpperCase(),
                            textAlign: TextAlign.center,
                            style: BrickTypography.uiStyle(
                              fontSize: 25,
                              fontWeight: FontWeight.w700,
                              color: colors.textPrimary,
                            ).copyWith(letterSpacing: 3.2),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'launch.tagline'.tr(),
                            textAlign: TextAlign.center,
                            style:
                                BrickTypography.monoCaption(
                                  color: colors.brandBrick,
                                ).copyWith(
                                  fontSize: 9.5,
                                  letterSpacing: 2.1,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                          const SizedBox(height: 38),
                          RepaintBoundary(
                            child: _BrickPulseBar(animation: _controller),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            message,
                            textAlign: TextAlign.center,
                            style: BrickTypography.uiStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w400,
                              color: colors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Connects the shared animation controller to the emblem painter.
class _Emblem extends StatelessWidget {
  const _Emblem({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _EmblemPainter(animation: animation));
  }
}

/// Connects the shared animation controller to the loader painter.
class _BrickPulseBar extends StatelessWidget {
  const _BrickPulseBar({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(150, 12),
      painter: _BrickPulsePainter(animation: animation),
    );
  }
}

/// Static dark scene with soft ember/cyan glows and a faint lattice.
class _BackdropPainter extends CustomPainter {
  const _BackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF12151D), Color(0xFF0B0E13), Color(0xFF080A0F)],
          stops: [0, 0.52, 1],
        ).createShader(rect),
    );

    final w = size.width;
    final h = size.height;
    final warmCenter = Offset(w * 0.5, h * 0.4);
    canvas.drawCircle(
      warmCenter,
      math.max(w, h) * 0.42,
      Paint()
        ..shader =
            RadialGradient(
              colors: [
                const Color(0xFFF97316).withValues(alpha: 0.16),
                const Color(0xFFF59E0B).withValues(alpha: 0.05),
                Colors.transparent,
              ],
              stops: const [0, 0.48, 1],
            ).createShader(
              Rect.fromCircle(
                center: warmCenter,
                radius: math.max(w, h) * 0.42,
              ),
            ),
    );
    final coolCenter = Offset(w * 0.12, h * 0.16);
    canvas.drawCircle(
      coolCenter,
      w * 0.56,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFF7DD3FC).withValues(alpha: 0.055),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: coolCenter, radius: w * 0.56)),
    );

    final lattice = Paint()
      ..color = Colors.white.withValues(alpha: 0.018)
      ..strokeWidth = 1;
    const step = 46.0;
    for (var x = 0.0; x <= w; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, h), lattice);
    }
    for (var y = 0.0; y <= h; y += step) {
      canvas.drawLine(Offset(0, y), Offset(w, y), lattice);
    }

    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          radius: 0.95,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.34)],
          stops: const [0.55, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _BackdropPainter oldDelegate) => false;
}

/// Animated brick shield with orbit arcs and a travelling ember wave.
class _EmblemPainter extends CustomPainter {
  _EmblemPainter({required this.animation}) : super(repaint: animation);

  final Animation<double> animation;

  @override
  void paint(Canvas canvas, Size size) {
    final t = animation.value;
    final phase = t * 2 * math.pi;
    final pulse = (math.sin(phase) + 1) / 2;
    final scale = math.min(size.width, size.height) / 224;
    final center = Offset(size.width / 2, size.height / 2);

    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..scale(scale * (1 + 0.012 * pulse), scale * (1 + 0.012 * pulse));

    _paintGlow(canvas, pulse);
    _paintOrbit(canvas, t);
    _paintShield(canvas, t, phase);

    canvas.restore();
  }

  void _paintGlow(Canvas canvas, double pulse) {
    final radius = 104 + 6 * pulse;
    canvas.drawCircle(
      Offset.zero,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFF97316).withValues(alpha: 0.22 + 0.06 * pulse),
            const Color(0xFFF59E0B).withValues(alpha: 0.08),
            Colors.transparent,
          ],
          stops: const [0, 0.45, 1],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: radius)),
    );
  }

  void _paintOrbit(Canvas canvas, double t) {
    final phase = t * 2 * math.pi;
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.08);
    canvas.drawCircle(Offset.zero, 92, ringPaint);

    final tickPaint = Paint()
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.12);
    for (var i = 0; i < 24; i++) {
      final angle = i * math.pi / 12;
      final inner = Offset(math.cos(angle), math.sin(angle)) * 88;
      final outer = Offset(math.cos(angle), math.sin(angle)) * 93;
      canvas.drawLine(inner, outer, tickPaint);
    }

    final emberArcStart = -math.pi / 2 + phase;
    final emberRect = Rect.fromCircle(center: Offset.zero, radius: 92);
    canvas.drawArc(
      emberRect,
      emberArcStart,
      1.15,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFFF97316),
    );
    final emberEnd =
        Offset(math.cos(emberArcStart + 1.15), math.sin(emberArcStart + 1.15)) *
        92;
    canvas
      ..drawCircle(
        emberEnd,
        8,
        Paint()..color = const Color(0xFFF97316).withValues(alpha: 0.18),
      )
      ..drawCircle(emberEnd, 3, Paint()..color = const Color(0xFFFFB07A));

    final cyanArcStart = math.pi / 2 - phase;
    final cyanRect = Rect.fromCircle(center: Offset.zero, radius: 80);
    canvas.drawArc(
      cyanRect,
      cyanArcStart,
      0.82,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF7DD3FC).withValues(alpha: 0.5),
    );
    final cyanEnd =
        Offset(math.cos(cyanArcStart + 0.82), math.sin(cyanArcStart + 0.82)) *
        80;
    canvas.drawCircle(
      cyanEnd,
      2.2,
      Paint()..color = const Color(0xFF7DD3FC).withValues(alpha: 0.75),
    );
  }

  void _paintShield(Canvas canvas, double t, double phase) {
    final shield = Path()
      ..moveTo(-58, -60)
      ..quadraticBezierTo(-58, -92, -26, -96)
      ..lineTo(26, -96)
      ..quadraticBezierTo(58, -92, 58, -60)
      ..lineTo(58, 4)
      ..cubicTo(58, 46, 26, 78, 0, 96)
      ..cubicTo(-26, 78, -58, 46, -58, 4)
      ..close();

    const bounds = Rect.fromLTWH(-62, -100, 124, 200);
    canvas
      ..drawPath(
        shield,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1C212C), Color(0xFF161A23), Color(0xFF1D1610)],
            stops: [0, 0.55, 1],
          ).createShader(bounds),
      )
      ..save()
      ..clipPath(shield);
    _paintBricks(canvas, t, phase);
    _paintShine(canvas, t);
    canvas
      ..restore()
      ..drawPath(
        shield,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0x99F97316), Color(0x26FFFFFF), Color(0x4D7DD3FC)],
            stops: [0, 0.5, 1],
          ).createShader(bounds),
      );
  }

  void _paintBricks(Canvas canvas, double t, double phase) {
    const brickWidth = 32.0;
    const brickHeight = 15.0;
    const gapX = 6.0;
    const gapY = 5.0;
    const pitchX = brickWidth + gapX;
    const pitchY = brickHeight + gapY;
    var row = 0;
    for (var y = -96.0; y < 100; y += pitchY) {
      final rowStart = row.isEven ? -74.0 : -55.0;
      var column = 0;
      for (var x = rowStart; x < 78; x += pitchX) {
        final wave = math
            .sin(phase - row * 0.85 - column * 0.3)
            .clamp(-1.0, 1.0);
        final intensity = math.pow((wave + 1) / 2, 1.7).toDouble();
        final brick = RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, brickWidth, brickHeight),
          const Radius.circular(5),
        );
        final fill = Color.lerp(
          const Color(0x1F7DD3FC),
          const Color(0xFFF97316),
          intensity,
        )!;
        canvas
          ..drawRRect(
            brick,
            Paint()..color = fill.withValues(alpha: 0.24 + 0.5 * intensity),
          )
          ..drawRRect(
            brick.deflate(0.6),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1
              ..color = Colors.white.withValues(alpha: 0.10),
          );
        column++;
      }
      row++;
    }
  }

  void _paintShine(Canvas canvas, double t) {
    final bandX = -110 + 220 * t;
    final band = Path()
      ..moveTo(bandX, -104)
      ..lineTo(bandX + 26, -104)
      ..lineTo(bandX - 6, 104)
      ..lineTo(bandX - 32, 104)
      ..close();
    canvas.drawPath(
      band,
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            Colors.white.withValues(alpha: 0.10),
            Colors.transparent,
          ],
        ).createShader(Rect.fromLTWH(bandX - 40, -104, 90, 208)),
    );
  }

  @override
  bool shouldRepaint(covariant _EmblemPainter oldDelegate) => false;
}

/// Four rounded pixels that pulse in sequence, like bricks lighting up.
class _BrickPulsePainter extends CustomPainter {
  _BrickPulsePainter({required this.animation}) : super(repaint: animation);

  final Animation<double> animation;

  @override
  void paint(Canvas canvas, Size size) {
    const count = 4;
    const gap = 8.0;
    final t = animation.value;
    final phase = t * 2 * math.pi;
    final brickWidth = (size.width - gap * (count - 1)) / count;
    const trackHeight = 8.0;
    final top = (size.height - trackHeight) / 2;

    for (var i = 0; i < count; i++) {
      final wave = (math.sin(phase - i * 0.8) + 1) / 2;
      final lifted = wave * 1.8;
      final left = i * (brickWidth + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top - lifted, brickWidth, trackHeight),
        const Radius.circular(3),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = Colors.white.withValues(alpha: 0.055),
      );
      final activeWidth = brickWidth * (0.35 + 0.65 * wave);
      final fillRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top - lifted, activeWidth, trackHeight),
        const Radius.circular(3),
      );
      final color = Color.lerp(
        const Color(0xFF7DD3FC),
        const Color(0xFFF97316),
        wave,
      )!;
      canvas
        ..drawRRect(
          fillRect,
          Paint()..color = color.withValues(alpha: 0.55 + 0.4 * wave),
        )
        ..drawRRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = Colors.white.withValues(alpha: 0.12),
        );
    }
  }

  @override
  bool shouldRepaint(covariant _BrickPulsePainter oldDelegate) => false;
}
