// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:config_parser/config_parser.dart';
import 'package:core_domain/core_domain.dart';
import 'package:shared_utils/shared_utils.dart' show Ok;
import 'package:test/test.dart';

void main() {
  group('parseHttpProxyUri / parseUri strict https:// proxy rules', () {
    test('parses Phase-1 collector URI with percent-encoded remark', () {
      const uri =
          'https://198.51.100.14:443?allowInsecure=1#%F0%9F%87%A9%F0%9F%87%AA%20Germany%20%C2%B7%20Brick%2001';
      final result = parseUri(uri);
      expect(result.isOk, isTrue);
      final outbound = (result as Ok<OutboundConfig, ConfigParseError>).value;
      expect(outbound, isA<HttpOutbound>());
      final http = outbound as HttpOutbound;
      expect(http.protocol, ProtocolType.http);
      expect(http.server, '198.51.100.14');
      expect(http.serverPort, 443);
      expect(http.tlsEnabled, isTrue);
      expect(http.allowInsecure, isTrue);
      expect(http.serverName, isNull);
      expect(http.username, isNull);
      expect(http.password, isNull);
      expect(parseUriRemark(uri), '🇩🇪 Germany · Brick 01');
      expect(
        parseUriRemark('https://198.51.100.14:443?allowInsecure=1'),
        '198.51.100.14:443',
      );
      expect(
        parseUriRemark('https://[2001:4860:4860::8888]:443?allowInsecure=1'),
        '[2001:4860:4860::8888]:443',
      );
    });

    test(
      'parses case-insensitive allowinsecure / insecure, sni, and user:pass@',
      () {
        final lower = parseUri('https://198.51.100.14:443?allowinsecure=1');
        expect(
          ((lower as Ok<OutboundConfig, ConfigParseError>).value
                  as HttpOutbound)
              .allowInsecure,
          isTrue,
        );

        final insecureTrue = parseUri(
          'https://203.0.113.5:8443/?insecure=true&sni=edge.example.com#Node',
        );
        final h2 =
            (insecureTrue as Ok<OutboundConfig, ConfigParseError>).value
                as HttpOutbound;
        expect(h2.server, '203.0.113.5');
        expect(h2.serverPort, 8443);
        expect(h2.allowInsecure, isTrue);
        expect(h2.serverName, 'edge.example.com');

        final domainWithAuth = parseUri(
          'https://alice:s3cr3t@proxy.example.com:443#AuthDomain',
        );
        final h3 =
            (domainWithAuth as Ok<OutboundConfig, ConfigParseError>).value
                as HttpOutbound;
        expect(h3.server, 'proxy.example.com');
        expect(h3.serverPort, 443);
        expect(h3.allowInsecure, isFalse);
        expect(h3.username, 'alice');
        expect(h3.password, 's3cr3t');

        final publicIpDefault = parseUri('https://198.51.100.9:8443#Default');
        final h4 =
            (publicIpDefault as Ok<OutboundConfig, ConfigParseError>).value
                as HttpOutbound;
        expect(h4.allowInsecure, isFalse);
      },
    );

    test('parses public IPv6 literal and Base64 multi-line subscription', () {
      final ipv6Result = parseUri(
        'https://[2001:4860:4860::8888]:443?allowInsecure=1#V6',
      );
      expect(ipv6Result.isOk, isTrue);
      final v6 =
          (ipv6Result as Ok<OutboundConfig, ConfigParseError>).value
              as HttpOutbound;
      expect(v6.server, '2001:4860:4860::8888');
      expect(v6.serverPort, 443);

      const feedText =
          'https://198.51.100.14:443?allowInsecure=1#%F0%9F%87%A9%F0%9F%87%AA%20DE\n'
          'vless://b831381d-6324-4d53-ad4f-8cda48b30811@203.0.113.10:443#VLESS\n'
          'https://203.0.113.20:8443?insecure=1&sni=edge.example.com#NL\n';
      final b64 = base64.encode(utf8.encode(feedText));
      final subResult = parseSubscription(b64);
      expect(subResult.isOk, isTrue);
      final sub =
          (subResult as Ok<SubscriptionParseResult, ConfigParseError>).value;
      expect(sub.configs, hasLength(3));
      expect(sub.configs[0], isA<HttpOutbound>());
      expect(sub.configs[1], isA<VlessOutbound>());
      expect(sub.configs[2], isA<HttpOutbound>());
    });

    test('rejects plaintext http://, missing ports, and non-root paths', () {
      const rejected = <String>[
        'http://198.51.100.14:80',
        'http://198.51.100.14:8080?allowInsecure=1',
        'https://example.com',
        'https://google.com',
        'https://198.51.100.14',
        'https://example.com:443/page',
        'https://t.me/channel',
        'https://raw.githubusercontent.com/org/repo/main/sub.txt',
        'https://198.51.100.14:443/refs/heads/main/sub.txt',
        'https://example.com:443',
        'https://useronly@example.com:443',
        'https://198.51.100.14:443?allowInsecure=maybe',
      ];
      for (final candidate in rejected) {
        final result = parseUri(candidate);
        expect(
          result.isErr,
          isTrue,
          reason: 'Must reject $candidate to avoid web/sub collision',
        );
      }
    });

    test('rejects private, loopback, CGNAT, link-local, and bogon IPs', () {
      const bogons = <String>[
        'https://127.0.0.1:443?allowInsecure=1',
        'https://10.0.0.1:443?allowInsecure=1',
        'https://172.16.0.1:443?allowInsecure=1',
        'https://192.168.1.1:443?allowInsecure=1',
        'https://100.64.0.1:443?allowInsecure=1',
        'https://169.254.1.1:443?allowInsecure=1',
        'https://0.0.0.0:443?allowInsecure=1',
        'https://[::1]:443?allowInsecure=1',
        'https://[fc00::1]:443?allowInsecure=1',
        'https://[fe80::1]:443?allowInsecure=1',
        'https://[::ffff:127.0.0.1]:443?allowInsecure=1',
      ];
      for (final candidate in bogons) {
        final result = parseUri(candidate);
        expect(
          result.isErr,
          isTrue,
          reason: 'Must reject non-public $candidate',
        );
      }
    });
  });

  group(
    'SingBoxOutboundSerializer & readSingBoxOutboundJson for HttpOutbound',
    () {
      test('serializes to exact sing-box v1.14.4 HTTP + TLS schema', () {
        const insecureIp = HttpOutbound(
          server: '198.51.100.14',
          serverPort: 443,
          allowInsecure: true,
        );
        final out1 = buildSingBoxOutbound(insecureIp, tag: 'proxy-0');
        expect(out1, <String, dynamic>{
          'type': 'http',
          'tag': 'proxy-0',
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
        expect(out1.containsKey('path'), isFalse);

        const authDomain = HttpOutbound(
          server: '203.0.113.5',
          serverPort: 8443,
          allowInsecure: false,
          serverName: 'edge.example.com',
          username: 'alice',
          password: 'secret-password',
          path: '/proxy',
        );
        final out2 = buildSingBoxOutbound(authDomain, tag: 'proxy-1');
        expect(out2['username'], 'alice');
        expect(out2['password'], 'secret-password');
        expect(out2['path'], '/proxy');
        final tls2 = out2['tls'] as Map<String, dynamic>;
        expect(tls2['enabled'], isTrue);
        expect(tls2['server_name'], 'edge.example.com');
        expect(tls2.containsKey('insecure'), isFalse);
      });

      test(
        'readSingBoxOutboundJson round-trips TLS HTTP and rejects plaintext',
        () {
          const original = HttpOutbound(
            server: '198.51.100.14',
            serverPort: 443,
            allowInsecure: true,
            serverName: 'edge.example.com',
            username: 'alice',
            password: 'secret',
            path: '/tunnel',
          );
          final normalized = Map<String, dynamic>.from(original.toJson())
            ..['type'] = 'http';
          final decoded = readSingBoxOutboundJson(normalized);
          expect(decoded.isOk, isTrue);
          expect(
            (decoded as Ok<OutboundConfig, ConfigParseError>).value,
            equals(original),
          );

          final singBoxJson = buildSingBoxOutbound(original);
          final fromSingBox = readSingBoxOutboundJson(singBoxJson);
          expect(fromSingBox.isOk, isTrue);
          expect(
            (fromSingBox as Ok<OutboundConfig, ConfigParseError>).value,
            equals(original),
          );

          final plaintextJson = <String, dynamic>{
            'type': 'http',
            'server': '198.51.100.14',
            'server_port': 8080,
          };
          expect(readSingBoxOutboundJson(plaintextJson).isErr, isTrue);
        },
      );
    },
  );
}
