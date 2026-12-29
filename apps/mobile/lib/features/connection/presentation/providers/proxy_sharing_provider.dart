// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:core_vpn_engine/core_vpn_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/data/repositories/app_preferences_repository.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';
import 'package:mobile/features/connection/domain/services/lan_address_resolver.dart';

/// Length of a generated proxy-sharing password.
const int kProxySharingPasswordLength = 12;

/// Generates a random proxy-sharing password from an unambiguous alphabet
/// (no `0/O`, `1/l/I`), so it is easy to type on another device.
String generateProxySharingPassword([Random? random]) {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
  final rng = random ?? Random.secure();
  final buffer = StringBuffer();
  for (var i = 0; i < kProxySharingPasswordLength; i++) {
    buffer.write(alphabet[rng.nextInt(alphabet.length)]);
  }
  return buffer.toString();
}

/// Why the engine rejected the most recent proxy-sharing change.
enum ProxySharingApplyError {
  /// The requested port is already bound by another process (or invalid).
  portUnavailable,

  /// The live reload failed for another reason; the previous config is kept.
  failed,
}

/// Immutable state of the Proxy Sharing feature.
@immutable
class ProxySharingState {
  /// Creates a proxy-sharing state.
  const ProxySharingState({
    this.enabled = false,
    this.port = ProxySharingConfig.defaultPort,
    this.allowLan = false,
    this.requireAuth = true,
    this.username = AppPreferencesRepository.defaultProxySharingUsername,
    this.password = '',
    this.passwordReady = false,
    this.applyError,
  });

  /// Whether the local SOCKS5/HTTP listener should be active while connected.
  final bool enabled;

  /// TCP port shared by SOCKS5 and HTTP.
  final int port;

  /// Whether other devices on the local network may connect.
  final bool allowLan;

  /// Whether clients must sign in with [username] and [password].
  final bool requireAuth;

  /// Username clients sign in with while [requireAuth] is on.
  final String username;

  /// Password clients sign in with while [requireAuth] is on (empty until
  /// loaded/generated).
  final String password;

  /// Whether [password] has been loaded from encrypted storage or generated.
  final bool passwordReady;

  /// Set when the last engine apply was rejected; cleared by the next change.
  final ProxySharingApplyError? applyError;

  /// Whether both a username and a password are available for [requireAuth].
  bool get hasCredentials => username.isNotEmpty && password.isNotEmpty;

  /// Whether LAN exposure is active: allowed by the user and, while
  /// [requireAuth] is on, backed by credentials.
  bool get exposesLan => allowLan && (!requireAuth || hasCredentials);

  /// Whether LAN exposure is active and asks clients for credentials.
  bool get exposesLanWithAuth => exposesLan && requireAuth;

  /// Engine-facing configuration.
  ProxySharingConfig toConfig() => ProxySharingConfig(
    enabled: enabled,
    port: port,
    allowLan: allowLan,
    requireAuth: requireAuth,
    username: username,
    password: password,
  );

  /// Returns a copy with the given fields replaced.
  ProxySharingState copyWith({
    bool? enabled,
    int? port,
    bool? allowLan,
    bool? requireAuth,
    String? username,
    String? password,
    bool? passwordReady,
    ProxySharingApplyError? applyError,
    bool clearApplyError = false,
  }) {
    return ProxySharingState(
      enabled: enabled ?? this.enabled,
      port: port ?? this.port,
      allowLan: allowLan ?? this.allowLan,
      requireAuth: requireAuth ?? this.requireAuth,
      username: username ?? this.username,
      password: password ?? this.password,
      passwordReady: passwordReady ?? this.passwordReady,
      applyError: clearApplyError ? null : (applyError ?? this.applyError),
    );
  }
}

/// Owns the proxy-sharing preferences, persists them, and pushes every change
/// to the engine.
///
/// The engine is the source of truth for whether the listener is actually
/// live: a change is applied optimistically to [state] and reverted to the
/// last accepted configuration when the engine rejects it (for example the
/// port is already in use). Port and password changes are debounced so
/// stepping the port does not reload sing-box on every tap.
class ProxySharingController extends Notifier<ProxySharingState> {
  /// How long port/password edits wait before reloading the engine.
  static const Duration applyDebounce = Duration(milliseconds: 400);

