// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:config_parser/config_parser.dart';
import 'package:core_domain/core_domain.dart';
import 'package:mobile/core/logging/app_logger.dart';
import 'package:mobile/core/security/sensitive_field_cipher.dart';
import 'package:mobile/features/connection/domain/entities/saved_server.dart';
import 'package:mobile/features/connection/domain/repositories/server_profile_repository.dart';
import 'package:mobile/features/connection/domain/usecases/build_server_profile.dart';
import 'package:mobile/features/servers/domain/entities/subscription_metadata.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok;

/// A persistent, atomic JSON-file-backed implementation of
/// [ServerProfileRepository].
///
/// Features:
/// - In-memory cache for sub-millisecond reads without hitting disk.
/// - Atomic write strategy: serializes payload to a `.tmp` file with `flush`,
///   then atomically renames over the target file to prevent corrupt state on
///   abrupt process termination or power loss.
/// - Canonical JSON envelope stamped with `"schema_version": 1`.
/// - Concurrency safety: re-entrant `_loadFuture` prevents multiple concurrent
///   initial reads, and `_writeLock` serializes concurrent disk writes.
/// - Graceful recovery: corrupt files or unsupported schema versions are logged
///   via [AppLogger] and cleanly recovered as empty stores rather than crashing
///   the app.
/// - Broken servers persistence: unparseable server profiles are remembered
///   and persisted across app restarts without being wiped on mutation.
final class FileServerProfileRepository implements ServerProfileRepository {
  /// Creates the repository targeting [storageFile].
  FileServerProfileRepository({
    required File storageFile,
    AppLogger? logger,
    SensitiveFieldCipher? cipher,
  }) : _file = storageFile,
       _logger = logger ?? AppLogger(),
       _cipher = cipher ?? const AndroidKeystoreSensitiveFieldCipher();

  final File _file;
  final AppLogger _logger;
  final SensitiveFieldCipher _cipher;

  final Map<String, ServerProfile> _profiles = <String, ServerProfile>{};
  final Map<String, SubscriptionMetadata> _subscriptions =
      <String, SubscriptionMetadata>{};
  final Map<String, String> _brokenServers = <String, String>{};

  Future<void>? _loadFuture;
  Future<void> _writeLock = Future<void>.value();
  static const BuildServerProfile _buildProfile = BuildServerProfile();

  /// Eagerly initializes the repository and warms the in-memory cache.
  Future<void> init() => _ensureLoaded();

  Future<void> _ensureLoaded() => _loadFuture ??= _loadFromFile();

  Future<void> _loadFromFile() async {
    if (!_file.existsSync()) {
      return;
    }

    try {
      final content = await _file.readAsString();
      if (content.trim().isEmpty) {
        return;
      }

      final dynamic decoded = jsonDecode(content);
      if (decoded is! Map) {
        _logger.w('Corrupt storage payload (not a Map); resetting to empty');
        return;
      }

      final schemaVersion = decoded['schema_version'];
      if (schemaVersion is! int || (schemaVersion != 1 && schemaVersion != 2)) {
        _logger.w(
          'Unsupported storage schema: $schemaVersion; resetting to empty',
        );
        return;
      }

      var needsMigration = schemaVersion == 1;

      _profiles.clear();
      _subscriptions.clear();
      _brokenServers.clear();

      final profilesRaw = decoded['server_profiles'];
      if (profilesRaw is List) {
        for (final raw in profilesRaw) {
          await _loadProfileEntry(raw, () => needsMigration = true);
        }
      }

      final brokenRaw = decoded['broken_servers'];
      if (brokenRaw is Map) {
        for (final entry in brokenRaw.entries) {
          final key = entry.key;
          final value = entry.value;
          if (key is String && value is String) {
            _brokenServers[key] = value;
          }
        }
      }

      final subscriptionsRaw = decoded['subscriptions'];
      if (subscriptionsRaw is List) {
        for (final raw in subscriptionsRaw) {
          if (raw is! Map) continue;
          final rawUrl = raw['url'];
          if (rawUrl is String && _cipher.isEncrypted(rawUrl)) {
            try {
              final decryptedUrl = await _cipher.decrypt(rawUrl);
              final copy = Map<String, dynamic>.from(raw);
              copy['url'] = decryptedUrl;
              final sub = SubscriptionMetadata.tryParse(copy);
              if (sub != null) {
                _subscriptions[sub.id] = _sanitizeSubscription(sub);
              }
            } on Object catch (_) {
              _logger.w('Corrupt or tampered subscription ${raw['id']}');
            }
          } else {
            needsMigration = true;
            final sub = SubscriptionMetadata.tryParse(raw);
            if (sub != null) {
              _subscriptions[sub.id] = _sanitizeSubscription(sub);
            }
          }
        }
      }

      if (needsMigration) {
        _logger.i('Migrated plaintext server profiles to encrypted storage v2');
        await _performPersist();
      }
    } on Object catch (error, stackTrace) {
      _logger.e(
        'Failed to read storage file ${_file.path}; recovering cleanly',
        error,
        stackTrace,
      );
    }
  }

