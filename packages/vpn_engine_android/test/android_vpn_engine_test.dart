// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:core_domain/core_domain.dart';
import 'package:core_vpn_engine/core_vpn_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vpn_engine_android/vpn_engine_android.dart';

class FakeVpnEngineHostApi implements VpnEngineHostApi {
  VpnConsentStatus? prepareResult;
  Object? prepareError;

  VpnCommandOutcome? startResult;
  Object? startError;
  Map<String, Object?>? lastStartPayload;

  VpnCommandOutcome? stopResult;
  Object? stopError;

  VpnCommandOutcome? updateProxySharingResult;
  Object? updateProxySharingError;
  Map<String, Object?>? lastProxySharingPayload;
  int updateProxySharingCalls = 0;

  VpnStateEvent? getStatusResult;
  Object? getStatusError;

  @override
  BinaryMessenger? get pigeonVar_binaryMessenger => null;

  @override
  String get pigeonVar_messageChannelSuffix => '';

  @override
  Future<VpnConsentStatus> prepare() async {
    if (prepareError != null) throw prepareError!;
    return prepareResult ?? VpnConsentStatus.granted;
  }

  @override
  Future<VpnCommandOutcome> start(Map<String, Object?> profileJson) async {
    lastStartPayload = profileJson;
    if (startError != null) throw startError!;
    return startResult ?? VpnCommandOutcome.accepted;
  }

  @override
  Future<VpnCommandOutcome> stop() async {
    if (stopError != null) throw stopError!;
    return stopResult ?? VpnCommandOutcome.accepted;
  }

  @override
  Future<VpnCommandOutcome> updateProxySharing(
    Map<String, Object?> proxySharing,
  ) async {
    updateProxySharingCalls++;
    lastProxySharingPayload = proxySharing;
    if (updateProxySharingError != null) throw updateProxySharingError!;
    return updateProxySharingResult ?? VpnCommandOutcome.accepted;
  }

  @override
  Future<VpnStateEvent> getStatus() async {
    if (getStatusError != null) throw getStatusError!;
    return getStatusResult ?? VpnStateEvent(state: VpnNativeState.idle);
  }
}