  Future<void>? _readyFuture;
  Timer? _applyTimer;
  ProxySharingState? _lastApplied;

  @override
  ProxySharingState build() {
    final repo = ref.watch(appPreferencesRepositoryProvider);
    ref.onDispose(() {
      _applyTimer?.cancel();
      _applyTimer = null;
    });
    final initial = ProxySharingState(
      enabled: repo.isProxySharingEnabled(),
      port: repo.getProxySharingPort(),
      allowLan: repo.isProxySharingAllowLan(),
      requireAuth: repo.isProxySharingRequireAuth(),
      username: repo.getProxySharingUsername(),
    );
    _lastApplied = initial;
    _readyFuture = _initialize(repo);
    return initial;
  }

  Future<void> _initialize(AppPreferencesRepository repo) async {
    String? password;
    try {
      password = await repo.getProxySharingPassword();
    } on Object {
      password = null;
    }
    if (password == null || password.isEmpty) {
      password = generateProxySharingPassword();
      unawaited(_persistPassword(repo, password));
    }
    if (!ref.mounted) return;
    final ready = state.copyWith(password: password, passwordReady: true);
    state = ready;
    _lastApplied = ready;
    await _applyToEngine(ready);
  }

  /// Completes when the stored password is loaded and the current config has
  /// been handed to the engine.
  ///
  /// Called before a tunnel start so the first session already carries the
  /// proxy-sharing config; bounded so a slow keystore read can never block
  /// connecting.
  Future<void> ensureReady() async {
    try {
      await _readyFuture?.timeout(const Duration(seconds: 2));
    } on Object {
      // A slow or failed keystore read must never block connecting.
    }
    _applyTimer?.cancel();
    _applyTimer = null;
    await _applyToEngine(state);
  }

  /// Enables or disables proxy sharing.
  ///
  /// Returns `false` when the engine rejected the change; the state is then
  /// reverted to the last accepted configuration.
  Future<bool> setEnabled({required bool enabled}) async {
    if (state.enabled == enabled) return true;
    final next = state.copyWith(enabled: enabled, clearApplyError: true);
    state = next;
    await ref
        .read(appPreferencesRepositoryProvider)
        .setProxySharingEnabled(enabled: enabled);
    return await _commit(next);
  }

  /// Enables or disables LAN exposure.
  Future<bool> setAllowLan({required bool allowLan}) async {
    if (state.allowLan == allowLan) return true;
    final next = state.copyWith(allowLan: allowLan, clearApplyError: true);
    state = next;
    await ref
        .read(appPreferencesRepositoryProvider)
        .setProxySharingAllowLan(allowLan: allowLan);
    return await _commit(next);
  }

  /// Turns the username/password requirement for LAN clients on or off.
  Future<bool> setRequireAuth({required bool requireAuth}) async {
    if (state.requireAuth == requireAuth) return true;
    final next = state.copyWith(
      requireAuth: requireAuth,
      clearApplyError: true,
    );
    state = next;
    await ref
        .read(appPreferencesRepositoryProvider)
        .setProxySharingRequireAuth(requireAuth: requireAuth);
    return await _commit(next);
  }

  /// Changes the listen port (clamped to the unprivileged range).
  ///
  /// The engine reload is debounced so typing a port does not restart sing-box
  /// on every keystroke.
  Future<void> setPort(int port) async {
    final clamped = port.clamp(
      ProxySharingConfig.minPort,
      ProxySharingConfig.maxPort,
    );
    if (clamped == state.port) return;
    final next = state.copyWith(port: clamped, clearApplyError: true);
    state = next;
    await ref
        .read(appPreferencesRepositoryProvider)
        .setProxySharingPort(clamped);
    _scheduleApply(error: ProxySharingApplyError.portUnavailable);
  }