  Future<void> _loadProfileEntry(
    Object? raw,
    void Function() onPlaintextEncountered,
  ) async {
    if (raw is! Map) return;
    final id = raw['id'];
    final name = raw['name'];
    final configRaw = raw['config'];
    final addedAtRaw = raw['added_at'];

    if (id is! String || id.isEmpty) return;
    if (name is! String) return;
    if (addedAtRaw is! String) return;

    final addedAt = DateTime.tryParse(addedAtRaw);
    if (addedAt == null) return;

    if (configRaw is! Map<String, dynamic>) {
      _brokenServers[id] = 'Invalid outbound configuration format';
      return;
    }

    // Normalize protocol types for reader compatibility where needed
    final configMap = Map<String, dynamic>.from(configRaw);
    final rawType = configMap['type'];
    if (rawType == 'ss') {
      configMap['type'] = 'shadowsocks';
    } else if (rawType == 'amneziawg') {
      configMap['type'] = 'wireguard';
    } else if (rawType == 'https') {
      configMap['type'] = 'http';
    }

    // Decrypt sensitive fields
    try {
      if (configMap['uuid'] is String) {
        final val = configMap['uuid'] as String;
        if (_cipher.isEncrypted(val)) {
          configMap['uuid'] = await _cipher.decrypt(val);
        } else {
          onPlaintextEncountered();
        }
      }
      if (configMap['password'] is String) {
        final val = configMap['password'] as String;
        if (_cipher.isEncrypted(val)) {
          configMap['password'] = await _cipher.decrypt(val);
        } else {
          onPlaintextEncountered();
        }
      }
      if (configMap['username'] is String) {
        final val = configMap['username'] as String;
        if (_cipher.isEncrypted(val)) {
          configMap['username'] = await _cipher.decrypt(val);
        } else {
          onPlaintextEncountered();
        }
      }
      if (configMap['private_key'] is String) {
        final val = configMap['private_key'] as String;
        if (_cipher.isEncrypted(val)) {
          configMap['private_key'] = await _cipher.decrypt(val);
        } else {
          onPlaintextEncountered();
        }
      }
      if (configMap['pre_shared_key'] is String) {
        final val = configMap['pre_shared_key'] as String;
        if (_cipher.isEncrypted(val)) {
          configMap['pre_shared_key'] = await _cipher.decrypt(val);
        } else {
          onPlaintextEncountered();
        }
      }
      if (configMap['peer_public_key'] is String) {
        final val = configMap['peer_public_key'] as String;
        if (_cipher.isEncrypted(val)) {
          configMap['peer_public_key'] = await _cipher.decrypt(val);
        } else {
          onPlaintextEncountered();
        }
      }
      if (configMap['tls'] is Map) {
        final tlsMap = Map<String, dynamic>.from(configMap['tls'] as Map);
        if (tlsMap['reality'] is Map) {
          final realityMap = Map<String, dynamic>.from(
            tlsMap['reality'] as Map,
          );
          if (realityMap['public_key'] is String) {
            final val = realityMap['public_key'] as String;
            if (_cipher.isEncrypted(val)) {
              realityMap['public_key'] = await _cipher.decrypt(val);
            } else {
              onPlaintextEncountered();
            }
          }
          if (realityMap['short_id'] is String) {
            final val = realityMap['short_id'] as String;
            if (_cipher.isEncrypted(val)) {
              realityMap['short_id'] = await _cipher.decrypt(val);
            } else {
              onPlaintextEncountered();
            }
          }
          tlsMap['reality'] = realityMap;
        }
        configMap['tls'] = tlsMap;
      }
      if (configMap['obfs'] is Map) {
        final obfsMap = Map<String, dynamic>.from(configMap['obfs'] as Map);
        if (obfsMap['password'] is String) {
          final val = obfsMap['password'] as String;
          if (_cipher.isEncrypted(val)) {
            obfsMap['password'] = await _cipher.decrypt(val);
          } else {
            onPlaintextEncountered();
          }
        }
        configMap['obfs'] = obfsMap;
      }
      if (configMap['plugin_opts'] is String) {
        final val = configMap['plugin_opts'] as String;
        if (val.isNotEmpty) {
          if (_cipher.isEncrypted(val)) {
            configMap['plugin_opts'] = await _cipher.decrypt(val);
          } else {
            onPlaintextEncountered();
          }
        }
      }
      if (configMap['transport'] is Map) {
        final transportMap = Map<String, dynamic>.from(
          configMap['transport'] as Map,
        );
        if (transportMap['headers'] is Map) {
          final headersMap = Map<String, dynamic>.from(
            transportMap['headers'] as Map,
          );
          for (final entry in headersMap.entries) {
            if (entry.value is String) {
              final val = entry.value as String;
              if (_cipher.isEncrypted(val)) {
                headersMap[entry.key] = await _cipher.decrypt(val);
              } else {
                onPlaintextEncountered();
              }
            }
          }
          transportMap['headers'] = headersMap;
        }
        configMap['transport'] = transportMap;
      }
      if (configMap['extra_params'] is Map) {
        final extraMap = Map<String, dynamic>.from(
          configMap['extra_params'] as Map,
        );
        for (final entry in extraMap.entries) {
          if (entry.value is String) {
            final val = entry.value as String;
            if (_cipher.isEncrypted(val)) {
              extraMap[entry.key] = await _cipher.decrypt(val);
            } else {
              onPlaintextEncountered();
            }
          }
        }
        configMap['extra_params'] = extraMap;
      }
    } on Object catch (_) {
      _logger.w('Integrity check failed for profile $id; surfacing as broken');
      _brokenServers[id] = 'Decryption failed: integrity check violated';
      return;
    }

    final parsedConfig = readSingBoxOutboundJson(configMap);
    switch (parsedConfig) {
      case Ok(:final value):
        final lastUsedAtRaw = raw['last_used_at'];
        final lastUsedAt = (lastUsedAtRaw is String)
            ? DateTime.tryParse(lastUsedAtRaw)
            : null;
        final subId = raw['subscription_id'] as String?;

        final transport = _parseTransport(configMap['transport']);
        final extraParams = configMap['extra_params'] is Map
            ? Map<String, dynamic>.from(configMap['extra_params'] as Map)
            : null;
        final enrichedConfig = _enrichOutboundConfig(
          value,
          transport: transport,
          extraParams: extraParams,
        );

        final cleanName =
            BuildServerProfile.sanitizeRemark(name) ??
            '${enrichedConfig.server}:${enrichedConfig.serverPort}';
        _profiles[id] = ServerProfile(
          id: id,
          name: cleanName,
          config: enrichedConfig,
          addedAt: addedAt,
          lastUsedAt: lastUsedAt,
          subscriptionId: subId,
        );
      case Err(:final error):
        _brokenServers[id] = error.message;
    }
  }

