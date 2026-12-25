// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

/// Raw color palette constants for the Brick VPN design system
/// ("Midnight Ember" — preview theme).
abstract final class BrickPalette {
  // Dark mode constants.
  static const Color darkBackground = Color(0xFF16161A);
  static const Color darkScreenTop = Color(0xFF212128);
  static const Color darkScreenMid = Color(0xFF1B1B21);
  static const Color darkScreenBottom = Color(0xFF18181D);
  static const Color darkSurface = Color(0xFF282830);
  static const Color darkSurfaceElevated = Color(0xFF2B2B33);
  static const Color darkControlSurface = Color(0xFF2F2F38);
  static const Color darkDock = Color(0xFF27272F);
  static const Color darkDockTrack = Color(0xFF32323C);
  static const Color darkDockActive = Color(0xFFF4F4F4);
  static const Color darkDockActiveInk = Color(0xFF101014);
  static const Color darkGlassBorder = Color(0x0FFFFFFF);
  static const Color darkBorderStrong = Color(0x26FFFFFF);
  static const Color darkRing = Color(0x14FFFFFF);
  static const Color darkTextPrimary = Color(0xFFF5F5F7);
  static const Color darkTextSecondary = Color(0xFFC4C4CC);
  static const Color darkTextMuted = Color(0xFF9A9AA3);
  static const Color darkBrandBrick = Color(0xFFF97316);
  static const Color darkBrandBrickSoft = Color(0x24F97316);
  static const Color darkStateDisconnected = Color(0xFFF97316);
  static const Color darkStateConnecting = Color(0xFFF59E0B);
  static const Color darkStateConnected = Color(0xFF10B981);
  static const Color darkStateConnectedGlow = Color(0x3310B981);
  static const Color darkStateReconnecting = Color(0xFFF59E0B);
  static const Color darkStateDisconnecting = Color(0xFF94A3B8);
  static const Color darkStateError = Color(0xFFEF4444);
  static const Color darkKillSwitchActive = Color(0xFFEF4444);
  static const Color darkTintedShadow = Color(0x99000000);
  static const Color darkOnAccent = Color(0xFF120B05);

  // Light mode constants.
  static const Color lightBackground = Color(0xFFF4F5F7);
  static const Color lightScreenTop = Color(0xFFFBFBFD);
  static const Color lightScreenMid = Color(0xFFF1F2F5);
  static const Color lightScreenBottom = Color(0xFFEBEDF1);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceElevated = Color(0xFFF1F2F5);
  static const Color lightControlSurface = Color(0xFFECEDF2);
  static const Color lightDock = Color(0xFFFFFFFF);
  static const Color lightDockTrack = Color(0xFFE7E8EE);
  static const Color lightDockActive = Color(0xFF101014);
  static const Color lightDockActiveInk = Color(0xFFFFFFFF);
  static const Color lightGlassBorder = Color(0x140F172A);
  static const Color lightBorderStrong = Color(0x290F172A);
  static const Color lightRing = Color(0x1A0F172A);
  static const Color lightTextPrimary = Color(0xFF101014);
  static const Color lightTextSecondary = Color(0xFF3C3C44);
  static const Color lightTextMuted = Color(0xFF5B5B64);
  static const Color lightBrandBrick = Color(0xFFC2410C);
  static const Color lightBrandBrickSoft = Color(0x1FC2410C);
  static const Color lightStateDisconnected = Color(0xFFB45309);
  static const Color lightStateConnecting = Color(0xFFB45309);
  static const Color lightStateConnected = Color(0xFF047857);
  static const Color lightStateConnectedGlow = Color(0x2E047857);
  static const Color lightStateReconnecting = Color(0xFFB45309);
  static const Color lightStateDisconnecting = Color(0xFF5B5B64);
  static const Color lightStateError = Color(0xFFDC2626);
  static const Color lightKillSwitchActive = Color(0xFFDC2626);
  static const Color lightTintedShadow = Color(0x1F0F172A);
  static const Color lightOnAccent = Color(0xFFFFFFFF);
}

/// Visual connection states shared by the theme layer and its widgets.
///
/// Deliberately defined here (not imported from `core_domain`) so
/// `packages/ui_theme` stays pure Flutter/Material UI.
enum BrickOrbState {
  /// Tunnel is down and idle.
  disconnected,

  /// Tunnel is being established.
  connecting,

  /// Tunnel is up and carrying traffic.
  connected,

  /// Tunnel dropped and auto-reconnect is retrying.
  reconnecting,

  /// Tunnel is being torn down.
  disconnecting,

  /// The engine reported an error.
  error,

  /// Kill switch is blocking traffic after an unexpected drop.
  killSwitch,
}