  /// Changes the username clients sign in with. Blank values are ignored.
  ///
  /// The engine reload is debounced like [setPort] so typing does not reload
  /// sing-box on every keystroke.
  Future<void> setUsername(String username) async {
    final trimmed = username.trim();
    if (trimmed.isEmpty || trimmed == state.username) return;
    final next = state.copyWith(username: trimmed, clearApplyError: true);
    state = next;
    await ref
        .read(appPreferencesRepositoryProvider)
        .setProxySharingUsername(trimmed);
    _scheduleApply();
  }

  /// Changes the password clients sign in with. Blank values are ignored.
  Future<void> setPassword(String password) async {
    final trimmed = password.trim();
    if (trimmed.isEmpty || trimmed == state.password) return;
    final next = state.copyWith(password: trimmed, clearApplyError: true);
    state = next;
    await _persistPassword(ref.read(appPreferencesRepositoryProvider), trimmed);
    _scheduleApply();
  }

  /// Replaces the password with a freshly generated one.
  Future<void> regeneratePassword() async {
    final password = generateProxySharingPassword();
    final next = state.copyWith(password: password, clearApplyError: true);
    state = next;
    await _persistPassword(
      ref.read(appPreferencesRepositoryProvider),
      password,
    );
    _scheduleApply();
  }

  void _scheduleApply({
    ProxySharingApplyError error = ProxySharingApplyError.failed,
  }) {
    _applyTimer?.cancel();
    _applyTimer = Timer(applyDebounce, () {
      _applyTimer = null;
      unawaited(_commit(state, error: error));
    });
  }

  Future<bool> _commit(
    ProxySharingState next, {
    ProxySharingApplyError error = ProxySharingApplyError.failed,
  }) async {
    final ok = await _applyToEngine(next);
    if (ok) {
      _lastApplied = next;
      return true;
    }
    final revert = (_lastApplied ?? next).copyWith(applyError: error);
    state = revert;
    await _persistAll(ref.read(appPreferencesRepositoryProvider), revert);
    return false;
  }

  Future<bool> _applyToEngine(ProxySharingState target) async {
    final engine = ref.read(vpnEngineProvider);
    if (engine is! ProxySharingEngine) return true;
    // The capability is a separate interface (not a VpnEngine subtype), so
    // flow analysis cannot promote the variable; the cast names the type.
    final sharingEngine = engine as ProxySharingEngine;
    try {
      return await sharingEngine.setProxySharing(target.toConfig());
    } on Object {
      return false;
    }
  }

  Future<void> _persistPassword(
    AppPreferencesRepository repo,
    String password,
  ) async {
    try {
      await repo.setProxySharingPassword(password);
    } on Object {
      // Persistence failure must not break the live listener.
    }
  }

  Future<void> _persistAll(
    AppPreferencesRepository repo,
    ProxySharingState target,
  ) async {
    try {
      await repo.setProxySharingEnabled(enabled: target.enabled);
      await repo.setProxySharingPort(target.port);
      await repo.setProxySharingAllowLan(allowLan: target.allowLan);
      await repo.setProxySharingRequireAuth(requireAuth: target.requireAuth);
      await repo.setProxySharingUsername(target.username);
      await repo.setProxySharingPassword(target.password);
    } on Object {
      // Persistence failure must not break the live listener.
    }
  }
}

/// Provides the proxy-sharing state and its controller.
final proxySharingControllerProvider =
    NotifierProvider<ProxySharingController, ProxySharingState>(
      ProxySharingController.new,
    );

/// Resolves the device's LAN IPv4 address for the "Allow LAN" address display.
final lanIpv4AddressProvider = FutureProvider<String?>((ref) {
  return resolveLanIpv4Address();
});

/// The address shown on the card and in the sheet.
///
/// Loopback unless sharing is live on the LAN, in which case the device's LAN
/// address is shown (falling back to `0.0.0.0` when no LAN interface exists).
String proxySharingAddress({
  required bool connected,
  required ProxySharingState state,
  required String? lanIp,
}) {
  final live = connected && state.enabled;
  if (live && state.exposesLan) {
    return '${lanIp ?? '0.0.0.0'}:${state.port}';
  }
  return '127.0.0.1:${state.port}';
}
