// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core_vpn_engine/core_vpn_engine.dart';
import 'package:test/test.dart';

void main() {
  group('ProxySharingConfig', () {
    test('defaults to loopback-only, disabled and auth required', () {
      const config = ProxySharingConfig();
      expect(config.enabled, isFalse);
      expect(config.port, ProxySharingConfig.defaultPort);
      expect(config.allowLan, isFalse);
      expect(config.requireAuth, isTrue);
      expect(config.exposesLan, isFalse);
      expect(config.exposesLanWithAuth, isFalse);
    });

    test('LAN exposure requires credentials while auth is on', () {
      const lan = ProxySharingConfig(
        enabled: true,
        allowLan: true,
        username: 'brick',
        password: 'k7Xm2Qp9',
      );
      expect(lan.exposesLan, isTrue);
      expect(lan.exposesLanWithAuth, isTrue);

      const noPassword = ProxySharingConfig(
        enabled: true,
        allowLan: true,
        username: 'brick',
      );
      expect(noPassword.exposesLan, isFalse);
      expect(noPassword.exposesLanWithAuth, isFalse);
    });

    test('LAN exposure works without credentials once auth is off', () {
      const open = ProxySharingConfig(
        enabled: true,
        allowLan: true,
        requireAuth: false,
      );
      expect(open.exposesLan, isTrue);
      expect(open.exposesLanWithAuth, isFalse);

      const openWithCreds = ProxySharingConfig(
        enabled: true,
        allowLan: true,
        requireAuth: false,
        username: 'brick',
        password: 'k7Xm2Qp9',
      );
      expect(openWithCreds.exposesLan, isTrue);
      expect(openWithCreds.exposesLanWithAuth, isFalse);
    });

    test('toJson carries requireAuth and omits blank credentials', () {
      const config = ProxySharingConfig(
        enabled: true,
        port: 10809,
        allowLan: true,
        requireAuth: false,
        username: 'amir',
      );
      expect(config.toJson(), <String, Object?>{
        'enabled': true,
        'port': 10809,
        'allowLan': true,
        'requireAuth': false,
        'username': 'amir',
      });

      const defaults = ProxySharingConfig(enabled: true);
      expect(defaults.toJson(), <String, Object?>{
        'enabled': true,
        'port': ProxySharingConfig.defaultPort,
        'allowLan': false,
        'requireAuth': true,
      });
    });
  });
}