/// Per-state visual tokens: glow, tint gradient, ink text and chip colors.
@immutable
class BrickStateVisual {
  const BrickStateVisual({
    required this.accent,
    required this.glow,
    required this.tintStart,
    required this.tintMid,
    required this.tintEnd,
    required this.ink,
    required this.inkSoft,
    required this.chipBg,
  });

  /// Dominant accent for icons, dots and status text.
  final Color accent;

  /// Glow color painted behind the dial and page header.
  final Color glow;

  /// Start color of the active card gradient.
  final Color tintStart;

  /// Middle color of the active card gradient.
  final Color tintMid;

  /// End color of the active card gradient.
  final Color tintEnd;

  /// Primary text/icon color on top of the tint gradient.
  final Color ink;

  /// Secondary text color on top of the tint gradient.
  final Color inkSoft;

  /// Background color for chips on top of the tint gradient.
  final Color chipBg;

  /// Three-stop active card gradient.
  LinearGradient get gradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[tintStart, tintMid, tintEnd],
  );

  /// Idle / disconnected: ember orange.
  static const BrickStateVisual idle = BrickStateVisual(
    accent: Color(0xFFF97316),
    glow: Color(0xFFFF8F56),
    tintStart: Color(0xFFFFB07A),
    tintMid: Color(0xFFFF8F56),
    tintEnd: Color(0xFFF0763D),
    ink: Color(0xFF1A0E06),
    inkSoft: Color(0xB31A0E06),
    chipBg: Color(0x261A0E06),
  );

  /// Connecting / reconnecting: amber.
  static const BrickStateVisual connecting = BrickStateVisual(
    accent: Color(0xFFF59E0B),
    glow: Color(0xFFF59E0B),
    tintStart: Color(0xFFFCD34D),
    tintMid: Color(0xFFF5A623),
    tintEnd: Color(0xFFD97706),
    ink: Color(0xFF1D1304),
    inkSoft: Color(0xB31D1304),
    chipBg: Color(0x261D1304),
  );

  /// Connected: emerald.
  static const BrickStateVisual connected = BrickStateVisual(
    accent: Color(0xFF10B981),
    glow: Color(0xFF10B981),
    tintStart: Color(0xFF6EE7B7),
    tintMid: Color(0xFF34D399),
    tintEnd: Color(0xFF10B981),
    ink: Color(0xFF04150D),
    inkSoft: Color(0xB304150D),
    chipBg: Color(0x2404150D),
  );

  /// Disconnecting: slate.
  static const BrickStateVisual neutral = BrickStateVisual(
    accent: Color(0xFF94A3B8),
    glow: Color(0xFF94A3B8),
    tintStart: Color(0xFFCBD5E1),
    tintMid: Color(0xFFA9B6C7),
    tintEnd: Color(0xFF94A3B8),
    ink: Color(0xFF0F172A),
    inkSoft: Color(0xB30F172A),
    chipBg: Color(0x260F172A),
  );

  /// Error and kill-switch: red.
  static const BrickStateVisual danger = BrickStateVisual(
    accent: Color(0xFFEF4444),
    glow: Color(0xFFEF4444),
    tintStart: Color(0xFFFCA5A5),
    tintMid: Color(0xFFF87171),
    tintEnd: Color(0xFFEF4444),
    ink: Color(0xFF2A0707),
    inkSoft: Color(0xB32A0707),
    chipBg: Color(0x262A0707),
  );
}

/// Maps every [BrickOrbState] to its visual token set.
extension BrickOrbStateVisual on BrickOrbState {
  /// Per-state visual tokens.
  BrickStateVisual get visual => switch (this) {
    BrickOrbState.disconnected => BrickStateVisual.idle,
    BrickOrbState.connecting => BrickStateVisual.connecting,
    BrickOrbState.connected => BrickStateVisual.connected,
    BrickOrbState.reconnecting => BrickStateVisual.connecting,
    BrickOrbState.disconnecting => BrickStateVisual.neutral,
    BrickOrbState.error => BrickStateVisual.danger,
    BrickOrbState.killSwitch => BrickStateVisual.danger,
  };
}

/// Semantic color tokens implementing [ThemeExtension] for dynamic theme switching.
@immutable
class BrickSemanticColors extends ThemeExtension<BrickSemanticColors> {
  const BrickSemanticColors({
    required this.background,
    required this.screenTop,
    required this.screenMid,
    required this.screenBottom,
    required this.surface,
    required this.surfaceElevated,
    required this.controlSurface,
    required this.dock,
    required this.dockTrack,
    required this.dockActive,
    required this.dockActiveInk,
    required this.glassBorder,
    required this.borderStrong,
    required this.ring,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.brandBrick,
    required this.brandBrickSoft,
    required this.stateDisconnected,
    required this.stateConnecting,
    required this.stateConnected,
    required this.stateConnectedGlow,
    required this.stateReconnecting,
    required this.stateDisconnecting,
    required this.stateError,
    required this.killSwitchActive,
    required this.tintedShadow,
    required this.onAccent,
  });