void main() {
  late FakeVpnEngineHostApi fakeHostApi;
  late StreamController<VpnStateEvent> stateController;
  late StreamController<TrafficStatsEvent> statsController;
  late AndroidVpnEngine engine;

  final testProfile = ServerProfile(
    id: 'test-profile-uuid',
    name: 'Test Server',
    addedAt: DateTime.utc(2026, 1, 1),
    config: const VlessOutbound(
      server: 'vpn.example.com',
      serverPort: 443,
      uuid: 'a6f9c46d-318a-40a2-9bc8-592fdb28882a',
    ),
  );

  setUp(() {
    fakeHostApi = FakeVpnEngineHostApi();
    stateController = StreamController<VpnStateEvent>.broadcast();
    statsController = StreamController<TrafficStatsEvent>.broadcast();
    engine = AndroidVpnEngine(
      hostApi: fakeHostApi,
      stateEventsStream: stateController.stream,
      trafficStatsEventsStream: statsController.stream,
    );
  });

  tearDown(() async {
    await stateController.close();
    await statsController.close();
  });

  group('prepare()', () {
    test('alreadyGranted maps to VpnCommandAccepted', () async {
      fakeHostApi.prepareResult = VpnConsentStatus.alreadyGranted;
      final result = await engine.prepare();
      expect(result, const VpnCommandAccepted());
    });

    test('granted maps to VpnCommandAccepted', () async {
      fakeHostApi.prepareResult = VpnConsentStatus.granted;
      final result = await engine.prepare();
      expect(result, const VpnCommandAccepted());
    });

    test('denied maps to VpnCommandRejectedPermissionDenied', () async {
      fakeHostApi.prepareResult = VpnConsentStatus.denied;
      final result = await engine.prepare();
      expect(result, const VpnCommandRejectedPermissionDenied());
    });

    test('noActivity maps to VpnCommandFailed', () async {
      fakeHostApi.prepareResult = VpnConsentStatus.noActivity;
      final result = await engine.prepare();
      expect(result, const VpnCommandFailed());
    });

    test('recovers from PlatformException without throwing', () async {
      fakeHostApi.prepareError = PlatformException(
        code: 'FAILED',
        message: 'Platform failure',
      );
      final result = await engine.prepare();
      expect(result, const VpnCommandFailed());
    });
  });

  group('start(ServerProfile)', () {
    test('serializes ServerProfile and passes payload to hostApi', () async {
      fakeHostApi.startResult = VpnCommandOutcome.accepted;
      final result = await engine.start(testProfile);
      expect(result, const VpnCommandAccepted());
      expect(fakeHostApi.lastStartPayload, isNotNull);
      final payload = fakeHostApi.lastStartPayload!;
      expect(payload['id'], 'test-profile-uuid');
      expect(payload['name'], 'Test Server');
      final outbound = payload['outbound'] as Map<String, dynamic>?;
      expect(outbound, isNotNull);
      expect(outbound!['type'], 'vless');
      expect(outbound['server'], 'vpn.example.com');
      expect(outbound['server_port'], 443);
      expect(outbound['uuid'], 'a6f9c46d-318a-40a2-9bc8-592fdb28882a');
    });

    test('maps all 5 VpnCommandOutcome values 1:1', () async {
      final expectations = <VpnCommandOutcome, VpnCommandResult>{
        VpnCommandOutcome.accepted: const VpnCommandAccepted(),
        VpnCommandOutcome.rejectedBusy: const VpnCommandRejectedBusy(),
        VpnCommandOutcome.rejectedInvalidConfig:
            const VpnCommandRejectedInvalidConfig(),
        VpnCommandOutcome.rejectedPermissionDenied:
            const VpnCommandRejectedPermissionDenied(),
        VpnCommandOutcome.failed: const VpnCommandFailed(),
      };

      for (final entry in expectations.entries) {
        fakeHostApi.startResult = entry.key;
        final result = await engine.start(testProfile);
        expect(result, entry.value);
      }
    });

    test('returns VpnCommandRejectedInvalidConfig on serializer error',
        () async {
      final failingEngine = AndroidVpnEngine(
        hostApi: fakeHostApi,
        stateEventsStream: stateController.stream,
        trafficStatsEventsStream: statsController.stream,
        outboundSerializer: (config) =>
            throw UnsupportedError('Unsupported outbound protocol'),
      );

      final result = await failingEngine.start(testProfile);
      expect(result, const VpnCommandRejectedInvalidConfig());
      expect(fakeHostApi.lastStartPayload, isNull);
    });

    test('returns VpnCommandFailed when hostApi throws', () async {
      fakeHostApi.startError = PlatformException(
        code: 'CHANNEL_ERR',
        message: 'Host crashed',
      );
      final result = await engine.start(testProfile);
      expect(result, const VpnCommandFailed());
    });

    test('rejects runtime-unsupported AmneziaWgOutbound using real serializer',
        () async {
      final awgProfile = ServerProfile(
        id: 'awg-profile-uuid',
        name: 'AWG Server',
        addedAt: DateTime.utc(2026, 1, 1),
        config: AmneziaWgOutbound(
          server: 'vpn.example.com',
          serverPort: 51820,
          privateKey: 'PLACEHOLDER-PRIVATE-KEY',
          peerPublicKey: 'PLACEHOLDER-PUBLIC-KEY',
          localAddresses: const ['10.0.0.2/32'],
          jc: 4,
          h1: 100,
        ),
      );

      final result = await engine.start(awgProfile);
      expect(result, const VpnCommandRejectedInvalidConfig());
      expect(fakeHostApi.lastStartPayload, isNull);
    });
  });

  group('stop()', () {
    test('maps all 5 VpnCommandOutcome values 1:1', () async {
      final expectations = <VpnCommandOutcome, VpnCommandResult>{
        VpnCommandOutcome.accepted: const VpnCommandAccepted(),
        VpnCommandOutcome.rejectedBusy: const VpnCommandRejectedBusy(),
        VpnCommandOutcome.rejectedInvalidConfig:
            const VpnCommandRejectedInvalidConfig(),
        VpnCommandOutcome.rejectedPermissionDenied:
            const VpnCommandRejectedPermissionDenied(),
        VpnCommandOutcome.failed: const VpnCommandFailed(),
      };

      for (final entry in expectations.entries) {
        fakeHostApi.stopResult = entry.key;
        final result = await engine.stop();
        expect(result, entry.value);
      }
    });

    test('returns VpnCommandFailed when hostApi throws', () async {
      fakeHostApi.stopError = PlatformException(
        code: 'STOP_ERR',
        message: 'Stop failed',
      );
      final result = await engine.stop();
      expect(result, const VpnCommandFailed());
    });
  });

  group('getStatus()', () {
    test('maps all 8 VpnNativeState values to ConnectionState', () async {
      final expectations = <VpnNativeState, ConnectionState>{
        VpnNativeState.idle: const Disconnected(),
        VpnNativeState.preparing: const Connecting(),
        VpnNativeState.starting: const Connecting(),
        VpnNativeState.running: const Connected(),
        VpnNativeState.stopping: const Disconnecting(),
        VpnNativeState.stopped: const Disconnected(),
        VpnNativeState.error: const Error(PlatformError('Native crash')),
        VpnNativeState.revoked: const Error(PermissionDenied()),
      };

      for (final entry in expectations.entries) {
        fakeHostApi.getStatusResult = VpnStateEvent(
          state: entry.key,
          errorReason:
              entry.key == VpnNativeState.error ? 'Native crash' : null,
        );
        final state = await engine.getStatus();
        expect(state, entry.value);
      }
    });

    test('null or empty errorReason produces non-null fallback detail',
        () async {
      fakeHostApi.getStatusResult = VpnStateEvent(
        state: VpnNativeState.error,
        errorReason: null,
      );
      final nullReasonState = await engine.getStatus();
      expect(
        nullReasonState,
        const Error(PlatformError('Unknown native error')),
      );

      fakeHostApi.getStatusResult = VpnStateEvent(
        state: VpnNativeState.error,
        errorReason: '',
      );
      final emptyReasonState = await engine.getStatus();
      expect(
        emptyReasonState,
        const Error(PlatformError('Unknown native error')),
      );
    });

    test('returns Error(PlatformError) when hostApi throws', () async {
      fakeHostApi.getStatusError = PlatformException(
        code: 'STATUS_ERR',
        message: 'IPC dead',
      );
      final state = await engine.getStatus();
      expect(
        state,
        isA<Error>().having(
          (e) => (e.reason as PlatformError).detail,
          'detail',
          contains('STATUS_ERR'),
        ),
      );
    });
  });

  group('connectionState stream', () {
    test('forwards transitions and deduplicates consecutive duplicate states',
        () async {
      final emitted = <ConnectionState>[];
      final sub = engine.connectionState.listen(emitted.add);

      stateController
        ..add(VpnStateEvent(state: VpnNativeState.idle))
        ..add(VpnStateEvent(state: VpnNativeState.preparing))
        ..add(VpnStateEvent(state: VpnNativeState.starting))
        ..add(VpnStateEvent(state: VpnNativeState.running))
        ..add(VpnStateEvent(state: VpnNativeState.stopping))
        ..add(VpnStateEvent(state: VpnNativeState.stopped))
        ..add(VpnStateEvent(state: VpnNativeState.idle))
        ..add(
          VpnStateEvent(
            state: VpnNativeState.error,
            errorReason: 'Handshake timeout',
          ),
        )
        ..add(VpnStateEvent(state: VpnNativeState.revoked));

      await pumpEventQueue();

      expect(emitted, const <ConnectionState>[
        Disconnected(),
        Connecting(),
        Connected(),
        Disconnecting(),
        Disconnected(),
        Error(PlatformError('Handshake timeout')),
        Error(PermissionDenied()),
      ]);

      await sub.cancel();
    });

    test('converts stream error to Error(PlatformError) without uncaught error',
        () async {
      final emitted = <ConnectionState>[];
      final sub = engine.connectionState.listen(emitted.add);

      stateController.addError(
        PlatformException(code: 'STREAM_ERR', message: 'Channel terminated'),
      );

      await pumpEventQueue();

      expect(emitted, hasLength(1));
      expect(
        emitted.first,
        isA<Error>().having(
          (e) => (e.reason as PlatformError).detail,
          'detail',
          contains('STREAM_ERR'),
        ),
      );

      await sub.cancel();
    });
  });

  group('trafficStats stream & Invariant 2', () {
    test('maps valid TrafficStatsEvent to TrafficStats', () async {
      final emitted = <TrafficStats>[];
      final sub = engine.trafficStats.listen(emitted.add);

      statsController.add(
        TrafficStatsEvent(
          txBytes: 1024,
          rxBytes: 2048,
          epochMillis: 1700000000000,
        ),
      );

      await pumpEventQueue();

      expect(emitted, <TrafficStats>[
        TrafficStats(
          txBytes: 1024,
          rxBytes: 2048,
          timestamp: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        ),
      ]);

      await sub.cancel();
    });

    test('filters out negative values and absorbs stream errors cleanly',
        () async {
      final emittedStats = <TrafficStats>[];
      final emittedState = <ConnectionState>[];

      final subStats = engine.trafficStats.listen(emittedStats.add);
      final subState = engine.connectionState.listen(emittedState.add);

      statsController.add(
        TrafficStatsEvent(
          txBytes: -1,
          rxBytes: 100,
          epochMillis: 1700000000000,
        ),
      );
      statsController.addError(Exception('Corrupt stats stream'));
      statsController.add(
        TrafficStatsEvent(
          txBytes: 500,
          rxBytes: 1000,
          epochMillis: 1700000001000,
        ),
      );

      stateController.add(VpnStateEvent(state: VpnNativeState.running));

      await pumpEventQueue();

      expect(emittedStats, <TrafficStats>[
        TrafficStats(
          txBytes: 500,
          rxBytes: 1000,
          timestamp: DateTime.fromMillisecondsSinceEpoch(1700000001000),
        ),
      ]);

      expect(emittedState, const <ConnectionState>[Connected()]);

      await subStats.cancel();
      await subState.cancel();
    });
  });

  group('logEvents', () {
    test('emits engine log events from injected stream', () async {
      final logController = StreamController<String>.broadcast();
      final localEngine = AndroidVpnEngine(
        hostApi: fakeHostApi,
        stateEventsStream: stateController.stream,
        trafficStatsEventsStream: statsController.stream,
        logEventsStream: logController.stream,
      );

      final received = <String>[];
      final sub = localEngine.logEvents.listen(received.add);

      logController.add('libbox: starting inbound');
      logController.add('libbox: tun opened');
      await pumpEventQueue();

      expect(received, [
        'libbox: starting inbound',
        'libbox: tun opened',
      ]);

      await sub.cancel();
      await logController.close();
    });
  });

  group('startPool()', () {
    ServerProfile makeProfile(
      String id, {
      String server = 'vpn.example.com',
      int port = 443,
      OutboundConfig? config,
    }) {
      return ServerProfile(
        id: id,
        name: 'Server $id',
        addedAt: DateTime.utc(2026, 1, 1),
        config: config ??
            VlessOutbound(
              server: server,
              serverPort: port,
              uuid: 'a6f9c46d-318a-40a2-9bc8-592fdb28882a',
            ),
      );
    }

    test('implements PoolVpnEngine', () {
      expect(engine, isA<PoolVpnEngine>());
    });

    test('rejects AmneziaWgOutbound primary immediately', () async {
      final awgPrimary = makeProfile(
        'awg-1',
        config: AmneziaWgOutbound(
          server: 'vpn.example.com',
          serverPort: 51820,
          privateKey: 'PLACEHOLDER-PRIVATE-KEY',
          peerPublicKey: 'PLACEHOLDER-PUBLIC-KEY',
          localAddresses: const ['10.0.0.2/32'],
          jc: 4,
          h1: 100,
        ),
      );

      final result =
          await engine.startPool(awgPrimary, [awgPrimary, testProfile]);
      expect(result, const VpnCommandRejectedInvalidConfig());
      expect(fakeHostApi.lastStartPayload, isNull);
    });

    test(
      'caps at 10 candidates, puts primary first, deduplicates by id, and skips AmneziaWG',
      () async {
        final awgCandidate = makeProfile(
          'awg-cand',
          config: AmneziaWgOutbound(
            server: 'vpn.example.com',
            serverPort: 51820,
            privateKey: 'PLACEHOLDER-PRIVATE-KEY',
            peerPublicKey: 'PLACEHOLDER-PUBLIC-KEY',
            localAddresses: const ['10.0.0.2/32'],
            jc: 4,
            h1: 100,
          ),
        );
        final ssBackup = makeProfile(
          'ss-1',
          config: const ShadowsocksOutbound(
            server: 'ss.example.com',
            serverPort: 8388,
            method: '2022-blake3-aes-128-gcm',
            password: 'AAAAAAAAAAAAAAAAAAAAAA==',
          ),
        );
        final allCandidates = <ServerProfile>[
          awgCandidate,
          ssBackup,
          testProfile, // duplicate of primary should be deduplicated
          for (var i = 2; i <= 15; i++) makeProfile('node-$i', port: 4430 + i),
        ];

        final result = await engine.startPool(testProfile, allCandidates);
        expect(result, const VpnCommandAccepted());

        final payload = fakeHostApi.lastStartPayload!;
        expect(payload['id'], testProfile.id);
        expect(payload['name'], testProfile.name);
        expect(payload['outbound'], isA<Map<String, Object?>>());

        final candidates = payload['candidates'] as List<Map<String, Object?>>;
        expect(candidates, hasLength(AndroidVpnEngine.kMaxUrlTestCandidates));
        expect(candidates.first['server'], 'vpn.example.com');
        expect(candidates[1]['type'], 'shadowsocks');
        expect(candidates[1]['server'], 'ss.example.com');
      },
    );

    test(
      'drops individual failing candidate serializers without failing healthy pool',
      () async {
        final selectiveEngine = AndroidVpnEngine(
          hostApi: fakeHostApi,
          stateEventsStream: stateController.stream,
          trafficStatsEventsStream: statsController.stream,
          outboundSerializer: (config) {
            if (config.server == 'bad.example.com') {
              throw UnsupportedError('broken candidate');
            }
            return {'type': config.protocol.scheme, 'server': config.server};
          },
        );
        final broken = makeProfile('broken', server: 'bad.example.com');
        final healthy = makeProfile('healthy', server: 'good.example.com');

        final result = await selectiveEngine.startPool(
          testProfile,
          [testProfile, broken, healthy],
        );
        expect(result, const VpnCommandAccepted());
        final candidates = fakeHostApi.lastStartPayload!['candidates']
            as List<Map<String, Object?>>;
        expect(candidates, hasLength(2));
        expect(candidates[0]['server'], 'vpn.example.com');
        expect(candidates[1]['server'], 'good.example.com');
      },
    );

    test(
      'falls back cleanly to single-outbound payload when fewer than 2 valid candidates remain',
      () async {
        final awgOnly = makeProfile(
          'awg-only',
          config: AmneziaWgOutbound(
            server: 'vpn.example.com',
            serverPort: 51820,
            privateKey: 'PLACEHOLDER-PRIVATE-KEY',
            peerPublicKey: 'PLACEHOLDER-PUBLIC-KEY',
            localAddresses: const ['10.0.0.2/32'],
            jc: 4,
            h1: 100,
          ),
        );

        final result =
            await engine.startPool(testProfile, [testProfile, awgOnly]);
        expect(result, const VpnCommandAccepted());
        final payload = fakeHostApi.lastStartPayload!;
        expect(payload.containsKey('candidates'), isFalse);
        expect(payload['outbound'], isNotNull);
      },
    );

    test('returns VpnCommandFailed when hostApi throws', () async {
      fakeHostApi.startError = PlatformException(
        code: 'POOL_ERR',
        message: 'Failed',
      );
      final result = await engine.startPool(
        testProfile,
        [testProfile, makeProfile('n2')],
      );
      expect(result, const VpnCommandFailed());
    });
  });

  group('Shadowsocks-2022 key guard', () {
    ServerProfile makeSsProfile(
      String id, {
      required String method,
      required String password,
      String server = 'ss.example.com',
    }) {
      return ServerProfile(
        id: id,
        name: 'Server $id',
        addedAt: DateTime.utc(2026, 1, 1),
        config: ShadowsocksOutbound(
          server: server,
          serverPort: 8388,
          method: method,
          password: password,
        ),
      );
    }

    test('start() rejects invalid Shadowsocks-2022 keys immediately', () async {
      final invalidCases = <ServerProfile>[
        makeSsProfile(
          'bad-43',
          method: '2022-blake3-aes-256-gcm',
          password: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        ),
        makeSsProfile(
          'bad-len',
          method: '2022-blake3-aes-256-gcm',
          password: 'AAAAAAAAAAAAAAAAAAAAAA==',
        ),
        makeSsProfile(
          'bad-urlsafe',
          method: '2022-blake3-aes-128-gcm',
          password: 'AAAAAAAAAAAAAAAAAAAAA-_=',
        ),
        makeSsProfile(
          'bad-chacha-eih',
          method: '2022-blake3-chacha20-poly1305',
          password:
              'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=:AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=',
        ),
        makeSsProfile(
          'bad-empty',
          method: '2022-blake3-aes-128-gcm',
          password: '',
        ),
      ];

      for (final profile in invalidCases) {
        final result = await engine.start(profile);
        expect(
          result,
          const VpnCommandRejectedInvalidConfig(),
          reason: 'Expected rejection for ${profile.id}',
        );
        expect(fakeHostApi.lastStartPayload, isNull);
      }
    });

    test('start() allows valid SS-2022 keys and legacy Shadowsocks methods',
        () async {
      final validCases = <ServerProfile>[
        makeSsProfile(
          'valid-128',
          method: '2022-blake3-aes-128-gcm',
          password: 'AAAAAAAAAAAAAAAAAAAAAA==',
        ),
        makeSsProfile(
          'valid-128-eih',
          method: '2022-blake3-aes-128-gcm',
          password: 'AAAAAAAAAAAAAAAAAAAAAA==:AQEBAQEBAQEBAQEBAQEBAQ==',
        ),
        makeSsProfile(
          'valid-256',
          method: '2022-blake3-aes-256-gcm',
          password: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
        ),
        makeSsProfile(
          'valid-chacha',
          method: '2022-blake3-chacha20-poly1305',
          password: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
        ),
        makeSsProfile(
          'valid-legacy',
          method: 'aes-256-gcm',
          password: 'legacy-non-base64-password',
        ),
      ];

      for (final profile in validCases) {
        final result = await engine.start(profile);
        expect(
          result,
          const VpnCommandAccepted(),
          reason: 'Expected acceptance for ${profile.id}',
        );
      }
    });

    test(
      'startPool() drops invalid SS-2022 candidate and promotes valid backup if primary is invalid',
      () async {
        final brokenSs08 = makeSsProfile(
          'sg-08',
          method: '2022-blake3-aes-256-gcm',
          password: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          server: 'bad-sg08.example.com',
        );
        final healthySg01 = makeSsProfile(
          'sg-01',
          method: '2022-blake3-aes-256-gcm',
          password: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
          server: 'good-sg01.example.com',
        );

        final result = await engine.startPool(
          brokenSs08,
          [brokenSs08, healthySg01, testProfile],
        );
        expect(result, const VpnCommandAccepted());
        final payload = fakeHostApi.lastStartPayload!;
        expect(payload['id'], 'sg-01');
        final candidates = payload['candidates'] as List<Map<String, Object?>>;
        expect(candidates, hasLength(2));
        expect(candidates[0]['server'], 'good-sg01.example.com');
        expect(candidates[1]['server'], 'vpn.example.com');
        expect(
          engine.lastUrlTestCandidateIds,
          equals(<String>['sg-01', testProfile.id]),
          reason: 'the published order must match the promoted, filtered '
              'list that native tags from proxy-0',
        );
      },
    );

    test(
      'start() clears the pool order published by a previous startPool()',
      () async {
        final poolResult = await engine.startPool(testProfile, [testProfile]);
        expect(poolResult, const VpnCommandAccepted());
        expect(
            engine.lastUrlTestCandidateIds, equals(<String>[testProfile.id]));

        final singleResult = await engine.start(testProfile);
        expect(singleResult, const VpnCommandAccepted());
        expect(
          engine.lastUrlTestCandidateIds,
          isEmpty,
          reason: 'a single-outbound session has no proxy-<i> tags to map',
        );
      },
    );

    test(
      'startPool() rejects when all SS-2022 candidates are invalid',
      () async {
        final bad1 = makeSsProfile(
          'bad-1',
          method: '2022-blake3-aes-256-gcm',
          password: 'not-base64',
        );
        final bad2 = makeSsProfile(
          'bad-2',
          method: '2022-blake3-aes-128-gcm',
          password: 'short',
        );

        final result = await engine.startPool(bad1, [bad1, bad2]);
        expect(result, const VpnCommandRejectedInvalidConfig());
        expect(fakeHostApi.lastStartPayload, isNull);
      },
    );
  });

  group('HttpOutbound serialization & pool handling', () {
    test(
      'start() serializes HttpOutbound to sing-box HTTP+TLS JSON with and without auth/insecure',
      () async {
        final insecureIp = ServerProfile(
          id: 'http-de-1',
          name: 'DE Brick 01',
          addedAt: DateTime.utc(2026, 12, 1),
          config: const HttpOutbound(
            server: '198.51.100.14',
            serverPort: 443,
            allowInsecure: true,
          ),
        );

        final res1 = await engine.start(insecureIp);
        expect(res1, const VpnCommandAccepted());
        expect(engine.lastUrlTestCandidateIds, isEmpty);
        final out1 =
            fakeHostApi.lastStartPayload!['outbound'] as Map<String, dynamic>;
        expect(out1, <String, dynamic>{
          'type': 'http',
          'server': '198.51.100.14',
          'server_port': 443,
          'connect_timeout': '4s',
          'tls': <String, dynamic>{
            'enabled': true,
            'server_name': '198.51.100.14',
            'insecure': true,
          },
        });
        expect(out1.containsKey('username'), isFalse);
        expect(out1.containsKey('password'), isFalse);

        final authVerified = ServerProfile(
          id: 'http-nl-2',
          name: 'NL Auth 02',
          addedAt: DateTime.utc(2026, 12, 1),
          config: const HttpOutbound(
            server: '203.0.113.20',
            serverPort: 8443,
            allowInsecure: false,
            serverName: 'edge.example.com',
            username: 'proxyuser',
            password: 'proxypassword',
          ),
        );

        final res2 = await engine.start(authVerified);
        expect(res2, const VpnCommandAccepted());
        final out2 =
            fakeHostApi.lastStartPayload!['outbound'] as Map<String, dynamic>;
        expect(out2['type'], 'http');
        expect(out2['username'], 'proxyuser');
        expect(out2['password'], 'proxypassword');
        final tls2 = out2['tls'] as Map<String, dynamic>;
        expect(tls2['enabled'], isTrue);
        expect(tls2['server_name'], 'edge.example.com');
        expect(tls2.containsKey('insecure'), isFalse);
      },
    );

    test(
      'startPool() accepts HttpOutbound candidates and preserves lastUrlTestCandidateIds order',
      () async {
        final httpPrimary = ServerProfile(
          id: 'http-1',
          name: 'DE Brick 01',
          addedAt: DateTime.utc(2026, 12, 1),
          config: const HttpOutbound(
            server: '198.51.100.14',
            serverPort: 443,
            allowInsecure: true,
          ),
        );
        final httpBackup = ServerProfile(
          id: 'http-2',
          name: 'NL Brick 02',
          addedAt: DateTime.utc(2026, 12, 1),
          config: const HttpOutbound(
            server: '203.0.113.20',
            serverPort: 8443,
            serverName: 'edge.example.com',
          ),
        );

        final result = await engine.startPool(
          httpPrimary,
          [httpPrimary, testProfile, httpBackup],
        );
        expect(result, const VpnCommandAccepted());
        expect(
          engine.lastUrlTestCandidateIds,
          equals(<String>['http-1', testProfile.id, 'http-2']),
        );

        final payload = fakeHostApi.lastStartPayload!;
        final candidates = payload['candidates'] as List<Map<String, Object?>>;
        expect(candidates, hasLength(3));
        expect(candidates[0]['type'], 'http');
        expect(candidates[0]['server'], '198.51.100.14');
        expect(candidates[1]['type'], 'vless');
        expect(candidates[2]['type'], 'http');
        expect(candidates[2]['server'], '203.0.113.20');
      },
    );
  });

  group('proxy sharing', () {
    const lanConfig = ProxySharingConfig(
      enabled: true,
      port: 10808,
      allowLan: true,
      username: 'brick',
      password: 'k7Xm2Qp9',
    );

    test('setProxySharing forwards the wire map and accepts on accepted',
        () async {
      final ok = await engine.setProxySharing(lanConfig);
      expect(ok, isTrue);
      expect(fakeHostApi.updateProxySharingCalls, 1);
      expect(fakeHostApi.lastProxySharingPayload, <String, Object?>{
        'enabled': true,
        'port': 10808,
        'allowLan': true,
        'requireAuth': true,
        'username': 'brick',
        'password': 'k7Xm2Qp9',
      });
      expect(engine.proxySharing.port, 10808);
    });

    test('setProxySharing forwards requireAuth false for open LAN sharing',
        () async {
      const openConfig = ProxySharingConfig(
        enabled: true,
        port: 10808,
        allowLan: true,
        requireAuth: false,
        username: 'brick',
        password: 'k7Xm2Qp9',
      );
      final ok = await engine.setProxySharing(openConfig);
      expect(ok, isTrue);
      expect(fakeHostApi.lastProxySharingPayload, <String, Object?>{
        'enabled': true,
        'port': 10808,
        'allowLan': true,
        'requireAuth': false,
        'username': 'brick',
        'password': 'k7Xm2Qp9',
      });
      expect(engine.proxySharing.requireAuth, isFalse);
      expect(engine.proxySharing.exposesLan, isTrue);
    });

    test('setProxySharing returns false when native rejects the reload',
        () async {
      fakeHostApi.updateProxySharingResult = VpnCommandOutcome.failed;
      final ok = await engine.setProxySharing(lanConfig);
      expect(ok, isFalse);
    });

    test('setProxySharing returns false on a platform exception', () async {
      fakeHostApi.updateProxySharingError = PlatformException(
        code: 'FAILED',
      );
      final ok = await engine.setProxySharing(lanConfig);
      expect(ok, isFalse);
    });

    test('start() carries proxySharing only while enabled', () async {
      await engine.start(testProfile);
      expect(
        fakeHostApi.lastStartPayload!.containsKey('proxySharing'),
        isFalse,
      );

      await engine.setProxySharing(lanConfig);
      await engine.start(testProfile);
      final payload = fakeHostApi.lastStartPayload!;
      expect(payload['proxySharing'], <String, Object?>{
        'enabled': true,
        'port': 10808,
        'allowLan': true,
        'requireAuth': true,
        'username': 'brick',
        'password': 'k7Xm2Qp9',
      });

      await engine.setProxySharing(
        const ProxySharingConfig(enabled: false, port: 10808),
      );
      await engine.start(testProfile);
      expect(
        fakeHostApi.lastStartPayload!.containsKey('proxySharing'),
        isFalse,
      );
    });

    test('startPool() carries proxySharing while enabled', () async {
      await engine.setProxySharing(
        const ProxySharingConfig(enabled: true, port: 10809),
      );
      final result = await engine.startPool(
        testProfile,
        [testProfile, testProfile],
      );
      expect(result, const VpnCommandAccepted());
      final payload = fakeHostApi.lastStartPayload!;
      expect(payload['proxySharing'], <String, Object?>{
        'enabled': true,
        'port': 10809,
        'allowLan': false,
        'requireAuth': true,
      });
    });
  });
}
