// SPDX-License-Identifier: GPL-3.0-or-later

/// One candidate's latest `urltest` result reported by the native engine.
///
/// Only opaque candidate tags (`proxy-0`, `proxy-1`, ...) and timing numbers
/// travel on this stream. Never a hostname, IP address, or credential; the
/// Dart side maps the tag to a country through the ordered candidate list.
final class UrlTestCandidateResult {
  /// Creates a candidate result.
  const UrlTestCandidateResult({
    required this.tag,
    required this.delayMs,
    required this.testedAtSeconds,
  });

  /// Native candidate tag (`proxy-<index>`).
  final String tag;

  /// Measured round-trip delay in milliseconds; `0` when the test failed.
  final int delayMs;

  /// Unix time (seconds) of the last test; `<= 0` when never tested yet.
  final int testedAtSeconds;

  /// Whether the native engine has finished a test for this candidate.
  bool get isTested => testedAtSeconds > 0;

  /// Whether the candidate failed its test (tested with no usable delay).
  bool get timedOut => isTested && delayMs <= 0;

  /// Whether the candidate answered with a usable delay.
  bool get isReachable => isTested && delayMs > 0;
}

/// Optional engine capability: live per-candidate `urltest` results.
///
/// Mirrors [ActiveOutboundTagSource]: implementations check
/// `engine is UrlTestResultsSource` and degrade gracefully when absent.
abstract interface class UrlTestResultsSource {
  /// Emits the latest results for every candidate in the active pool.
  ///
  /// An empty list means no pool is active.
  Stream<List<UrlTestCandidateResult>> get urlTestResults;
}
