// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/data/services/update_manifest_fetcher.dart';
import 'package:mobile/features/updater/data/services/updater_http_transport.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

import 'fake_updater_transport.dart';
import 'updater_test_fixtures.dart';

void main() {
  final manifestUrls = resolveUpdaterManifestUrls();
  final validJson = testManifestString();

  Future<Result<UpdateManifest, UpdateManifestFetchFailure>> fetchWith(
    FakeUpdaterTransport transport, {
    String repo = kUpdaterRepo,
    Duration timeout = const Duration(seconds: 2),
  }) {
    return UpdateManifestFetcher(
      transport: transport,
      repo: repo,
      timeout: timeout,
    ).fetch();
  }

  group('manifest fetcher happy paths', () {
    test(
      'fetches the first mirror with bounded headers and no query',
      () async {
        final transport = FakeUpdaterTransport(
          (uri, headers) async => fakeResponse(body: validJson),
        );
        final result = await fetchWith(transport);

        expect(result, isA<Ok<UpdateManifest, UpdateManifestFetchFailure>>());
        final manifest =
            (result as Ok<UpdateManifest, UpdateManifestFetchFailure>).value;
        expect(manifest.version, testVersion);
        expect(transport.requests, equals(<Uri>[manifestUrls.first]));
        expect(transport.requests.first.hasQuery, isFalse);
        final headers = transport.requestHeaders.single;
        expect(headers['user-agent'], kUpdaterUserAgent);
        expect(headers['accept'], 'application/json');
        expect(headers['accept-encoding'], 'identity');
      },
    );

    test(
      'fails over on network errors, status errors, and bad manifests',
      () async {
        final transport = FakeUpdaterTransport((uri, headers) async {
          if (uri == manifestUrls[0]) {
            throw StateError('https://secret.example/token failed');
          }
          if (uri == manifestUrls[1]) {
            return fakeResponse(statusCode: 404, body: 'not found');
          }
          return fakeResponse(body: validJson);
        });
        final result = await fetchWith(transport);
        expect(result.isOk, isTrue);
        expect(transport.requests, equals(manifestUrls));
      },
    );

    test('falls through a mirror serving a tampered manifest', () async {
      final transport = FakeUpdaterTransport((uri, headers) async {
        if (uri == manifestUrls[0]) {
          return fakeResponse(body: testManifestString(schema: 2));
        }
        return fakeResponse(body: validJson);
      });
      final result = await fetchWith(transport);
      expect(result.isOk, isTrue);
      expect(transport.requests, equals(manifestUrls.take(2).toList()));
    });

    test('accepts a UTF-8 BOM and exactly 64 KiB body', () async {
      final base = utf8.encode(validJson);
      final padding = kUpdateManifestMaxBytes - base.length;
      expect(padding, greaterThan(0));
      final padded = Uint8List.fromList(<int>[
        0xEF,
        0xBB,
        0xBF,
        ...base,
        ...List<int>.filled(padding - 3, 0x20),
      ]);
      expect(padded.length, kUpdateManifestMaxBytes);
      final transport = FakeUpdaterTransport(
        (uri, headers) async =>
            fakeResponse(stream: Stream<List<int>>.value(padded)),
      );
      final result = await fetchWith(transport);
      expect(result.isOk, isTrue);
    });

    test('follows relative and allowlisted signed redirects', () async {
      var calls = 0;
      final transport = FakeUpdaterTransport((uri, headers) async {
        calls++;
        if (calls == 1) {
          return fakeRedirect('/relocated/update.json');
        }
        if (calls == 2) {
          expect(
            uri.toString(),
            'https://raw.githubusercontent.com/relocated/update.json',
          );
          return fakeRedirect(
            'https://objects.githubusercontent.com/signed/update.json?token=abc',
            statusCode: 301,
          );
        }
        expect(uri.host, 'objects.githubusercontent.com');
        expect(uri.queryParameters['token'], 'abc');
        return fakeResponse(body: validJson);
      });
      final result = await fetchWith(transport);
      expect(result.isOk, isTrue);
      expect(transport.requests.length, 3);
    });

    test('allows three redirects and rejects a fourth', () async {
      var redirectsLeft = 3;
      final transport = FakeUpdaterTransport((uri, headers) async {
        if (redirectsLeft > 0) {
          redirectsLeft--;
          return fakeRedirect('/hop$redirectsLeft');
        }
        return fakeResponse(body: validJson);
      });
      expect((await fetchWith(transport)).isOk, isTrue);

      final looping = FakeUpdaterTransport(
        (uri, headers) async => fakeRedirect('/again'),
      );
      final result = await fetchWith(looping);
      expect(result.isErr, isTrue);
      expect(
        (result as Err<UpdateManifest, UpdateManifestFetchFailure>)
            .error
            .reason,
        UpdateManifestFetchFailureReason.tooManyRedirects,
      );
      expect(
        looping.requests.length,
        manifestUrls.length * (kUpdaterMaxRedirects + 1),
      );
    });
  });

  group('manifest fetcher hostile responses', () {
    test('rejects HTTPS downgrade and disallowed redirect hosts', () async {
      for (final location in <String?>[
        'http://github.com/Ajorvpn/brick/updates/update.json',
        'http://objects.githubusercontent.com/x',
        'https://evil.example/update.json',
        'https://user:pass@github.com/x',
        'https://github.com:8443/x',
        'https://github.com/x#frag',
        null,
        '',
      ]) {
        final transport = FakeUpdaterTransport((uri, headers) async {
          if (uri == manifestUrls.first) {
            return fakeRedirect(location);
          }
          return fakeResponse(body: validJson);
        });
        final result = await fetchWith(transport);
        // First mirror fails; second succeeds.
        expect(result.isOk, isTrue, reason: 'location=$location');
        expect(
          transport.requests.take(2),
          equals(<Uri>[manifestUrls[0], manifestUrls[1]]),
          reason: 'location=$location',
        );
      }
    });

    test('reports invalidRedirect when every mirror redirects badly', () async {
      final transport = FakeUpdaterTransport(
        (uri, headers) async => fakeRedirect('https://evil.example/x'),
      );
      final result = await fetchWith(transport);
      expect(
        (result as Err<UpdateManifest, UpdateManifestFetchFailure>)
            .error
            .reason,
        UpdateManifestFetchFailureReason.invalidRedirect,
      );
      expect(transport.requests, equals(manifestUrls));
    });

    test('cancels redirect response bodies', () async {
      final redirectBody = ControllableBody();
      var calls = 0;
      final transport = FakeUpdaterTransport((uri, headers) async {
        calls++;
        if (calls == 1) {
          return fakeResponse(
            statusCode: 302,
            headers: <String, String>{'location': '/next'},
            stream: redirectBody.stream,
          );
        }
        return fakeResponse(body: validJson);
      });
      final result = await fetchWith(transport);
      expect(result.isOk, isTrue);
      expect(redirectBody.cancelled, isTrue);
      await redirectBody.close();
    });

    test(
      'enforces the 64 KiB body cap incrementally and cancels the body',
      () async {
        final body = ControllableBody();
        final transport = FakeUpdaterTransport((uri, headers) async {
          if (uri == manifestUrls.first) {
            return fakeResponse(stream: body.stream);
          }
          return fakeResponse(body: 'x' * (kUpdateManifestMaxBytes + 1));
        });
        final future = fetchWith(transport);
        body
          ..add(List<int>.filled(kUpdateManifestMaxBytes, 0x20))
          ..add(<int>[0x20]);
        final result = await future;
        expect(
          (result as Err<UpdateManifest, UpdateManifestFetchFailure>)
              .error
              .reason,
          UpdateManifestFetchFailureReason.responseTooLarge,
        );
        expect(body.cancelled, isTrue);
        await body.close();
      },
    );

    test('times out a hanging response and a hanging body', () async {
      final pending = Completer<UpdaterHttpResponse>();
      final hangingTransport = FakeUpdaterTransport(
        (uri, headers) => pending.future,
      );
      final timeoutResult = await fetchWith(
        hangingTransport,
        timeout: const Duration(milliseconds: 40),
      );
      expect(
        (timeoutResult as Err<UpdateManifest, UpdateManifestFetchFailure>)
            .error
            .reason,
        UpdateManifestFetchFailureReason.timeout,
      );
      pending.complete(fakeResponse(body: validJson));
      await Future<void>.delayed(Duration.zero);

      final bodies = <ControllableBody>[];
      final bodyTransport = FakeUpdaterTransport((uri, headers) async {
        final body = ControllableBody();
        bodies.add(body);
        return fakeResponse(stream: body.stream);
      });
      final bodyResult = await fetchWith(
        bodyTransport,
        timeout: const Duration(milliseconds: 40),
      );
      expect(
        (bodyResult as Err<UpdateManifest, UpdateManifestFetchFailure>)
            .error
            .reason,
        UpdateManifestFetchFailureReason.timeout,
      );
      expect(bodies, isNotEmpty);
      expect(bodies.every((body) => body.cancelled), isTrue);
      for (final body in bodies) {
        await body.close();
      }
    });

    test('maps non-200 statuses, bad encoding, and stream errors', () async {
      for (final status in <int>[204, 304, 404, 500]) {
        final transport = FakeUpdaterTransport(
          (uri, headers) async => fakeResponse(statusCode: status),
        );
        final result = await fetchWith(transport);
        final error =
            (result as Err<UpdateManifest, UpdateManifestFetchFailure>).error;
        expect(error.reason, UpdateManifestFetchFailureReason.httpStatus);
        expect(error.statusCode, status);
      }

      final gzipTransport = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(
          body: validJson,
          headers: const <String, String>{'content-encoding': 'gzip'},
        ),
      );
      expect(
        ((await fetchWith(
          gzipTransport,
        )) as Err<UpdateManifest, UpdateManifestFetchFailure>).error.reason,
        UpdateManifestFetchFailureReason.unsupportedEncoding,
      );

      final invalidUtf8 = FakeUpdaterTransport(
        (uri, headers) async =>
            fakeResponse(stream: Stream<List<int>>.value(<int>[0xC3, 0x28])),
      );
      expect(
        ((await fetchWith(
          invalidUtf8,
        )) as Err<UpdateManifest, UpdateManifestFetchFailure>).error.reason,
        UpdateManifestFetchFailureReason.invalidEncoding,
      );

      final errorBody = ControllableBody();
      final streamErrorTransport = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(stream: errorBody.stream),
      );
      final future = fetchWith(streamErrorTransport);
      errorBody.addError(StateError('https://secret.example/boom'));
      final streamError = await future;
      expect(
        (streamError as Err<UpdateManifest, UpdateManifestFetchFailure>)
            .error
            .reason,
        UpdateManifestFetchFailureReason.networkFailure,
      );
      expect(streamError.error.toString(), isNot(contains('secret')));
      await errorBody.close();
    });

    test('never throws and never embeds URLs in failures', () async {
      final transport = FakeUpdaterTransport((uri, headers) async {
        throw Exception('https://github.com/Ajorvpn/brick?token=secret');
      });
      final result = await fetchWith(transport);
      expect(result.isErr, isTrue);
      final error =
          (result as Err<UpdateManifest, UpdateManifestFetchFailure>).error;
      expect(error.reason, UpdateManifestFetchFailureReason.networkFailure);
      expect(error.toString(), isNot(contains('github.com')));
      expect(error.toString(), isNot(contains('secret')));
    });

    test('fails closed on an invalid repository configuration', () async {
      final transport = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(body: validJson),
      );
      final result = await fetchWith(transport, repo: '../evil');
      expect(
        (result as Err<UpdateManifest, UpdateManifestFetchFailure>)
            .error
            .reason,
        UpdateManifestFetchFailureReason.invalidConfiguration,
      );
      expect(transport.requests, isEmpty);
    });

    test('reports invalidManifest with a typed parser error', () async {
      final transport = FakeUpdaterTransport(
        (uri, headers) async =>
            fakeResponse(body: testManifestString(channel: 'beta')),
      );
      final result = await fetchWith(transport);
      final error =
          (result as Err<UpdateManifest, UpdateManifestFetchFailure>).error;
      expect(error.reason, UpdateManifestFetchFailureReason.invalidManifest);
      expect(
        error.parseError?.code,
        UpdateManifestParseErrorCode.invalidChannel,
      );
    });
  });

  test('closes only transports it owns', () {
    final transport = FakeUpdaterTransport(
      (uri, headers) async => fakeResponse(body: validJson),
    );
    UpdateManifestFetcher(transport: transport).close();
    expect(transport.closed, isFalse);

    UpdateManifestFetcher().close();
  });
}
