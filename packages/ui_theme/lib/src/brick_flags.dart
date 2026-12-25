// SPDX-License-Identifier: GPL-3.0-or-later

/// Bundled flag artwork helpers.
///
/// Flags live in `apps/mobile/assets/flags/<iso2>.png` (lowercase ISO 3166-1
/// alpha-2 codes). Locations outside the bundled set, and the `ZZ` unknown
/// bucket, fall back to a globe glyph in the widgets.
abstract final class BrickFlags {
  /// Asset directory that holds the bundled flag PNGs.
  static const String assetDirectory = 'assets/flags';

  /// Returns the normalized uppercase ISO-2 [code], or `null` when the code
  /// has no bundled flag (`ZZ`, empty, or malformed).
  static String? normalize(String code) {
    final upper = code.trim().toUpperCase();
    if (upper.length != 2 || upper == 'ZZ') return null;
    final first = upper.codeUnitAt(0);
    final second = upper.codeUnitAt(1);
    if (first < 65 || first > 90 || second < 65 || second > 90) return null;
    return upper;
  }

  /// Returns the bundled asset path for [code], or `null` when no flag exists.
  static String? assetFor(String code) {
    final normalized = normalize(code);
    if (normalized == null) return null;
    return '$assetDirectory/${normalized.toLowerCase()}.png';
  }
}
