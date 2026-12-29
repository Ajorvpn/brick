// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../brick_colors.dart';
import '../brick_icons.dart';
import '../brick_tokens.dart';
import '../brick_typography.dart';

/// Lifts a state accent toward the primary ink on dark surfaces so small
/// accent text keeps its contrast; light mode uses the accent as-is.
Color brickAccentInk(BrickSemanticColors colors, Color accent, bool isDark) =>
    isDark ? Color.lerp(accent, colors.textPrimary, 0.45)! : accent;

/// Gradient surface shared by the app's bottom sheets and modal cards: a
/// rounded surface with a state-tinted glow at the top, hairline border and
/// soft drop shadow.
class BrickSheetSurface extends StatelessWidget {
  const BrickSheetSurface({
    super.key,
    required this.child,
    required this.accent,
    this.borderRadius = const BorderRadius.vertical(top: Radius.circular(30)),
    this.boxShadow = const <BoxShadow>[],
    this.padding = EdgeInsets.zero,
  });

  /// Surface content.
  final Widget child;

  /// State accent driving the top glow.
  final Color accent;

  /// Corner radius of the surface.
  final BorderRadius borderRadius;

  /// Elevation shadow (see [sheetShadow] and [dialogShadow]).
  final List<BoxShadow> boxShadow;

  /// Padding around [child] inside the clipped surface.
  final EdgeInsetsGeometry padding;

  /// Shadow for a bottom-anchored sheet.
  static List<BoxShadow> sheetShadow({required bool isDark}) => <BoxShadow>[
    BoxShadow(
      color: isDark
          ? Colors.black.withValues(alpha: 0.55)
          : const Color(0xFF0F172A).withValues(alpha: 0.16),
      blurRadius: isDark ? 48 : 44,
      offset: const Offset(0, -18),
    ),
  ];

  /// Shadow for a centred modal card.
  static List<BoxShadow> dialogShadow({required bool isDark}) => <BoxShadow>[
    BoxShadow(
      color: isDark
          ? Colors.black.withValues(alpha: 0.55)
          : const Color(0xFF0F172A).withValues(alpha: 0.22),
      blurRadius: 60,
      offset: const Offset(0, 30),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motion = reduceMotion ? Duration.zero : BrickMotion.accent;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.07)
              : colors.glassBorder,
        ),
        boxShadow: boxShadow,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const <double>[0, 0.52, 1],
                    colors: isDark
                        ? const <Color>[
                            Color(0xFF23232B),
                            Color(0xFF1B1B21),
                            Color(0xFF16161A),
                          ]
                        : const <Color>[
                            Color(0xFFFFFFFF),
                            Color(0xFFFBFBFD),
                            Color(0xFFF5F6F8),
                          ],
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedContainer(
                  duration: motion,
                  curve: BrickMotion.curveStandard,
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.topCenter,
                      radius: 1.2,
                      stops: const <double>[0, 0.72],
                      colors: <Color>[
                        accent.withValues(alpha: isDark ? 0.13 : 0.09),
                        accent.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(padding: padding, child: child),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet shell matching the preview theme: rounded top, gradient
/// surface with a state-tinted glow, handle, scrollable content and a
/// readable-width cap.
class BrickSheetShell extends StatelessWidget {
  const BrickSheetShell({
    super.key,
    required this.child,
    required this.accent,
    this.alignKey,
    this.contentPadding = const EdgeInsets.fromLTRB(16, 8, 16, 8),
  });

  /// Sheet content below the handle.
  final Widget child;

  /// State accent driving the glow.
  final Color accent;

  /// Key placed on the bottom-aligned [Align] that positions the sheet.
  final Key? alignKey;

  /// Padding around the scrollable content.
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    // The modal route strips the top padding from the ambient MediaQuery, so
    // read the status-bar inset from the view: a full-height sheet (long copy
    // or the keyboard open) must stop below the status bar.
    final statusBarInset = MediaQueryData.fromView(View.of(context))
        .padding
        .top;
    const radius = BorderRadius.vertical(top: Radius.circular(30));

    return Align(
      key: alignKey,
      alignment: Alignment.bottomCenter,
      heightFactor: 1,
      child: Padding(
        padding: EdgeInsets.only(top: statusBarInset, bottom: keyboardInset),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: BrickSpacing.maxReadableWidth,
          ),
          child: BrickSheetSurface(
            accent: accent,
            borderRadius: radius,
            boxShadow: BrickSheetSurface.sheetShadow(isDark: isDark),
            child: Material(
              type: MaterialType.transparency,
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: contentPadding,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.16)
                                : const Color(0xFF0F172A)
                                      .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(
                              BrickRadius.pill,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      child,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// State-tinted status badge (ACTIVE / LAN / OFF / ...) used on the Proxy
/// Sharing card and the Settings header.
class BrickSheetBadge extends StatelessWidget {
  const BrickSheetBadge({
    super.key,
    required this.label,
    required this.accent,
    required this.accentFg,
    this.minHeight = 20,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    this.fontSize = 9,
    this.letterSpacing = 0.4,
  });

  /// Badge label.
  final String label;

  /// State accent.
  final Color accent;

  /// Contrast-safe accent ink.
  final Color accentFg;

  /// Minimum pill height.
  final double minHeight;

  /// Horizontal and vertical padding.
  final EdgeInsetsGeometry padding;

  /// Mono label size.
  final double fontSize;

  /// Mono label tracking.
  final double letterSpacing;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      padding: padding,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.34 : 0.28),
        ),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          style: BrickTypography.monoLog(color: accentFg).copyWith(
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            letterSpacing: letterSpacing,
            height: 1.25,
          ),
        ),
      ),
    );
  }
}

/// Sheet switch: the app's Material switch re-tinted with the state accent
/// and a soft halo while it is on. Disabled switches dim.
class BrickSheetSwitch extends StatelessWidget {
  const BrickSheetSwitch({
    super.key,
    required this.value,
    required this.accent,
    required this.onChanged,
  });