  Future<void> _persist() {
    final next = _writeLock.then((_) => _performPersist());
    _writeLock = next.catchError((Object _) {});
    return next;
  }

  Future<String> _encryptIfPlaintext(String value) async =>
      _cipher.isEncrypted(value) ? value : await _cipher.encrypt(value);

  Future<void> _performPersist() async {
    final serializedProfiles = <Map<String, dynamic>>[];
    for (final profile in _profiles.values) {
      final configMap = Map<String, dynamic>.from(profile.config.toJson());
      if (configMap['uuid'] is String) {
        configMap['uuid'] = await _encryptIfPlaintext(
          configMap['uuid'] as String,
        );
      }
      if (configMap['password'] is String) {
        configMap['password'] = await _encryptIfPlaintext(
          configMap['password'] as String,
        );
      }
      if (configMap['username'] is String) {
        configMap['username'] = await _encryptIfPlaintext(
          configMap['username'] as String,
        );
      }
      if (configMap['private_key'] is String) {
        configMap['private_key'] = await _encryptIfPlaintext(
          configMap['private_key'] as String,
        );
      }
      if (configMap['pre_shared_key'] is String) {
        configMap['pre_shared_key'] = await _encryptIfPlaintext(
          configMap['pre_shared_key'] as String,
        );
      }
      if (configMap['peer_public_key'] is String) {
        configMap['peer_public_key'] = await _encryptIfPlaintext(
          configMap['peer_public_key'] as String,
        );
      }
      if (configMap['tls'] is Map) {
        final tlsMap = Map<String, dynamic>.from(configMap['tls'] as Map);
        if (tlsMap['reality'] is Map) {
          final realityMap = Map<String, dynamic>.from(
            tlsMap['reality'] as Map,
          );
          if (realityMap['public_key'] is String) {
            realityMap['public_key'] = await _encryptIfPlaintext(
              realityMap['public_key'] as String,
            );
          }
          if (realityMap['short_id'] is String) {
            realityMap['short_id'] = await _encryptIfPlaintext(
              realityMap['short_id'] as String,
            );
          }
          tlsMap['reality'] = realityMap;
        }
        configMap['tls'] = tlsMap;
      }
      if (configMap['obfs'] is Map) {
        final obfsMap = Map<String, dynamic>.from(configMap['obfs'] as Map);
        if (obfsMap['password'] is String) {
          obfsMap['password'] = await _encryptIfPlaintext(
            obfsMap['password'] as String,
          );
        }
        configMap['obfs'] = obfsMap;
      }
      if (configMap['plugin_opts'] is String) {
        final val = configMap['plugin_opts'] as String;
        if (val.isNotEmpty) {
          configMap['plugin_opts'] = await _encryptIfPlaintext(val);
        }
      }
      if (configMap['transport'] is Map) {
        final transportMap = Map<String, dynamic>.from(
          configMap['transport'] as Map,
        );
        if (transportMap['headers'] is Map) {
          final headersMap = Map<String, dynamic>.from(
            transportMap['headers'] as Map,
          );
          for (final entry in headersMap.entries) {
            if (entry.value is String) {
              headersMap[entry.key] = await _encryptIfPlaintext(
                entry.value as String,
              );
            }
          }
          transportMap['headers'] = headersMap;
        }
        configMap['transport'] = transportMap;
      }
      if (profile.config.extraParams != null &&
          profile.config.extraParams!.isNotEmpty) {
        final extraMap = Map<String, dynamic>.from(profile.config.extraParams!);
        for (final entry in extraMap.entries) {
          if (entry.value is String) {
            extraMap[entry.key] = await _encryptIfPlaintext(
              entry.value as String,
            );
          }
        }
        profile.config.extraParams!.keys.forEach(configMap.remove);
        configMap['extra_params'] = extraMap;
      } else if (configMap['extra_params'] is Map) {
        final extraMap = Map<String, dynamic>.from(
          configMap['extra_params'] as Map,
        );
        for (final entry in extraMap.entries) {
          if (entry.value is String) {
            extraMap[entry.key] = await _encryptIfPlaintext(
              entry.value as String,
            );
          }
        }
        configMap['extra_params'] = extraMap;
      }

      serializedProfiles.add(<String, dynamic>{
        'id': profile.id,
        'name': profile.name,
        'protocol': profile.config.protocol.scheme,
        'server': profile.config.server,
        'server_port': profile.config.serverPort,
        'config': configMap,
        'added_at': profile.addedAt.toIso8601String(),
        if (profile.lastUsedAt != null)
          'last_used_at': profile.lastUsedAt!.toIso8601String(),
        if (profile.subscriptionId != null)
          'subscription_id': profile.subscriptionId,
        'schema_version': profile.schemaVersion,
      });
    }

    final serializedSubscriptions = <Map<String, dynamic>>[];
    for (final sub in _subscriptions.values) {
      final subMap = sub.toJson();
      subMap['url'] = await _encryptIfPlaintext(sub.url);
      serializedSubscriptions.add(subMap);
    }

    final payload = <String, dynamic>{
      'schema_version': 2,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'server_profiles': serializedProfiles,
      'subscriptions': serializedSubscriptions,
      'broken_servers': _brokenServers,
    };

    final parent = _file.parent;
    if (!parent.existsSync()) {
      await parent.create(recursive: true);
    }

    final tmpFile = File('${_file.path}.tmp');
    final encoded = const JsonEncoder.withIndent('  ').convert(payload);
    await tmpFile.writeAsString(encoded, flush: true);
    await tmpFile.rename(_file.path);
  }

