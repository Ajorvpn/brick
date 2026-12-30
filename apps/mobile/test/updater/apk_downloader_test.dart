// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/data/services/apk_downloader.dart';
import 'package:mobile/features/updater/data/services/updater_http_transport.dart';
import 'package:mobile/features/updater/data/services/updater_storage.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

import 'fake_updater_transport.dart';
import 'updater_test_fixtures.dart';

List<List<int>> _chunked(Uint8List bytes, List<int> sizes) {
  final chunks = <List<int>>[];
  var offset = 0;
  var index = 0;
  while (offset < bytes.length) {
    final requested = sizes[index % sizes.length];
    final end = (offset + requested).clamp(0, bytes.length);
    chunks.add(bytes.sublist(offset, end));
    offset = end;
    index++;
  }
  return chunks;
}

void main() {
  late Directory tempDir;
  late UpdaterStorage storage;
  late String updatesDir;
  late Uri assetUrl;
  late String fileName;
  late Uint8List payload;
  late String payloadSha256;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('brick_updater_apk_');
    storage = UpdaterStorage(supportDirectoryProvider: () async => tempDir);
    updatesDir =
        '${tempDir.path}${Platform.pathSeparator}'
        '$kUpdaterUpdatesDirectoryName';
    assetUrl = Uri.parse(testAssetUrl(assetKey: 'arm64-v8a'));
    fileName = 'brick-0.4.3-arm64-v8a.apk';
    payload = fakeApkBytes(200000, seed: 3);
    payloadSha256 = sha256.convert(payload).toString();
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  ApkDownloader downloaderFor(
    FakeUpdaterTransport transport, {
    Future<int> Function()? freeStorageBytes,
    Duration requestTimeout = const Duration(seconds: 2),
    Duration stallTimeout = const Duration(seconds: 2),
    DateTime Function()? clock,
  }) {
    return ApkDownloader(
      transport: transport,
      storage: storage,
      freeStorageBytes: freeStorageBytes ?? () async => 1 << 40,
      requestTimeout: requestTimeout,
      stallTimeout: stallTimeout,
      clock: clock,
    );
  }

  Future<Result<DownloadedApk, ApkDownloadFailure>> download(
    ApkDownloader downloader, {
    String? sha256Override,
    int? sizeOverride,
    String? fileNameOverride,
    Uri? urlOverride,
    ApkProgressCallback? onProgress,
    ApkDownloadCancellation? cancellation,
  }) {
    return downloader.download(
      url: urlOverride ?? assetUrl,
      expectedSha256: sha256Override ?? payloadSha256,
      expectedSize: sizeOverride ?? payload.length,
      fileName: fileNameOverride ?? fileName,
      onProgress: onProgress,
      cancellation: cancellation,
    );
  }

  group('ApkDownloader happy paths', () {
    test(
      'streams chunks, hashes incrementally, and renames on success',
      () async {
        final transport = FakeUpdaterTransport((uri, headers) async {
          expect(headers['user-agent'], kUpdaterUserAgent);
          expect(headers['accept-encoding'], 'identity');
          return fakeResponse(
            stream: Stream<List<int>>.fromIterable(
              _chunked(payload, <int>[1000, 70000, 16384]),
            ),
          );
        });
        final downloader = downloaderFor(transport);
        final result = await download(downloader);

        expect(result, isA<Ok<DownloadedApk, ApkDownloadFailure>>());
        final downloaded =
            (result as Ok<DownloadedApk, ApkDownloadFailure>).value;
        final finalPath = '$updatesDir${Platform.pathSeparator}$fileName';
        expect(downloaded.path, finalPath);
        expect(downloaded.sha256, payloadSha256);
        expect(downloaded.size, payload.length);
        expect(await File(finalPath).readAsBytes(), equals(payload));
        expect(
          File('$finalPath.part').existsSync(),
          isFalse,
          reason: '.part must be renamed away',
        );
        expect(transport.requests, equals(<Uri>[assetUrl]));
        expect(transport.requests.single.hasQuery, isFalse);
      },
    );

    test('throttles progress to at most 4 callbacks per second', () async {
      final body = ControllableBody();
      final transport = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(stream: body.stream),
      );
      var now = DateTime.utc(2026, 1, 1, 12);
      final events = <({DateTime at, int received})>[];
      final downloader = downloaderFor(transport, clock: () => now);
      final future = download(
        downloader,
        onProgress: (received, total) {
          events.add((at: now, received: received));
        },
      );
      await body.listened.future;

      body.add(payload.sublist(0, 20000));
      await Future<void>.delayed(const Duration(milliseconds: 3));
      now = now.add(const Duration(milliseconds: 300));
      body.add(payload.sublist(20000, 50000));
      await Future<void>.delayed(const Duration(milliseconds: 3));
      now = now.add(const Duration(milliseconds: 100));
      body.add(payload.sublist(50000, 100000));
      await Future<void>.delayed(const Duration(milliseconds: 3));
      now = now.add(const Duration(milliseconds: 300));
      body.add(payload.sublist(100000));
      await body.close();

      final result = await future;
      expect(result.isOk, isTrue);
      expect(events, isNotEmpty);
      expect(events.first.received, 0);
      for (var i = 1; i < events.length; i++) {
        expect(
          events[i].at.difference(events[i - 1].at),
          greaterThanOrEqualTo(kUpdaterProgressMinInterval),
          reason: 'progress callbacks must be at least 250ms apart',
        );
        expect(
          events[i].received,
          greaterThanOrEqualTo(events[i - 1].received),
        );
      }
    });

    test('accepts an exact content-length header', () async {
      final transport = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(
          headers: <String, String>{
            'content-length': '${payload.length}',
            'content-encoding': 'identity',
          },
          stream: Stream<List<int>>.value(payload),
        ),
      );
      final result = await download(downloaderFor(transport));
      expect(result.isOk, isTrue);
    });

    test('replaces a symlinked .part and final target safely', () async {
      await storage.prepare();
      final outside = File(
        '${tempDir.path}${Platform.pathSeparator}outside.apk',
      );
      await outside.writeAsBytes(<int>[1, 2, 3]);
      final finalPath = '$updatesDir${Platform.pathSeparator}$fileName';
      await Link('$finalPath.part').create(outside.path);
      await Link(finalPath).create(outside.path);

      final transport = FakeUpdaterTransport(
        (uri, headers) async =>
            fakeResponse(stream: Stream<List<int>>.value(payload)),
      );
      final result = await download(downloaderFor(transport));
      expect(result.isOk, isTrue);
      expect(await outside.readAsBytes(), equals(<int>[1, 2, 3]));
      expect(await File(finalPath).readAsBytes(), equals(payload));
    });
  });

  group('preconditions and validation', () {
    test('enforces 2 * size + 64 MiB free space before any request', () async {
      final required = payload.length * 2 + kApkDownloadFreeSpaceHeadroomBytes;
      var free = required - 1;
      final transport = FakeUpdaterTransport(
        (uri, headers) async =>
            fakeResponse(stream: Stream<List<int>>.value(payload)),
      );
      final downloader = downloaderFor(
        transport,
        freeStorageBytes: () async => free,
      );
      final failed = await download(downloader);
      expect(
        (failed as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.insufficientStorage,
      );
      expect(transport.requests, isEmpty);
      expect(Directory(updatesDir).existsSync(), isFalse);

      free = required;
      final ok = await download(downloader);
      expect(ok.isOk, isTrue);
    });

    test('maps free-storage probe failures and negative values', () async {
      final transport = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(body: 'unused'),
      );
      final throws = await download(
        downloaderFor(
          transport,
          freeStorageBytes: () async => throw StateError('no storage'),
        ),
      );
      expect(
        (throws as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.storageUnavailable,
      );
      final negative = await download(
        downloaderFor(transport, freeStorageBytes: () async => -1),
      );
      expect(
        (negative as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.storageUnavailable,
      );
      expect(transport.requests, isEmpty);
    });

    test('rejects invalid request fields and asset URLs before I/O', () async {
      var freeCalled = false;
      final transport = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(body: 'unused'),
      );
      final downloader = downloaderFor(
        transport,
        freeStorageBytes: () async {
          freeCalled = true;
          return 1 << 40;
        },
      );

      final invalidRequests =
          <Future<Result<DownloadedApk, ApkDownloadFailure>>>[
            download(downloader, sha256Override: 'A' * 64),
            download(downloader, sha256Override: 'a' * 63),
            download(downloader, sizeOverride: 0),
            download(downloader, sizeOverride: kUpdateAssetMaxBytes + 1),
            download(downloader, fileNameOverride: '../evil.apk'),
            download(downloader, fileNameOverride: 'app.txt'),
            download(downloader, fileNameOverride: 'update.json'),
          ];
      for (final future in invalidRequests) {
        final result = await future;
        expect(
          (result as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
          ApkDownloadFailureReason.invalidRequest,
        );
      }

      final badUrls = <Uri>[
        Uri.parse(
          'http://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        ),
        Uri.parse(
          'https://evil.example/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        ),
        Uri.parse(
          'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk?token=1',
        ),
        Uri.parse(
          'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk#frag',
        ),
        Uri.parse(
          'https://user@github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        ),
        Uri.parse(
          'https://github.com:8443/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        ),
      ];
      for (final url in badUrls) {
        final result = await download(downloader, urlOverride: url);
        expect(
          (result as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
          ApkDownloadFailureReason.invalidUrl,
          reason: '$url',
        );
      }
      expect(transport.requests, isEmpty);
      expect(freeCalled, isFalse);
    });
  });

  group('integrity failures', () {
    test('rejects an overlong body and deletes the .part file', () async {
      final transport = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(
          stream: Stream<List<int>>.fromIterable(<List<int>>[
            payload,
            <int>[0xAA],
          ]),
        ),
      );
      final result = await download(downloaderFor(transport));
      expect(
        (result as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.sizeMismatch,
      );
      expect(
        File('$updatesDir${Platform.pathSeparator}$fileName.part').existsSync(),
        isFalse,
      );
      expect(
        File('$updatesDir${Platform.pathSeparator}$fileName').existsSync(),
        isFalse,
      );
    });

    test('rejects a truncated body and a mismatched content-length', () async {
      final truncated = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(
          stream: Stream<List<int>>.value(
            payload.sublist(0, payload.length - 1),
          ),
        ),
      );
      final truncatedResult = await download(downloaderFor(truncated));
      expect(
        (truncatedResult as Err<DownloadedApk, ApkDownloadFailure>)
            .error
            .reason,
        ApkDownloadFailureReason.sizeMismatch,
      );

      final body = ControllableBody();
      final wrongLength = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(
          headers: <String, String>{'content-length': '${payload.length + 1}'},
          stream: body.stream,
        ),
      );
      final wrongResult = await download(downloaderFor(wrongLength));
      expect(
        (wrongResult as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.sizeMismatch,
      );
      expect(body.cancelled, isTrue);
      await body.close();
    });

    test('rejects a hash mismatch and deletes the .part file', () async {
      final tampered = Uint8List.fromList(payload);
      tampered[12345] ^= 0xff;
      final transport = FakeUpdaterTransport(
        (uri, headers) async =>
            fakeResponse(stream: Stream<List<int>>.value(tampered)),
      );
      final result = await download(downloaderFor(transport));
      expect(
        (result as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.hashMismatch,
      );
      expect(
        File('$updatesDir${Platform.pathSeparator}$fileName.part').existsSync(),
        isFalse,
      );
      expect(
        File('$updatesDir${Platform.pathSeparator}$fileName').existsSync(),
        isFalse,
      );
    });
  });

  group('cancellation and timeouts', () {
    test('cancels an active stream promptly and cleans up', () async {
      final body = ControllableBody();
      final transport = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(stream: body.stream),
      );
      final cancellation = ApkDownloadCancellation();
      final future = download(
        downloaderFor(transport),
        cancellation: cancellation,
      );
      await body.listened.future;
      body.add(payload.sublist(0, 10000));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      cancellation.cancel();
      final result = await future;
      expect(
        (result as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.cancelled,
      );
      expect(body.cancelled, isTrue);
      expect(
        File('$updatesDir${Platform.pathSeparator}$fileName.part').existsSync(),
        isFalse,
      );
      expect(
        File('$updatesDir${Platform.pathSeparator}$fileName').existsSync(),
        isFalse,
      );
      await body.close();
    });

    test(
      'honours a cancellation requested before the request starts',
      () async {
        final transport = FakeUpdaterTransport(
          (uri, headers) async => fakeResponse(body: 'unused'),
        );
        final cancellation = ApkDownloadCancellation()..cancel();
        final result = await download(
          downloaderFor(transport),
          cancellation: cancellation,
        );
        expect(
          (result as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
          ApkDownloadFailureReason.cancelled,
        );
        expect(transport.requests, isEmpty);
      },
    );

    test(
      'cancels a hanging request promptly and discards the late body',
      () async {
        final pending = Completer<UpdaterHttpResponse>();
        final transport = FakeUpdaterTransport(
          (uri, headers) => pending.future,
        );
        final cancellation = ApkDownloadCancellation();
        final future = download(
          downloaderFor(transport, requestTimeout: const Duration(seconds: 5)),
          cancellation: cancellation,
        );
        await Future<void>.delayed(const Duration(milliseconds: 5));
        cancellation.cancel();
        final result = await future;
        expect(
          (result as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
          ApkDownloadFailureReason.cancelled,
        );
        final lateBody = ControllableBody();
        pending.complete(fakeResponse(stream: lateBody.stream));
        await Future<void>.delayed(const Duration(milliseconds: 5));
        expect(lateBody.cancelled, isTrue);
        await lateBody.close();
      },
    );

    test('times out a stalled body and a hanging response', () async {
      final body = ControllableBody();
      final stalled = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(stream: body.stream),
      );
      final stallResult = await download(
        downloaderFor(stalled, stallTimeout: const Duration(milliseconds: 40)),
      );
      expect(
        (stallResult as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.timeout,
      );
      expect(body.cancelled, isTrue);
      await body.close();
      expect(
        File('$updatesDir${Platform.pathSeparator}$fileName.part').existsSync(),
        isFalse,
      );

      final pending = Completer<UpdaterHttpResponse>();
      final hanging = FakeUpdaterTransport((uri, headers) => pending.future);
      final requestResult = await download(
        downloaderFor(
          hanging,
          requestTimeout: const Duration(milliseconds: 40),
        ),
      );
      expect(
        (requestResult as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.timeout,
      );
      final lateBody = ControllableBody();
      pending.complete(fakeResponse(stream: lateBody.stream));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(lateBody.cancelled, isTrue);
      await lateBody.close();
    });
  });

  group('redirects and response errors', () {
    test('follows allowlisted signed redirects and caps hops', () async {
      var calls = 0;
      final transport = FakeUpdaterTransport((uri, headers) async {
        calls++;
        if (calls == 1) {
          return fakeRedirect('/relocated.apk');
        }
        if (calls == 2) {
          return fakeRedirect(
            'https://release-assets.githubusercontent.com/signed.apk?token=abc',
          );
        }
        expect(uri.host, 'release-assets.githubusercontent.com');
        expect(uri.queryParameters['token'], 'abc');
        return fakeResponse(stream: Stream<List<int>>.value(payload));
      });
      final result = await download(downloaderFor(transport));
      expect(result.isOk, isTrue);
      expect(transport.requests.length, 3);

      var remaining = 3;
      final threeHops = FakeUpdaterTransport((uri, headers) async {
        if (remaining > 0) {
          remaining--;
          return fakeRedirect('/hop$remaining');
        }
        return fakeResponse(stream: Stream<List<int>>.value(payload));
      });
      expect((await download(downloaderFor(threeHops))).isOk, isTrue);

      final looping = FakeUpdaterTransport(
        (uri, headers) async => fakeRedirect('/again'),
      );
      final tooMany = await download(downloaderFor(looping));
      expect(
        (tooMany as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.tooManyRedirects,
      );
      expect(looping.requests.length, kUpdaterMaxRedirects + 1);
    });

    test(
      'rejects downgrade and disallowed redirects and cancels bodies',
      () async {
        for (final location in <String?>[
          'http://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
          'http://release-assets.githubusercontent.com/x',
          'https://evil.example/x',
          'https://user:pass@github.com/x',
          'https://github.com:8443/x',
          'https://github.com/x#frag',
          null,
          '',
        ]) {
          final redirectBody = ControllableBody();
          final transport = FakeUpdaterTransport(
            (uri, headers) async => fakeResponse(
              statusCode: 302,
              headers: <String, String>{'location': ?location},
              stream: redirectBody.stream,
            ),
          );
          final result = await download(downloaderFor(transport));
          expect(
            (result as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
            ApkDownloadFailureReason.invalidRedirect,
            reason: 'location=$location',
          );
          expect(transport.requests.length, 1);
          expect(redirectBody.cancelled, isTrue);
          await redirectBody.close();
        }
      },
    );

    test(
      'maps HTTP status, encoding, and stream failures without leaks',
      () async {
        for (final status in <int>[204, 304, 404, 500]) {
          final transport = FakeUpdaterTransport(
            (uri, headers) async => fakeResponse(statusCode: status),
          );
          final result = await download(downloaderFor(transport));
          final error =
              (result as Err<DownloadedApk, ApkDownloadFailure>).error;
          expect(error.reason, ApkDownloadFailureReason.httpStatus);
          expect(error.statusCode, status);
        }

        final gzip = FakeUpdaterTransport(
          (uri, headers) async => fakeResponse(
            headers: const <String, String>{'content-encoding': 'gzip'},
            stream: Stream<List<int>>.value(payload),
          ),
        );
        expect(
          ((await download(
            downloaderFor(gzip),
          )) as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
          ApkDownloadFailureReason.unsupportedEncoding,
        );

        final throwing = FakeUpdaterTransport((uri, headers) async {
          throw StateError('https://github.com/Ajorvpn/brick?token=secret');
        });
        final thrown = await download(downloaderFor(throwing));
        final thrownError =
            (thrown as Err<DownloadedApk, ApkDownloadFailure>).error;
        expect(thrownError.reason, ApkDownloadFailureReason.networkFailure);
        expect(thrownError.toString(), isNot(contains('secret')));

        final body = ControllableBody();
        final streamError = FakeUpdaterTransport(
          (uri, headers) async => fakeResponse(stream: body.stream),
        );
        final future = download(downloaderFor(streamError));
        await body.listened.future;
        body.addError(StateError('/data/user/0/secret'));
        final streamResult = await future;
        final streamFailure =
            (streamResult as Err<DownloadedApk, ApkDownloadFailure>).error;
        expect(streamFailure.reason, ApkDownloadFailureReason.networkFailure);
        expect(streamFailure.toString(), isNot(contains('/data/user')));
        await body.close();
      },
    );

    test('returns ioFailure when the part file cannot be created', () async {
      await storage.prepare();
      await Directory('$updatesDir${Platform.pathSeparator}$fileName.part')
          .create();
      final transport = FakeUpdaterTransport(
        (uri, headers) async => fakeResponse(body: 'unused'),
      );
      final result = await download(downloaderFor(transport));
      expect(
        (result as Err<DownloadedApk, ApkDownloadFailure>).error.reason,
        ApkDownloadFailureReason.ioFailure,
      );
      expect(transport.requests, isEmpty);
    });
  });
}