  final Color background;
  final Color screenTop;
  final Color screenMid;
  final Color screenBottom;
  final Color surface;
  final Color surfaceElevated;
  final Color controlSurface;
  final Color dock;
  final Color dockTrack;
  final Color dockActive;
  final Color dockActiveInk;
  final Color glassBorder;
  final Color borderStrong;
  final Color ring;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color brandBrick;
  final Color brandBrickSoft;
  final Color stateDisconnected;
  final Color stateConnecting;
  final Color stateConnected;
  final Color stateConnectedGlow;
  final Color stateReconnecting;
  final Color stateDisconnecting;
  final Color stateError;
  final Color killSwitchActive;
  final Color tintedShadow;
  final Color onAccent;

  /// Dark mode palette ("Midnight Ember").
  static const BrickSemanticColors dark = BrickSemanticColors(
    background: BrickPalette.darkBackground,
    screenTop: BrickPalette.darkScreenTop,
    screenMid: BrickPalette.darkScreenMid,
    screenBottom: BrickPalette.darkScreenBottom,
    surface: BrickPalette.darkSurface,
    surfaceElevated: BrickPalette.darkSurfaceElevated,
    controlSurface: BrickPalette.darkControlSurface,
    dock: BrickPalette.darkDock,
    dockTrack: BrickPalette.darkDockTrack,
    dockActive: BrickPalette.darkDockActive,
    dockActiveInk: BrickPalette.darkDockActiveInk,
    glassBorder: BrickPalette.darkGlassBorder,
    borderStrong: BrickPalette.darkBorderStrong,
    ring: BrickPalette.darkRing,
    textPrimary: BrickPalette.darkTextPrimary,
    textSecondary: BrickPalette.darkTextSecondary,
    textMuted: BrickPalette.darkTextMuted,
    brandBrick: BrickPalette.darkBrandBrick,
    brandBrickSoft: BrickPalette.darkBrandBrickSoft,
    stateDisconnected: BrickPalette.darkStateDisconnected,
    stateConnecting: BrickPalette.darkStateConnecting,
    stateConnected: BrickPalette.darkStateConnected,
    stateConnectedGlow: BrickPalette.darkStateConnectedGlow,
    stateReconnecting: BrickPalette.darkStateReconnecting,
    stateDisconnecting: BrickPalette.darkStateDisconnecting,
    stateError: BrickPalette.darkStateError,
    killSwitchActive: BrickPalette.darkKillSwitchActive,
    tintedShadow: BrickPalette.darkTintedShadow,
    onAccent: BrickPalette.darkOnAccent,
  );

  /// Light mode palette ("Daylight Ember").
  static const BrickSemanticColors light = BrickSemanticColors(
    background: BrickPalette.lightBackground,
    screenTop: BrickPalette.lightScreenTop,
    screenMid: BrickPalette.lightScreenMid,
    screenBottom: BrickPalette.lightScreenBottom,
    surface: BrickPalette.lightSurface,
    surfaceElevated: BrickPalette.lightSurfaceElevated,
    controlSurface: BrickPalette.lightControlSurface,
    dock: BrickPalette.lightDock,
    dockTrack: BrickPalette.lightDockTrack,
    dockActive: BrickPalette.lightDockActive,
    dockActiveInk: BrickPalette.lightDockActiveInk,
    glassBorder: BrickPalette.lightGlassBorder,
    borderStrong: BrickPalette.lightBorderStrong,
    ring: BrickPalette.lightRing,
    textPrimary: BrickPalette.lightTextPrimary,
    textSecondary: BrickPalette.lightTextSecondary,
    textMuted: BrickPalette.lightTextMuted,
    brandBrick: BrickPalette.lightBrandBrick,
    brandBrickSoft: BrickPalette.lightBrandBrickSoft,
    stateDisconnected: BrickPalette.lightStateDisconnected,
    stateConnecting: BrickPalette.lightStateConnecting,
    stateConnected: BrickPalette.lightStateConnected,
    stateConnectedGlow: BrickPalette.lightStateConnectedGlow,
    stateReconnecting: BrickPalette.lightStateReconnecting,
    stateDisconnecting: BrickPalette.lightStateDisconnecting,
    stateError: BrickPalette.lightStateError,
    killSwitchActive: BrickPalette.lightKillSwitchActive,
    tintedShadow: BrickPalette.lightTintedShadow,
    onAccent: BrickPalette.lightOnAccent,
  );