  @override
  Future<List<ServerProfile>> getAll() async {
    await _ensureLoaded();
    return _profiles.values.toList(growable: false);
  }

  @override
  Future<ServerProfile?> getById(String id) async {
    await _ensureLoaded();
    return _profiles[id];
  }

  @override
  Future<void> save(ServerProfile profile) async {
    await _ensureLoaded();
    final sanitized = _sanitizeServerProfile(profile);
    _profiles[sanitized.id] = sanitized;
    _brokenServers.remove(sanitized.id);
    await _persist();
  }

  @override
  Future<void> delete(String id) async {
    await _ensureLoaded();
    final removed = _profiles.remove(id) != null;
    final removedBroken = _brokenServers.remove(id) != null;
    if (removed || removedBroken) {
      await _persist();
    }
  }

  @override
  Future<List<SubscriptionMetadata>> getAllSubscriptions() async {
    await _ensureLoaded();
    return _subscriptions.values.toList(growable: false);
  }

  @override
  Future<SubscriptionMetadata?> getSubscriptionById(String id) async {
    await _ensureLoaded();
    return _subscriptions[id];
  }

  @override
  Future<void> saveSubscription(SubscriptionMetadata subscription) async {
    await _ensureLoaded();
    final sanitized = _sanitizeSubscription(subscription);
    _subscriptions[sanitized.id] = sanitized;
    await _persist();
  }

