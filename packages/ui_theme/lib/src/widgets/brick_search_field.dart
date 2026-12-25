// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_tokens.dart';
import '../brick_typography.dart';
import 'brick_icon.dart';

/// Pill-shaped search field used at the top of the Servers screen.
class BrickSearchField extends StatelessWidget {
  /// Creates a search field.
  const BrickSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.onClear,
    this.clearKey,
    this.clearTooltip,
    this.fieldKey,
  });

  /// Text controller owned by the caller.
  final TextEditingController controller;

  /// Localized hint text.
  final String hintText;

  /// Change callback.
  final ValueChanged<String> onChanged;

  /// Clear callback; when null the clear button is hidden.
  final VoidCallback? onClear;

  /// Optional key for the clear button.
  final Key? clearKey;

  /// Optional tooltip for the clear button.
  final String? clearTooltip;

  /// Optional key for the [TextField].
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final radius = BorderRadius.circular(BrickRadius.searchPill);

    return Container(
      constraints: const BoxConstraints(minHeight: 50),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: radius,
        border: Border.all(color: colors.glassBorder),
        boxShadow: [
          BoxShadow(
            color: colors.tintedShadow,
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: TextField(
        key: fieldKey,
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        style: BrickTypography.uiStyle(
          fontSize: BrickTypography.sizeBody,
          fontWeight: FontWeight.w400,
          color: colors.textPrimary,
        ),
        cursorColor: colors.brandBrick,
        decoration: InputDecoration(
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          hintText: hintText,
          hintStyle: BrickTypography.uiStyle(
            fontSize: BrickTypography.sizeBody,
            fontWeight: FontWeight.w400,
            color: colors.textMuted,
          ),
          prefixIcon: Padding(
            padding: const EdgeInsetsDirectional.only(start: 16, end: 10),
            child: BrickIcon(
              BrickGlyphs.search,
              size: 20,
              color: colors.textMuted,
            ),
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 46,
            minHeight: 46,
          ),
          suffixIcon: onClear == null
              ? null
              : IconButton(
                  key: clearKey,
                  icon: BrickIcon(
                    BrickGlyphs.x,
                    size: 18,
                    color: colors.textMuted,
                  ),
                  tooltip: clearTooltip,
                  constraints: const BoxConstraints(
                    minWidth: BrickSpacing.minTouchTarget,
                    minHeight: BrickSpacing.minTouchTarget,
                  ),
                  onPressed: onClear,
                ),
        ),
      ),
    );
  }
}
