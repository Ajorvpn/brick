// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:core_domain/core_domain.dart' show Connected;
import 'package:core_vpn_engine/core_vpn_engine.dart'
    show ActiveOutboundTagSource;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/servers/domain/models/server_location_group.dart';

/// Native `urltest` candidate tags look like `proxy-0`, `proxy-1`, ...
final RegExp _proxyTagPattern = RegExp(r'^proxy-(\d+)$');

/// Holds the tag of the outbound the live native `urltest` group selected.
///
/// Subscribes once to the optional [ActiveOutboundTagSource] engine capability
/// (Android only; other engines and test fakes simply emit nothing). The value
/// is deliberately synchronous state rather than a `StreamProvider`: the
/// screens read it during build and must never render a stale or loading
/// country. No network request is made — the native side reads the tag from
/// `Libbox.CommandGroup`, the same telemetry sing-box already pushes to its
/// command clients.
class ActiveOutboundTagNotifier extends Notifier<String?> {
  StreamSubscription<String?>? _subscription;

  @override
  String? build() {
    final engine = ref.watch(vpnEngineProvider);
    unawaited(_subscription?.cancel());
    if (engine is ActiveOutboundTagSource) {
      // The capability is unrelated to `VpnEngine`'s hierarchy, so Dart's
      // flow analysis cannot promote the variable; the cast names the type.
      final source = engine as ActiveOutboundTagSource;
      _subscription = source.activeOutboundTag.listen(
        (tag) => state = tag,
        onError: (Object _) => state = null,
      );
      ref.onDispose(() => _subscription?.cancel());
    }
    return null;
  }
}

/// Provider for [ActiveOutboundTagNotifier].
final activeOutboundTagProvider =
    NotifierProvider<ActiveOutboundTagNotifier, String?>(
      ActiveOutboundTagNotifier.new,
    );

/// Ordered ISO-3166 country codes of the candidate pool submitted for the
/// current session.
///
/// Index `i` is exactly the native `proxy-<i>` outbound tag assigned when the
/// pool was serialized, which is what lets a resolved winner tag map back to a
/// country without any extra network request.
class SessionCandidateCountriesNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => const <String>[];

  /// Records the pool order submitted to the engine for the active session.
  void setCandidates(List<String> countryCodes) {
    state = List<String>.unmodifiable(countryCodes);
  }

  /// Forgets the pool (disconnect, error, or a replaced session).
  void clear() => state = const <String>[];
}

/// Provider for [SessionCandidateCountriesNotifier].
final sessionCandidateCountriesProvider =
    NotifierProvider<SessionCandidateCountriesNotifier, List<String>>(
      SessionCandidateCountriesNotifier.new,
    );

/// Resolves the winning country code of a `Smart Auto` session.
///
/// Rules (deliberately conservative — a wrong flag is worse than no flag):
/// - Only a [Connected] session resolves; connecting, disconnecting, error and
///   disconnected sessions resolve to `null` immediately.
/// - A `proxy-<index>` tag resolves through the recorded candidate order.
/// - A single-candidate session resolves to that one candidate even though
///   sing-box never emits a `urltest` tag for it.
/// - "Other Locations" (`ZZ`) never resolves to a country.
/// - Until the first tag arrives, `null` keeps the generic subtitle.
final resolvedActiveCountryCodeProvider = Provider<String?>((ref) {
  // Every dependency is watched before the early returns, so the tag stream is
  // subscribed from the first frame. Subscribing only after `Connected` would
  // drop the winner reported between the state change and the first rebuild.
  final state = ref.watch(connectionStateProvider).value;
  final candidates = ref.watch(sessionCandidateCountriesProvider);
  final tag = ref.watch(activeOutboundTagProvider)?.trim();

  if (state is! Connected) return null;
  if (candidates.isEmpty) return null;
  if (tag != null && tag.isNotEmpty) {
    final match = _proxyTagPattern.firstMatch(tag);
    if (match != null) {
      final index = int.tryParse(match.group(1)!);
      if (index != null && index >= 0 && index < candidates.length) {
        return _knownCountryCode(candidates[index]);
      }
    }
  }

  if (candidates.length == 1) {
    return _knownCountryCode(candidates.first);
  }
  return null;
});

/// `🇺🇸 United States` for a resolved ISO-3166 country code.
///
/// Flag plus the canonical country name; formatting only, no state.
String resolvedCountryLabel(String countryCode) {
  final normalized = countryCode.trim().toUpperCase();
  return '${ServerLocationParser.emojiForCountryCode(normalized)} '
      '${ServerLocationParser.countryNameForCode(normalized)}';
}

String? _knownCountryCode(String code) {
  final normalized = code.trim().toUpperCase();
  if (normalized.isEmpty ||
      normalized == ServerLocationParser.unknownCountryCode) {
    return null;
  }
  return normalized;
}