  @override
  Future<void> saveSubscriptionWithProfiles(
    SubscriptionMetadata subscription,
    List<ServerProfile> profiles,
  ) async {
    await _ensureLoaded();
    final sanitizedSub = _sanitizeSubscription(subscription);
    _subscriptions[sanitizedSub.id] = sanitizedSub;
    for (final profile in profiles) {
      final sanitized = _sanitizeServerProfile(profile);
      _profiles[sanitized.id] = sanitized;
      _brokenServers.remove(sanitized.id);
    }
    await _persist();
  }

  @override
  Future<void> replaceSubscriptionProfiles(
    SubscriptionMetadata subscription,
    List<ServerProfile> newProfiles,
  ) async {
    await _ensureLoaded();
    final oldSub = _subscriptions[subscription.id];
    final oldAssociated = oldSub?.associatedServerIds ?? const <String>[];

    _profiles.removeWhere(
      (id, p) =>
          p.subscriptionId == subscription.id ||
          oldAssociated.contains(id) ||
          oldAssociated.contains(p.id),
    );
    _brokenServers.removeWhere((id, _) => oldAssociated.contains(id));

    final sanitizedSub = _sanitizeSubscription(subscription);
    _subscriptions[sanitizedSub.id] = sanitizedSub;
    for (final profile in newProfiles) {
      final sanitized = _sanitizeServerProfile(profile);
      _profiles[sanitized.id] = sanitized;
      _brokenServers.remove(sanitized.id);
    }
    await _persist();
  }

  @override
  Future<void> deleteSubscription(String id) async {
    await _ensureLoaded();
    if (_subscriptions.remove(id) != null) {
      await _persist();
    }
  }

  @override
  Future<void> deleteSubscriptionCascade(String subscriptionId) async {
    await _ensureLoaded();
    final oldSub = _subscriptions.remove(subscriptionId);
    final oldAssociated = oldSub?.associatedServerIds ?? const <String>[];

    _profiles.removeWhere(
      (id, p) =>
          p.subscriptionId == subscriptionId ||
          oldAssociated.contains(id) ||
          oldAssociated.contains(p.id),
    );
    _brokenServers.removeWhere((id, _) => oldAssociated.contains(id));

    await _persist();
  }

