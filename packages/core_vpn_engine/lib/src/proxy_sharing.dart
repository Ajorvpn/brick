// SPDX-License-Identifier: GPL-3.0-or-later

/// Configuration for the local proxy-sharing listener (v2rayNG-style "Proxy
/// sharing"): a sing-box `mixed` inbound that speaks SOCKS4/4a/5 and HTTP on
/// one port and forwards every connection through the active tunnel.
///
/// Security defaults: the listener is disabled, binds loopback only
/// (`127.0.0.1`), and asks LAN clients for a username and password
/// ([requireAuth]). The user can opt out of authentication to share the proxy
/// on a trusted network without credentials.
class ProxySharingConfig {
  /// Creates a proxy-sharing configuration.
  const ProxySharingConfig({
    this.enabled = false,
    this.port = defaultPort,
    this.allowLan = false,
    this.requireAuth = true,
    this.username = '',
    this.password = '',
  });

  /// Default listen port (v2rayNG's SOCKS port).
  static const int defaultPort = 10808;

  /// Lowest port the UI and native config accept (unprivileged ports only).
  static const int minPort = 1024;

  /// Highest valid TCP port.
  static const int maxPort = 65535;

  /// Whether the listener is active.
  final bool enabled;

  /// TCP port shared by SOCKS5 and HTTP.
  final int port;

  /// Whether other devices on the local network may connect.
  final bool allowLan;

  /// Whether clients must authenticate with [username] and [password].
  ///
  /// Defaults to `true`. When `false` the listener accepts clients without
  /// credentials — the user opts into that for trusted networks.
  final bool requireAuth;

  /// Username clients sign in with while [requireAuth] is on.
  final String username;

  /// Password clients sign in with while [requireAuth] is on.
  final String password;

  /// Whether both a username and a password are available for [requireAuth].
  bool get hasCredentials => username.isNotEmpty && password.isNotEmpty;

  /// Whether the listener binds all interfaces (`0.0.0.0`).
  ///
  /// With [requireAuth] on, LAN exposure requires credentials: without both a
  /// username and a password the listener stays loopback-only, so a
  /// misconfigured config can never open a password-protected LAN proxy
  /// without the password. With [requireAuth] off the listener exposes itself
  /// to the LAN without credentials by explicit user choice.
  bool get exposesLan =>
      enabled && allowLan && (!requireAuth || hasCredentials);

  /// Whether LAN exposure is active and asks clients for credentials.
  bool get exposesLanWithAuth => exposesLan && requireAuth;

  /// Whether [port] is inside the accepted unprivileged range.
  bool get hasValidPort => port >= minPort && port <= maxPort;

  /// Wire shape consumed by the native config builder (`profileJson`).
  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'port': port,
    'allowLan': allowLan,
    'requireAuth': requireAuth,
    if (username.isNotEmpty) 'username': username,
    if (password.isNotEmpty) 'password': password,
  };
}

/// Optional capability interface for [VpnEngine] implementations that can
/// expose the active tunnel as a local SOCKS5/HTTP proxy.
///
/// Defined as a separate interface (like `PoolVpnEngine`) so engines and test
/// doubles that do not support proxy sharing need no changes; callers check
/// `engine is ProxySharingEngine` and skip the call otherwise.
abstract interface class ProxySharingEngine {
  /// Applies [config] to the engine.
  ///
  /// When a tunnel is running the engine hot-reloads its sing-box config so
  /// the listener starts, stops or changes port without dropping the
  /// connection. When no tunnel is running the config is stored and carried
  /// by the next start.
  ///
  /// Returns `true` when the config was applied (or stored for the next
  /// start) and `false` when a live reload was rejected — for example the
  /// requested port is already in use. A `false` result leaves the previous
  /// configuration in effect.
  Future<bool> setProxySharing(ProxySharingConfig config);
}
