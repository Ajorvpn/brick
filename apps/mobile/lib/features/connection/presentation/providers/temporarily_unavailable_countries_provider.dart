// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How long a country marked unreachable on the current network stays dimmed.
const Duration kTemporarilyUnavailableCountryTtl = Duration(minutes: 30);

/// Injectable UTC clock for [TemporarilyUnavailableCountriesNotifier].
final unavailableCountriesClockProvider = Provider<DateTime Function()>(
  (ref) =>
      () => DateTime.now().toUtc(),
);

/// Tracks country targets that recently failed the post-tunnel data-plane check
/// (`DATA_PLANE_UNREACHABLE`) for [kTemporarilyUnavailableCountryTtl].
///
/// Cleared automatically on `Update Servers`, physical network bearer change,
/// or when a connection to that country subsequently succeeds.
class TemporarilyUnavailableCountriesNotifier
    extends Notifier<Map<String, DateTime>> {
  @override
  Map<String, DateTime> build() => const <String, DateTime>{};

  /// Marks [countryCode] temporarily unavailable for 30 minutes.
  void markUnavailable(String countryCode) {
    final code = countryCode.trim().toUpperCase();
    if (code.isEmpty) return;
    final expiresAt = ref
        .read(unavailableCountriesClockProvider)()
        .add(kTemporarilyUnavailableCountryTtl);
    state = <String, DateTime>{...state, code: expiresAt};
  }

  /// Clears a single [countryCode] when it becomes reachable again.
  void clearCountry(String countryCode) {
    final code = countryCode.trim().toUpperCase();
    if (!state.containsKey(code)) return;
    final updated = Map<String, DateTime>.from(state)..remove(code);
    state = Map<String, DateTime>.unmodifiable(updated);
  }

  /// Clears all temporarily unavailable countries (on bearer change or sync).
  void clearAll() {
    if (state.isEmpty) return;
    state = const <String, DateTime>{};
  }

  /// Whether [countryCode] is still within its 30-minute unavailable window.
  bool isUnavailable(String countryCode, [DateTime? now]) {
    final code = countryCode.trim().toUpperCase();
    final expiresAt = state[code];
    if (expiresAt == null) return false;
    final current = now ?? ref.read(unavailableCountriesClockProvider)();
    return expiresAt.isAfter(current);
  }
}

/// Provides the map of temporarily dimmed ISO2 country codes to expiry times.
final temporarilyUnavailableCountriesProvider =
    NotifierProvider<
      TemporarilyUnavailableCountriesNotifier,
      Map<String, DateTime>
    >(TemporarilyUnavailableCountriesNotifier.new);