  @override
  Future<List<SavedServer>> loadServers() async {
    await _ensureLoaded();
    final result = <SavedServer>[
      ..._profiles.values.map(SavedServerProfile.new),
      ..._brokenServers.entries.map(
        (entry) => SavedServerBroken(id: entry.key, reason: entry.value),
      ),
    ];
    return result;
  }

  @override
  Future<void> addServer(String sourceUri) async {
    await _ensureLoaded();
    final parsed = _buildProfile(
      uri: sourceUri,
      id: '',
      addedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );

    if (parsed case Err(:final error)) {
      throw ArgumentError(
        'Refusing to persist an unparseable server URI: ${error.message}',
      );
    }

    final id = _generateId();
    final profile = (parsed as Ok<ServerProfile, ConfigParseError>).value
        .copyWith(id: id, addedAt: DateTime.now());

    await save(profile);
  }

  @override
  Future<void> removeServer(String id) => delete(id);

  String _generateId() {
    final taken = {..._profiles.keys, ..._brokenServers.keys};
    final base = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    var candidate = base;
    var suffix = 0;
    while (taken.contains(candidate)) {
      suffix++;
      candidate = '$base-${suffix.toRadixString(36)}';
    }
    return candidate;
  }
}

TransportSettings? _parseTransport(dynamic json) {
  if (json is! Map) return null;
  final map = Map<String, dynamic>.from(json);
  final type = map['type'] as String?;
  switch (type) {
    case 'ws':
      final path = map['path'] as String? ?? '/';
      final headersRaw = map['headers'];
      final headers = (headersRaw is Map)
          ? headersRaw.map((k, v) => MapEntry(k.toString(), v.toString()))
          : null;
      final maxEarlyData = map['max_early_data'] as int?;
      final earlyDataHeaderName = map['early_data_header_name'] as String?;
      return WebSocketTransport(
        path: path,
        headers: headers,
        maxEarlyData: maxEarlyData,
        earlyDataHeaderName: earlyDataHeaderName,
      );
    case 'grpc':
      final serviceName = map['service_name'] as String? ?? '';
      final idleTimeoutMicros = map['idle_timeout'] as int?;
      final pingTimeoutMicros = map['ping_timeout'] as int?;
      final permitWithoutStream = map['permit_without_stream'] == true;
      return GrpcTransport(
        serviceName: serviceName,
        idleTimeout: idleTimeoutMicros != null
            ? Duration(microseconds: idleTimeoutMicros)
            : null,
        pingTimeout: pingTimeoutMicros != null
            ? Duration(microseconds: pingTimeoutMicros)
            : null,
        permitWithoutStream: permitWithoutStream,
      );
    case 'http':
      final hostRaw = map['host'];
      final host = (hostRaw is List)
          ? hostRaw.map((e) => e.toString()).toList()
          : null;
      final path = map['path'] as String?;
      final method = map['method'] as String?;
      final headersRaw = map['headers'];
      final headers = (headersRaw is Map)
          ? headersRaw.map((k, v) => MapEntry(k.toString(), v.toString()))
          : null;
      return HttpTransport(
        host: host,
        path: path,
        method: method,
        headers: headers,
      );
    case 'httpupgrade':
      final host = map['host'] as String?;
      final path = map['path'] as String?;
      final headersRaw = map['headers'];
      final headers = (headersRaw is Map)
          ? headersRaw.map((k, v) => MapEntry(k.toString(), v.toString()))
          : null;
      return HttpUpgradeTransport(host: host, path: path, headers: headers);
    default:
      return null;
  }
}

