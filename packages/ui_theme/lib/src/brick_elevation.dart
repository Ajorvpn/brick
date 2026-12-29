// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/painting.dart';

import 'brick_colors.dart';

/// Card elevation for the preview theme.
///
/// An active card wears a soft state-tinted glow (the same treatment the
/// selected location card already used) and a neutral card gets a very light,
/// diffuse shadow. The heavy dark [BrickSemanticColors.tintedShadow] halo is
/// intentionally avoided on carousel cards so adjacent cards do not darken the
/// gap between them.
List<BoxShadow> brickCardShadow({
  required BrickSemanticColors colors,
  required Color accent,
  required bool active,
  required bool isDark,
}) {
  if (active) {
    return <BoxShadow>[
      BoxShadow(
        color: accent.withValues(alpha: isDark ? 0.18 : 0.14),
        blurRadius: 22,
        offset: const Offset(0, 8),
      ),
    ];
  }
  return <BoxShadow>[
    BoxShadow(
      color: isDark
          ? const Color(0xFF000000).withValues(alpha: 0.20)
          : colors.tintedShadow.withValues(alpha: 0.10),
      blurRadius: 22,
      offset: const Offset(0, 8),
    ),
  ];
}
