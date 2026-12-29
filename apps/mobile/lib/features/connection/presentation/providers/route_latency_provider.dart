// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:core_vpn_engine/core_vpn_engine.dart'
    show UrlTestCandidateResult;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/features/connection/presentation/providers/active_outbound_country_provider.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/connection/presentation/providers/url_test_results_provider.dart';
import 'package:mobile/features/connection/presentation/widgets/route_radar_card.dart';
import 'package:mobile/features/servers/domain/models/server_location_group.dart';

/// Serializes the last Top Routes ranking for persistence across restarts.
String encodeTopRoutesJson(List<RouteRadarCandidate> candidates) {
  return jsonEncode(<Map<String, Object>>[
    for (final candidate in candidates)
      <String, Object>{
        'countryCode': candidate.countryCode,
        'countryName': candidate.countryName,
        'delayMs': candidate.delayMs,
        'testedAtSeconds': candidate.testedAtSeconds,
      },
  ]);
}

/// Restores a persisted Top Routes ranking, or `null` when nothing usable was
/// stored (missing, malformed, or empty).
List<RouteRadarCandidate>? decodeTopRoutesJson(String? json) {
  if (json == null || json.isEmpty) return null;
  try {
    final decoded = jsonDecode(json);
    if (decoded is! List) return null;
    final candidates = <RouteRadarCandidate>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final countryCode = entry['countryCode'];
      final countryName = entry['countryName'];
      final delayMs = entry['delayMs'];
      final testedAtSeconds = entry['testedAtSeconds'];
      if (countryCode is! String ||
          countryName is! String ||
          delayMs is! int ||
          testedAtSeconds is! int) {
        continue;
      }
      candidates.add(
        RouteRadarCandidate(
          countryCode: countryCode,
          countryName: countryName,
          delayMs: delayMs,
          testedAtSeconds: testedAtSeconds,
        ),
      );
    }
    return candidates.isEmpty ? null : candidates;
  } on FormatException {
    return null;
  }
}

/// Best measured latency per country code, shared by the Servers list and the
/// Home Top Routes card.
///
/// Live Auto `urltest` results win while a test is running; otherwise the last
/// ranking persisted by Home is used. Watching the connection state re-reads
/// the persisted ranking when a session ends, so a ranking saved by Home is
/// picked up here without a second source of truth.
final routeLatencyProvider = Provider<Map<String, RouteRadarCandidate>>((ref) {
  final liveResults = ref.watch(urlTestResultsProvider);
  final countryCodes = ref.watch(sessionCandidateCountriesProvider);
  ref.watch(connectionStateProvider);

  final byCountry = <String, RouteRadarCandidate>{};
  final persisted = decodeTopRoutesJson(
    ref.read(appPreferencesRepositoryProvider).getLastTopRoutesJson(),
  );
  if (persisted != null) {
    for (final candidate in persisted) {
      byCountry[candidate.countryCode] = candidate;
    }
  }
  if (countryCodes.isNotEmpty && liveResults.isNotEmpty) {
    final byTag = <String, UrlTestCandidateResult>{
      for (final result in liveResults) result.tag: result,
    };
    for (var index = 0; index < countryCodes.length; index++) {
      final code = countryCodes[index];
      final result = byTag['proxy-$index'];
      if (result == null || !result.isTested) continue;
      final unknown = code == ServerLocationParser.unknownCountryCode;
      final candidate = RouteRadarCandidate(
        countryCode: code,
        countryName: unknown
            ? ServerLocationParser.unknownCountryCode
            : ServerLocationParser.countryNameForCode(code),
        delayMs: result.delayMs,
        testedAtSeconds: result.testedAtSeconds,
      );
      final existing = byCountry[code];
      final shouldReplace =
          existing == null ||
          (!existing.isReachable && candidate.isReachable) ||
          (existing.isReachable &&
              candidate.isReachable &&
              candidate.delayMs < existing.delayMs);
      if (shouldReplace) byCountry[code] = candidate;
    }
  }
  return Map<String, RouteRadarCandidate>.unmodifiable(byCountry);
});