OutboundConfig _enrichOutboundConfig(
  OutboundConfig base, {
  TransportSettings? transport,
  Map<String, dynamic>? extraParams,
}) {
  if (transport == null && (extraParams == null || extraParams.isEmpty)) {
    return base;
  }
  return switch (base) {
    final VlessOutbound v => VlessOutbound(
      server: v.server,
      serverPort: v.serverPort,
      uuid: v.uuid,
      flow: v.flow,
      packetEncoding: v.packetEncoding,
      tls: v.tls,
      transport: transport ?? v.transport,
      multiplex: v.multiplex,
      extraParams: extraParams ?? v.extraParams,
    ),
    final VmessOutbound v => VmessOutbound(
      server: v.server,
      serverPort: v.serverPort,
      uuid: v.uuid,
      security: v.security,
      alterId: v.alterId,
      tls: v.tls,
      transport: transport ?? v.transport,
      multiplex: v.multiplex,
      extraParams: extraParams ?? v.extraParams,
    ),
    final TrojanOutbound v => TrojanOutbound(
      server: v.server,
      serverPort: v.serverPort,
      password: v.password,
      tls: v.tls,
      transport: transport ?? v.transport,
      multiplex: v.multiplex,
      extraParams: extraParams ?? v.extraParams,
    ),
    final ShadowsocksOutbound v => ShadowsocksOutbound(
      server: v.server,
      serverPort: v.serverPort,
      method: v.method,
      password: v.password,
      plugin: v.plugin,
      pluginOpts: v.pluginOpts,
      udpOverTcp: v.udpOverTcp,
      multiplex: v.multiplex,
      extraParams: extraParams ?? v.extraParams,
    ),
    final Hysteria2Outbound v => Hysteria2Outbound(
      server: v.server,
      serverPort: v.serverPort,
      password: v.password,
      upMbps: v.upMbps,
      downMbps: v.downMbps,
      serverPorts: v.serverPorts,
      obfsType: v.obfsType,
      obfsPassword: v.obfsPassword,
      bbrProfile: v.bbrProfile,
      tls: v.tls,
      quic: v.quic,
      extraParams: extraParams ?? v.extraParams,
    ),
    final TuicOutbound v => TuicOutbound(
      server: v.server,
      serverPort: v.serverPort,
      uuid: v.uuid,
      password: v.password,
      congestionControl: v.congestionControl,
      udpRelayMode: v.udpRelayMode,
      zeroRttHandshake: v.zeroRttHandshake,
      heartbeat: v.heartbeat,
      tls: v.tls,
      extraParams: extraParams ?? v.extraParams,
    ),
    final AmneziaWgOutbound v => AmneziaWgOutbound(
      server: v.server,
      serverPort: v.serverPort,
      privateKey: v.privateKey,
      peerPublicKey: v.peerPublicKey,
      localAddresses: v.localAddresses,
      presharedKey: v.presharedKey,
      reserved: v.reserved,
      mtu: v.mtu,
      workers: v.workers,
      dnsServers: v.dnsServers,
      tls: v.tls,
      jc: v.jc,
      jmin: v.jmin,
      jmax: v.jmax,
      s1: v.s1,
      s2: v.s2,
      h1: v.h1,
      h2: v.h2,
      h3: v.h3,
      h4: v.h4,
      extraParams: extraParams ?? v.extraParams,
    ),
    final WireGuardOutbound v => WireGuardOutbound(
      server: v.server,
      serverPort: v.serverPort,
      privateKey: v.privateKey,
      peerPublicKey: v.peerPublicKey,
      localAddresses: v.localAddresses,
      presharedKey: v.presharedKey,
      reserved: v.reserved,
      mtu: v.mtu,
      workers: v.workers,
      dnsServers: v.dnsServers,
      tls: v.tls,
      extraParams: extraParams ?? v.extraParams,
    ),
    final HttpOutbound v => HttpOutbound(
      server: v.server,
      serverPort: v.serverPort,
      tlsEnabled: v.tlsEnabled,
      allowInsecure: v.allowInsecure,
      serverName: v.serverName,
      username: v.username,
      password: v.password,
      path: v.path,
      extraParams: extraParams ?? v.extraParams,
    ),
  };
}

ServerProfile _sanitizeServerProfile(ServerProfile profile) {
  final cleanName =
      BuildServerProfile.sanitizeRemark(profile.name) ??
      '${profile.config.server}:${profile.config.serverPort}';
  if (cleanName == profile.name) return profile;
  return profile.copyWith(name: cleanName);
}

SubscriptionMetadata _sanitizeSubscription(SubscriptionMetadata subscription) {
  final cleanName =
      BuildServerProfile.sanitizeRemark(subscription.name) ?? 'Subscription';
  if (cleanName == subscription.name) return subscription;
  return subscription.copyWith(name: cleanName);
}
