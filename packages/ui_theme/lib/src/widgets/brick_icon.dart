// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

/// Bundled Lucide glyph assets (ISC license, see
/// `apps/mobile/assets/icons/LICENSE-Lucide.txt`).
///
/// Each glyph is a white transparent PNG rendered from the official Lucide
/// SVG at 144px and tinted at paint time by [BrickIcon].
abstract final class BrickGlyphs {
  static const String battery = 'assets/icons/ic_battery.png';
  static const String check = 'assets/icons/ic_check.png';
  static const String chevronRight = 'assets/icons/ic_chevron_right.png';
  static const String cloudOff = 'assets/icons/ic_cloud_off.png';
  static const String globe = 'assets/icons/ic_globe.png';
  static const String house = 'assets/icons/ic_house.png';
  static const String info = 'assets/icons/ic_info.png';
  static const String power = 'assets/icons/ic_power.png';
  static const String refresh = 'assets/icons/ic_refresh_cw.png';
  static const String rss = 'assets/icons/ic_rss.png';
  static const String search = 'assets/icons/ic_search.png';
  static const String server = 'assets/icons/ic_server.png';
  static const String settings = 'assets/icons/ic_settings.png';
  static const String signal = 'assets/icons/ic_signal.png';
  static const String trash = 'assets/icons/ic_trash_2.png';
  static const String wifi = 'assets/icons/ic_wifi.png';
  static const String x = 'assets/icons/ic_x.png';
  static const String zap = 'assets/icons/ic_zap.png';
}

/// A tinted Lucide glyph rendered from the bundled asset set.
class BrickIcon extends StatelessWidget {
  /// Creates an icon from a [BrickGlyphs] asset path.
  const BrickIcon(
    this.glyph, {
    super.key,
    this.size = 24.0,
    this.color,
    this.semanticLabel,
  });

  /// Asset path from [BrickGlyphs].
  final String glyph;

  /// Square size in logical pixels.
  final double size;

  /// Glyph tint; defaults to the current primary text color.
  final Color? color;

  /// Optional accessibility label. When null the glyph is excluded from
  /// semantics (the surrounding control owns the label).
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final tint =
        color ??
        IconTheme.of(context).color ??
        Theme.of(context).colorScheme.onSurface;
    final image = Image.asset(
      glyph,
      width: size,
      height: size,
      color: tint,
      colorBlendMode: BlendMode.srcIn,
      filterQuality: FilterQuality.medium,
      semanticLabel: semanticLabel,
      excludeFromSemantics: semanticLabel == null,
      isAntiAlias: true,
      errorBuilder: (context, error, stackTrace) =>
          SizedBox.square(dimension: size),
    );
    return SizedBox(width: size, height: size, child: image);
  }
}

/// Flips a directional glyph horizontally in right-to-left layouts.
class BrickDirectionalIcon extends StatelessWidget {
  /// Creates a direction-aware icon.
  const BrickDirectionalIcon(
    this.glyph, {
    super.key,
    this.size = 24.0,
    this.color,
  });

  /// Asset path from [BrickGlyphs].
  final String glyph;

  /// Square size in logical pixels.
  final double size;

  /// Glyph tint.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final icon = BrickIcon(glyph, size: size, color: color);
    if (Directionality.of(context) == TextDirection.ltr) return icon;
    return Transform.flip(flipX: true, child: icon);
  }
}