  /// Whether the switch is on.
  final bool value;

  /// State accent for the on-state track and halo.
  final Color accent;

  /// Toggle callback; `null` disables and dims the switch.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final enabled = onChanged != null;
    final halo = value && enabled;

    return AnimatedOpacity(
      duration: reduceMotion ? Duration.zero : BrickMotion.standard,
      curve: BrickMotion.curveStandard,
      opacity: enabled ? 1 : 0.4,
      child: AnimatedContainer(
        duration: reduceMotion ? Duration.zero : BrickMotion.standard,
        curve: BrickMotion.curveStandard,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(BrickRadius.pill),
          boxShadow: <BoxShadow>[
            if (halo)
              BoxShadow(color: accent.withValues(alpha: 0.16), spreadRadius: 4),
          ],
        ),
        child: Switch(
          value: value,
          onChanged: onChanged,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          thumbColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? Colors.white
                : colors.textMuted,
          ),
          trackColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? accent
                : colors.controlSurface,
          ),
          trackOutlineColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? Colors.transparent
                : colors.glassBorder,
          ),
        ),
      ),
    );
  }
}

/// 48dp touch target with a compact 36dp circular close affordance.
class BrickSheetCloseButton extends StatelessWidget {
  const BrickSheetCloseButton({
    super.key,
    required this.tooltip,
    this.onTap,
    this.icon = BrickIcons.close,
  });

  /// Accessibility tooltip and long-press hint.
  final String tooltip;

  /// Overrides the default pop-navigation tap.
  final VoidCallback? onTap;

  /// Glyph shown inside the circle.
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap ?? () => Navigator.of(context).pop(),
        radius: 24,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: colors.controlSurface,
                shape: BoxShape.circle,
                border: Border.all(color: colors.glassBorder),
              ),
              child: Center(
                child: Icon(icon, size: 17, color: colors.textMuted),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
