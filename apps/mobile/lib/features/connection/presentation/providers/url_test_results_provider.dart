// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:core_vpn_engine/core_vpn_engine.dart'
    show UrlTestCandidateResult, UrlTestResultsSource;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';

/// Holds the latest per-candidate `urltest` results for the active pool.
///
/// Mirrors the active outbound tag notifier: subscribes once to the optional
/// [UrlTestResultsSource] engine capability (Android only; other engines and
/// test fakes simply emit nothing). Results contain opaque candidate tags and
/// timings only — no hostnames or credentials.
class UrlTestResultsNotifier extends Notifier<List<UrlTestCandidateResult>> {
  StreamSubscription<List<UrlTestCandidateResult>>? _subscription;

  @override
  List<UrlTestCandidateResult> build() {
    final engine = ref.watch(vpnEngineProvider);
    unawaited(_subscription?.cancel());
    if (engine is UrlTestResultsSource) {
      final source = engine as UrlTestResultsSource;
      _subscription = source.urlTestResults.listen(
        (results) => state = results,
        onError: (Object _) => state = const <UrlTestCandidateResult>[],
      );
      ref.onDispose(() => _subscription?.cancel());
    }
    return const <UrlTestCandidateResult>[];
  }
}

/// Provider for live per-candidate `urltest` results.
final urlTestResultsProvider =
    NotifierProvider<UrlTestResultsNotifier, List<UrlTestCandidateResult>>(
      UrlTestResultsNotifier.new,
    );
