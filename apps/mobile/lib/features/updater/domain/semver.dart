// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:meta/meta.dart' show immutable;
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

/// Why a version string was rejected by [Semver.parse].
enum SemverParseErrorReason {
  /// The input was empty.
  empty,

  /// The input exceeded the defensive length cap.
  tooLong,

  /// The input did not match `X.Y.Z` with decimal components.
  invalidFormat,

  /// A numeric component did not fit in a Dart integer.
  componentOutOfRange,
}

/// Typed failure returned when a semantic version cannot be parsed.
@immutable
final class SemverParseError {
  /// Creates a parse error with [reason].
  const SemverParseError(this.reason);

  /// Machine-readable failure reason.
  final SemverParseErrorReason reason;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SemverParseError &&
          other.runtimeType == runtimeType &&
          other.reason == reason;

  @override
  int get hashCode => Object.hash(runtimeType, reason);

  @override
  String toString() => 'SemverParseError(${reason.name})';
}

/// A strict three-component semantic version (`X.Y.Z`).
@immutable
final class Semver implements Comparable<Semver> {
  /// Creates a semantic version from its numeric components.
  const Semver(this.major, this.minor, this.patch);

  /// Major version component.
  final int major;

  /// Minor version component.
  final int minor;

  /// Patch version component.
  final int patch;

  /// Parses [raw] strictly as `X.Y.Z`.
  ///
  /// Leading/trailing whitespace, prerelease/build suffixes, negative
  /// components, and non-decimal forms are rejected.
  static Result<Semver, SemverParseError> parse(String raw) {
    if (raw.isEmpty) {
      return const Err(SemverParseError(SemverParseErrorReason.empty));
    }
    if (raw.length > 64) {
      return const Err(SemverParseError(SemverParseErrorReason.tooLong));
    }
    final match = _semverPattern.firstMatch(raw);
    if (match == null) {
      return const Err(SemverParseError(SemverParseErrorReason.invalidFormat));
    }
    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    final patch = int.tryParse(match.group(3)!);
    if (major == null || minor == null || patch == null) {
      return const Err(
        SemverParseError(SemverParseErrorReason.componentOutOfRange),
      );
    }
    return Ok(Semver(major, minor, patch));
  }

  @override
  int compareTo(Semver other) {
    if (major != other.major) return major < other.major ? -1 : 1;
    if (minor != other.minor) return minor < other.minor ? -1 : 1;
    if (patch != other.patch) return patch < other.patch ? -1 : 1;
    return 0;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Semver &&
          other.runtimeType == runtimeType &&
          other.major == major &&
          other.minor == minor &&
          other.patch == patch;

  @override
  int get hashCode => Object.hash(runtimeType, major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

final RegExp _semverPattern = RegExp(r'^([0-9]+)\.([0-9]+)\.([0-9]+)$');

/// Compares two `X.Y.Z` version strings.
///
/// Returns `-1`, `0`, or `1` inside [Ok] when both parse, or a typed
/// [SemverParseError] in [Err] when either is malformed.
Result<int, SemverParseError> compareSemver(String a, String b) {
  final left = Semver.parse(a);
  if (left case Err(:final error)) return Err(error);
  final right = Semver.parse(b);
  if (right case Err(:final error)) return Err(error);
  final leftVersion = (left as Ok<Semver, SemverParseError>).value;
  final rightVersion = (right as Ok<Semver, SemverParseError>).value;
  return Ok(leftVersion.compareTo(rightVersion));
}
