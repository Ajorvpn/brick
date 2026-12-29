// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_tokens.dart';
import '../brick_typography.dart';

/// Refined micro-section header for country lists, settings groups, and telemetry bands.
class BrickSectionHeader extends StatelessWidget {
  const BrickSectionHeader({
    super.key,
    required this.title,
    this.icon,
    this.countLabel,
    this.trailing,
    this.iconColor,
    this.mono = false,
  });

  final String title;
  final IconData? icon;
  final String? countLabel;
  final Widget? trailing;

  /// Overrides the icon tint (defaults to the muted text color).
  final Color? iconColor;

  /// Preview-theme caption: small monospace uppercase label with a hairline
  /// rule filling the rest of the row. Persian titles keep the UI face.
  final bool mono;

  static final RegExp _persianScript = RegExp(r'[\u0600-\u06FF]');

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isPersian = _persianScript.hasMatch(title);
    final caption = isPersian ? title : title.toUpperCase();

    final captionStyle = mono
        ? (isPersian
              ? BrickTypography.uiStyle(
                  fontSize: 11.0,
                  fontWeight: FontWeight.w700,
                  color: colors.textMuted,
                  height: 1.4,
                )
              : BrickTypography.monoCaption(color: colors.textMuted).copyWith(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  height: 1.4,
                ))
        : BrickTypography.uiStyle(
            fontSize: BrickTypography.sizeLabel,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.8,
            color: colors.textMuted,
          );

    final captionText = Text(
      caption,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: captionStyle,
    );

    Widget titleGroup;
    if (mono) {
      titleGroup = LayoutBuilder(
        builder: (context, constraints) {
          const gap = 10.0;
          final painter = TextPainter(
            text: TextSpan(text: caption, style: captionStyle),
            maxLines: 1,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          final maxCaption = math.max(0.0, constraints.maxWidth - gap);
          final width = math.min(painter.width + 0.5, maxCaption);
          return Row(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width),
                child: captionText,
              ),
              const SizedBox(width: gap),
              Expanded(child: Container(height: 1, color: colors.glassBorder)),
            ],
          );
        },
      );
    } else {
      titleGroup = Row(
        children: [
          Flexible(child: captionText),
          if (countLabel != null) ...[
            const SizedBox(width: BrickSpacing.xs),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 6.0,
                vertical: 2.0,
              ),
              decoration: BoxDecoration(
                color: colors.surfaceElevated,
                borderRadius: BorderRadius.circular(BrickRadius.xs),
                border: Border.all(color: colors.glassBorder, width: 1.0),
              ),
              child: Text(
                countLabel!,
                style: BrickTypography.monoLog(color: colors.textMuted)
                    .copyWith(fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ],
      );
    }

    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 14.0, color: iconColor ?? colors.textMuted),
          const SizedBox(width: BrickSpacing.xs),
        ],
        // The title group expands and the caption may ellipsize: at 1.5x / 2.0x
        // system font sizes a fixed-width text child overflowed this row.
        // `trailing` still pins to the end edge.
        Expanded(child: titleGroup),
        if (trailing != null) trailing!,
      ],
    );
  }
}