  @override
  BrickSemanticColors copyWith({
    Color? background,
    Color? screenTop,
    Color? screenMid,
    Color? screenBottom,
    Color? surface,
    Color? surfaceElevated,
    Color? controlSurface,
    Color? dock,
    Color? dockTrack,
    Color? dockActive,
    Color? dockActiveInk,
    Color? glassBorder,
    Color? borderStrong,
    Color? ring,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? brandBrick,
    Color? brandBrickSoft,
    Color? stateDisconnected,
    Color? stateConnecting,
    Color? stateConnected,
    Color? stateConnectedGlow,
    Color? stateReconnecting,
    Color? stateDisconnecting,
    Color? stateError,
    Color? killSwitchActive,
    Color? tintedShadow,
    Color? onAccent,
  }) {
    return BrickSemanticColors(
      background: background ?? this.background,
      screenTop: screenTop ?? this.screenTop,
      screenMid: screenMid ?? this.screenMid,
      screenBottom: screenBottom ?? this.screenBottom,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      controlSurface: controlSurface ?? this.controlSurface,
      dock: dock ?? this.dock,
      dockTrack: dockTrack ?? this.dockTrack,
      dockActive: dockActive ?? this.dockActive,
      dockActiveInk: dockActiveInk ?? this.dockActiveInk,
      glassBorder: glassBorder ?? this.glassBorder,
      borderStrong: borderStrong ?? this.borderStrong,
      ring: ring ?? this.ring,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      brandBrick: brandBrick ?? this.brandBrick,
      brandBrickSoft: brandBrickSoft ?? this.brandBrickSoft,
      stateDisconnected: stateDisconnected ?? this.stateDisconnected,
      stateConnecting: stateConnecting ?? this.stateConnecting,
      stateConnected: stateConnected ?? this.stateConnected,
      stateConnectedGlow: stateConnectedGlow ?? this.stateConnectedGlow,
      stateReconnecting: stateReconnecting ?? this.stateReconnecting,
      stateDisconnecting: stateDisconnecting ?? this.stateDisconnecting,
      stateError: stateError ?? this.stateError,
      killSwitchActive: killSwitchActive ?? this.killSwitchActive,
      tintedShadow: tintedShadow ?? this.tintedShadow,
      onAccent: onAccent ?? this.onAccent,
    );
  }

  @override
  BrickSemanticColors lerp(
    ThemeExtension<BrickSemanticColors>? other,
    double t,
  ) {
    if (other is! BrickSemanticColors) return this;
    return BrickSemanticColors(
      background: Color.lerp(background, other.background, t)!,
      screenTop: Color.lerp(screenTop, other.screenTop, t)!,
      screenMid: Color.lerp(screenMid, other.screenMid, t)!,
      screenBottom: Color.lerp(screenBottom, other.screenBottom, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      controlSurface: Color.lerp(controlSurface, other.controlSurface, t)!,
      dock: Color.lerp(dock, other.dock, t)!,
      dockTrack: Color.lerp(dockTrack, other.dockTrack, t)!,
      dockActive: Color.lerp(dockActive, other.dockActive, t)!,
      dockActiveInk: Color.lerp(dockActiveInk, other.dockActiveInk, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      ring: Color.lerp(ring, other.ring, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      brandBrick: Color.lerp(brandBrick, other.brandBrick, t)!,
      brandBrickSoft: Color.lerp(brandBrickSoft, other.brandBrickSoft, t)!,
      stateDisconnected: Color.lerp(
        stateDisconnected,
        other.stateDisconnected,
        t,
      )!,
      stateConnecting: Color.lerp(stateConnecting, other.stateConnecting, t)!,
      stateConnected: Color.lerp(stateConnected, other.stateConnected, t)!,
      stateConnectedGlow: Color.lerp(
        stateConnectedGlow,
        other.stateConnectedGlow,
        t,
      )!,
      stateReconnecting: Color.lerp(
        stateReconnecting,
        other.stateReconnecting,
        t,
      )!,
      stateDisconnecting: Color.lerp(
        stateDisconnecting,
        other.stateDisconnecting,
        t,
      )!,
      stateError: Color.lerp(stateError, other.stateError, t)!,
      killSwitchActive: Color.lerp(
        killSwitchActive,
        other.killSwitchActive,
        t,
      )!,
      tintedShadow: Color.lerp(tintedShadow, other.tintedShadow, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
    );
  }
}

/// Convenience extension for fast access to [BrickSemanticColors].
extension BrickThemeContext on BuildContext {
  BrickSemanticColors get brickColors =>
      Theme.of(this).extension<BrickSemanticColors>() ??
      BrickSemanticColors.dark;
}
