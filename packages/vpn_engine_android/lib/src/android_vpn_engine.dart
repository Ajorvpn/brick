// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:config_parser/config_parser.dart';
import 'package:core_domain/core_domain.dart';
import 'package:core_vpn_engine/core_vpn_engine.dart';
import 'package:flutter/services.dart' show EventChannel;

import 'vpn_engine_api.g.dart';

/// Implementation of [VpnEngine] and [PoolVpnEngine] for Android using the
/// Gate A native engine via Pigeon platform channels.
final class AndroidVpnEngine
    implements
        PoolVpnEngine,
        ProxySharingEngine,
        ActiveOutboundTagSource,
        UrlTestResultsSource,
        UrlTestCandidateOrderSource {
  /// Maximum number of candidate outbounds forwarded to native `urltest`.
  static const int kMaxUrlTestCandidates = 10;

  /// Creates an [AndroidVpnEngine] instance.
  ///
  /// Optional parameters allow injecting fake/mock implementations for
  /// unit testing without touching platform channels.
  AndroidVpnEngine({
    VpnEngineHostApi? hostApi,
    Stream<VpnStateEvent>? stateEventsStream,
    Stream<TrafficStatsEvent>? trafficStatsEventsStream,
    Stream<String>? logEventsStream,
    Stream<String?>? activeOutboundTagStream,
    Stream<List<UrlTestCandidateResult>>? urlTestResultsStream,
    Map<String, dynamic> Function(OutboundConfig config)? outboundSerializer,
  })  : _hostApi = hostApi ?? VpnEngineHostApi(),
        _stateEvents = stateEventsStream ?? stateEvents(),
        _trafficStatsEvents = trafficStatsEventsStream ?? trafficStatsEvents(),
        _logEvents = logEventsStream ??
            const EventChannel('dev.brickvpn.harness/log_events')
                .receiveBroadcastStream()
                .map((dynamic event) => event.toString()),
        _activeOutboundTag = activeOutboundTagStream ??
            const EventChannel('dev.brickvpn.harness/active_outbound_tag')
                .receiveBroadcastStream()
                .map(_activeOutboundTagFromEvent),
        _urlTestResults = urlTestResultsStream ??
            const EventChannel('dev.brickvpn.harness/url_test_results')
                .receiveBroadcastStream()
                .map(_urlTestResultsFromEvent),
        _outboundSerializer = outboundSerializer ?? buildSingBoxOutbound;

  final VpnEngineHostApi _hostApi;
  final Stream<VpnStateEvent> _stateEvents;
  final Stream<TrafficStatsEvent> _trafficStatsEvents;
  final Stream<String> _logEvents;
  final Stream<String?> _activeOutboundTag;
  final Stream<List<UrlTestCandidateResult>> _urlTestResults;
  final Map<String, dynamic> Function(OutboundConfig config)
      _outboundSerializer;

  List<String> _lastUrlTestCandidateIds = const <String>[];

  /// Proxy-sharing configuration carried by the next start and pushed to a
  /// running session through [setProxySharing].
  ProxySharingConfig _proxySharing = const ProxySharingConfig();

  /// Last proxy-sharing configuration applied to this engine.
  ProxySharingConfig get proxySharing => _proxySharing;

  @override
  Future<bool> setProxySharing(ProxySharingConfig config) async {
    _proxySharing = config;
    try {
      final outcome = await _hostApi.updateProxySharing(config.toJson());
      return outcome == VpnCommandOutcome.accepted;
    } on Object catch (_) {
      return false;
    }
  }

  /// Ordered ids submitted to native `urltest` in the most recent pool start;
  /// index `i` is the candidate native tags `proxy-<i>`.
  @override
  List<String> get lastUrlTestCandidateIds => _lastUrlTestCandidateIds;

  @override
  Stream<String> get logEvents => _logEvents;

  /// Tag of the native `urltest` winner, `null` when no pool is active.
  ///
  /// Native sends `{"tag": "proxy-3"}` (or `{"tag": null}`), never a
  /// hostname, IP address, or credential — the tag is mapped back to a country
  /// on the Dart side from the ordered candidate list.
  @override
  Stream<String?> get activeOutboundTag => _activeOutboundTag;

  /// Live per-candidate `urltest` delays for the active pool.
  @override
  Stream<List<UrlTestCandidateResult>> get urlTestResults => _urlTestResults;

  static List<UrlTestCandidateResult> _urlTestResultsFromEvent(dynamic event) {
    if (event is! Map) return const <UrlTestCandidateResult>[];
    final Object? raw = event['results'];
    if (raw is! List) return const <UrlTestCandidateResult>[];
    final parsed = <UrlTestCandidateResult>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final Object? rawTag = entry['tag'];
      if (rawTag is! String) continue;
      final tag = rawTag.trim();
      if (tag.isEmpty) continue;
      final Object? rawDelay = entry['delay'];
      final Object? rawTime = entry['time'];
      final delayMs = rawDelay is num ? rawDelay.toInt() : 0;
      final testedAt = rawTime is num ? rawTime.toInt() : 0;
      parsed.add(
        UrlTestCandidateResult(
          tag: tag,
          delayMs: delayMs < 0 ? 0 : delayMs,
          testedAtSeconds: testedAt < 0 ? 0 : testedAt,
        ),
      );
    }
    return List<UrlTestCandidateResult>.unmodifiable(parsed);
  }

  static String? _activeOutboundTagFromEvent(dynamic event) {
    final Object? raw = event is Map ? event['tag'] : event;
    if (raw is! String) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  late final Stream<ConnectionState> connectionState = _stateEvents
      .transform(
        StreamTransformer<VpnStateEvent, ConnectionState>.fromHandlers(
          handleData: (event, sink) {
            sink.add(_mapNativeState(event));
          },
          handleError: (error, stackTrace, sink) {
            sink.add(Error(PlatformError(error.toString())));
          },
        ),
      )
      .distinct()
      .asBroadcastStream();

  @override
  late final Stream<TrafficStats> trafficStats = _trafficStatsEvents
      .transform(
        StreamTransformer<TrafficStatsEvent, TrafficStats>.fromHandlers(
          handleData: (event, sink) {
            if (event.txBytes >= 0 && event.rxBytes >= 0) {
              sink.add(
                TrafficStats(
                  txBytes: event.txBytes,
                  rxBytes: event.rxBytes,
                  timestamp: DateTime.fromMillisecondsSinceEpoch(
                    event.epochMillis,
                  ),
                ),
              );
            }
          },
          handleError: (error, stackTrace, sink) {
            // Invariant 2: stats pipeline errors are absorbed cleanly and
            // never bubble up or corrupt the connection pipeline.
          },
        ),
      )
      .asBroadcastStream();

  @override
  Future<VpnCommandResult> prepare() async {
    try {
      final status = await _hostApi.prepare();
      return _mapConsentStatus(status);
    } on Object catch (_) {
      return const VpnCommandFailed();
    }
  }

  @override
  Future<VpnCommandResult> start(ServerProfile profile) async {
    // A single-outbound session submits no pool, so no `proxy-<i>` tag can
    // refer to a stale order from a previous session.
    _lastUrlTestCandidateIds = const <String>[];
    if (!_isValidRuntimeOutbound(profile.config)) {
      return const VpnCommandRejectedInvalidConfig();
    }

    final Map<String, Object?> outbound;
    try {
      outbound = _outboundSerializer(profile.config);
    } on Object catch (_) {
      return const VpnCommandRejectedInvalidConfig();
    }

    final profileJson = <String, Object?>{
      'id': profile.id,
      'name': profile.name,
      'outbound': outbound,
      if (_proxySharing.enabled) 'proxySharing': _proxySharing.toJson(),
    };

    try {
      final outcome = await _hostApi.start(profileJson);
      return _mapCommandOutcome(outcome);
    } on Object catch (_) {
      return const VpnCommandFailed();
    }
  }

  @override
  Future<VpnCommandResult> startPool(
    ServerProfile primary,
    List<ServerProfile> candidates,
  ) async {
    // sing-box has no AmneziaWG schema; runtime AmneziaWG is unsupported
    // by libbox on Android (see PROJECT_STATE.md Item 5 & TOOLCHAIN_VERSIONS.md).
    if (primary.config is AmneziaWgOutbound) {
      return const VpnCommandRejectedInvalidConfig();
    }

    _lastUrlTestCandidateIds = const <String>[];
    final serializedCandidates = <Map<String, Object?>>[];
    final submittedIds = <String>[];
    final seenIds = <String>{primary.id};
    ServerProfile effectivePrimary = primary;
    Map<String, Object?>? primaryOutbound =
        _trySerializeRuntimeOutbound(primary);
    if (primaryOutbound != null) {
      serializedCandidates.add(primaryOutbound);
      submittedIds.add(primary.id);
    } else if (candidates.isEmpty) {
      return const VpnCommandRejectedInvalidConfig();
    }

    for (final candidate in candidates) {
      if (serializedCandidates.length >= kMaxUrlTestCandidates) {
        break;
      }
      if (!seenIds.add(candidate.id)) {
        continue;
      }
      final serialized = _trySerializeRuntimeOutbound(candidate);
      if (serialized == null) {
        continue;
      }
      if (primaryOutbound == null) {
        effectivePrimary = candidate;
        primaryOutbound = serialized;
      }
      serializedCandidates.add(serialized);
      submittedIds.add(candidate.id);
    }

    if (primaryOutbound == null) {
      return const VpnCommandRejectedInvalidConfig();
    }

    // Published before the command is issued: the controller maps the winning
    // `proxy-<i>` tag through THIS order, so it must describe exactly the list
    // native re-tags from index 0.
    _lastUrlTestCandidateIds = List<String>.unmodifiable(submittedIds);

    final profileJson = <String, Object?>{
      'id': effectivePrimary.id,
      'name': effectivePrimary.name,
      'outbound': primaryOutbound,
      if (serializedCandidates.length >= 2) 'candidates': serializedCandidates,
      if (_proxySharing.enabled) 'proxySharing': _proxySharing.toJson(),
    };

    try {
      final outcome = await _hostApi.start(profileJson);
      return _mapCommandOutcome(outcome);
    } on Object catch (_) {
      return const VpnCommandFailed();
    }
  }

  Map<String, Object?>? _trySerializeRuntimeOutbound(ServerProfile profile) {
    if (!_isValidRuntimeOutbound(profile.config)) {
      return null;
    }
    try {
      return _outboundSerializer(profile.config);
    } on Object catch (_) {
      return null;
    }
  }

  static bool _isValidRuntimeOutbound(OutboundConfig config) {
    // sing-box has no AmneziaWG schema; runtime AmneziaWG is unsupported
    // by libbox on Android (see PROJECT_STATE.md Item 5 & TOOLCHAIN_VERSIONS.md).
    if (config is AmneziaWgOutbound) {
      return false;
    }
    if (config is ShadowsocksOutbound) {
      return _isValidShadowsocksRuntimeKey(config.method, config.password);
    }
    return true;
  }

  static bool _isValidShadowsocksRuntimeKey(String method, String password) {
    final normalizedMethod = method.trim().toLowerCase();
    if (!normalizedMethod.startsWith('2022-blake3-')) {
      return true;
    }
    final int requiredBytes;
    final bool allowMultiKey;
    switch (normalizedMethod) {
      case '2022-blake3-aes-128-gcm':
        requiredBytes = 16;
        allowMultiKey = true;
      case '2022-blake3-aes-256-gcm':
        requiredBytes = 32;
        allowMultiKey = true;
      case '2022-blake3-chacha20-poly1305':
        requiredBytes = 32;
        allowMultiKey = false;
      default:
        return false;
    }
    if (password.isEmpty) {
      return false;
    }
    final parts = password.split(':');
    if (!allowMultiKey && parts.length > 1) {
      return false;
    }
    for (final part in parts) {
      if (part.isEmpty || part.length % 4 != 0) {
        return false;
      }
      try {
        final decoded = base64Decode(part);
        if (decoded.length != requiredBytes) {
          return false;
        }
      } on FormatException {
        return false;
      }
    }
    return true;
  }

  @override
  Future<VpnCommandResult> stop() async {
    try {
      final outcome = await _hostApi.stop();
      return _mapCommandOutcome(outcome);
    } on Object catch (_) {
      return const VpnCommandFailed();
    }
  }

  @override
  Future<ConnectionState> getStatus() async {
    try {
      final event = await _hostApi.getStatus();
      return _mapNativeState(event);
    } on Object catch (e) {
      return Error(PlatformError('$e'));
    }
  }

  static ConnectionState _mapNativeState(VpnStateEvent event) {
    switch (event.state) {
      case VpnNativeState.idle:
        return const Disconnected();
      case VpnNativeState.preparing:
      case VpnNativeState.starting:
        return const Connecting();
      case VpnNativeState.running:
        return const Connected();
      case VpnNativeState.stopping:
        return const Disconnecting();
      case VpnNativeState.stopped:
        return const Disconnected();
      case VpnNativeState.error:
        final reason = event.errorReason;
        final detail = reason != null && reason.isNotEmpty
            ? reason
            : 'Unknown native error';
        return Error(PlatformError(detail));
      case VpnNativeState.revoked:
        return const Error(PermissionDenied());
    }
  }

  static VpnCommandResult _mapConsentStatus(VpnConsentStatus status) {
    switch (status) {
      case VpnConsentStatus.alreadyGranted:
      case VpnConsentStatus.granted:
        return const VpnCommandAccepted();
      case VpnConsentStatus.denied:
        return const VpnCommandRejectedPermissionDenied();
      case VpnConsentStatus.noActivity:
        return const VpnCommandFailed();
    }
  }

  static VpnCommandResult _mapCommandOutcome(VpnCommandOutcome outcome) {
    switch (outcome) {
      case VpnCommandOutcome.accepted:
        return const VpnCommandAccepted();
      case VpnCommandOutcome.rejectedBusy:
        return const VpnCommandRejectedBusy();
      case VpnCommandOutcome.rejectedInvalidConfig:
        return const VpnCommandRejectedInvalidConfig();
      case VpnCommandOutcome.rejectedPermissionDenied:
        return const VpnCommandRejectedPermissionDenied();
      case VpnCommandOutcome.failed:
        return const VpnCommandFailed();
    }
  }
}
