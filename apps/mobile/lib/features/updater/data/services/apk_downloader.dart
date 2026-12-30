// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert' show ByteConversionSink;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:convert/convert.dart' show AccumulatorSink;
import 'package:crypto/crypto.dart' show Digest, sha256;
import 'package:mobile/features/updater/data/services/updater_http_transport.dart';
import 'package:mobile/features/updater/data/services/updater_storage.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

/// Progress callback invoked with received and expected byte counts.
typedef ApkProgressCallback = void Function(int receivedBytes, int totalBytes);

/// Cancellation token for an in-progress APK download.
final class ApkDownloadCancellation {
  final Completer<void> _completer = Completer<void>();
  final StreamController<void> _controller = StreamController<void>.broadcast(
    sync: true,
  );

  /// Whether [cancel] has been called.
  bool get isCancelled => _completer.isCompleted;

  /// Completes when [cancel] is called.
  Future<void> get cancelled => _completer.future;

  /// Synchronous broadcast signal used to interrupt body reads.
  Stream<void> get onCancel => _controller.stream;

  /// Requests cancellation; safe to call more than once.
  void cancel() {
    if (_completer.isCompleted) return;
    _completer.complete();
    if (!_controller.isClosed) {
      _controller.add(null);
      unawaited(_controller.close());
    }
  }
}

/// Why an APK download failed.
enum ApkDownloadFailureReason {
  /// A request parameter was invalid (hash, size, or file name).
  invalidRequest,

  /// The initial asset URL was not an allowed GitHub release URL.
  invalidUrl,

  /// The free-storage probe failed.
  storageUnavailable,

  /// Free space was below `2 * size + 64 MiB`.
  insufficientStorage,

  /// The transport failed or the response stream errored.
  networkFailure,

  /// A request or body-stall deadline expired.
  timeout,

  /// The final HTTP status was not `200`.
  httpStatus,

  /// More than three redirect hops were requested.
  tooManyRedirects,

  /// A redirect was missing, malformed, downgraded, or disallowed.
  invalidRedirect,

  /// The response used an unsupported `Content-Encoding`.
  unsupportedEncoding,

  /// The body exceeded the expected/declared size.
  sizeMismatch,

  /// The streamed SHA-256 did not match the manifest.
  hashMismatch,

  /// The download was cancelled by the caller.
  cancelled,

  /// A local filesystem operation failed.
  ioFailure,
}

/// Typed failure returned by [ApkDownloader.download].
final class ApkDownloadFailure {
  /// Creates a download failure with [reason] and safe numeric context.
  const ApkDownloadFailure(
    this.reason, {
    this.statusCode,
    this.expectedSize,
    this.receivedSize,
  });

  /// Machine-readable failure reason.
  final ApkDownloadFailureReason reason;

  /// Final HTTP status code, when relevant.
  final int? statusCode;

  /// Expected APK byte size, when relevant.
  final int? expectedSize;

  /// Bytes received before failure, when relevant.
  final int? receivedSize;

  @override
  String toString() =>
      'ApkDownloadFailure(${reason.name}'
      '${statusCode == null ? '' : ', status: $statusCode'})';
}

/// A verified APK committed to app-private storage.
final class DownloadedApk {
  /// Creates a downloaded APK record.
  const DownloadedApk({
    required this.path,
    required this.sha256,
    required this.size,
  });

  /// Final canonical path inside `<appSupport>/updates`.
  final String path;

  /// Computed SHA-256 hex digest (equals the expected digest).
  final String sha256;

  /// Number of bytes written.
  final int size;
}

/// Streams a release APK to app-private storage with incremental SHA-256.
///
/// Enforces URL/redirect policy on every hop, a `2 * size + 64 MiB` free-space
/// precheck, a 64 KiB streaming chunk size, an expected-size cap, throttled
/// progress (at most 4 callbacks/s), a body-stall timeout, cancellation, and
/// SHA-256 verification before atomically renaming `.part` to the final path.
/// The `.part` file is always deleted on cancel/error.
final class ApkDownloader {
  /// Creates a downloader.
  ApkDownloader({
    UpdaterHttpTransport? transport,
    required this.storage,
    required this.freeStorageBytes,
    this.repo = kUpdaterRepo,
    this.maxRedirects = kUpdaterMaxRedirects,
    this.requestTimeout = const Duration(seconds: 10),
    this.stallTimeout = kApkDownloadStallTimeout,
    this.progressInterval = kUpdaterProgressMinInterval,
    DateTime Function()? clock,
  }) : _transport = transport ?? HttpClientUpdaterTransport(),
       _ownsTransport = transport == null,
       _clock = clock ?? DateTime.now;

  final UpdaterHttpTransport _transport;
  final bool _ownsTransport;
  final DateTime Function() _clock;

  /// App-private storage receiving `.part` and final APK files.
  final UpdaterStorage storage;

  /// Probes free bytes on the app-private filesystem.
  final Future<int> Function() freeStorageBytes;

  /// Repository whose asset URLs and paths are allowed.
  final String repo;

  /// Maximum redirect hops.
  final int maxRedirects;

  /// Deadline for receiving response headers.
  final Duration requestTimeout;

  /// Maximum silence while waiting for the next body chunk.
  final Duration stallTimeout;

  /// Minimum interval between progress callbacks.
  final Duration progressInterval;

  static const Map<String, String> _requestHeaders = <String, String>{
    'user-agent': kUpdaterUserAgent,
    'accept':
        'application/vnd.android.package-archive, '
        'application/octet-stream; q=0.9, */*; q=0.1',
    'accept-encoding': 'identity',
  };

  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  /// Downloads and verifies the APK described by the request.
  ///
  /// Never throws. The final APK only exists after size and SHA-256 both
  /// match; on any failure or cancellation the `.part` file is removed.
  Future<Result<DownloadedApk, ApkDownloadFailure>> download({
    required Uri url,
    required String expectedSha256,
    required int expectedSize,
    required String fileName,
    ApkProgressCallback? onProgress,
    ApkDownloadCancellation? cancellation,
  }) async {
    if (cancellation?.isCancelled ?? false) {
      return const Err(ApkDownloadFailure(ApkDownloadFailureReason.cancelled));
    }
    if (!_sha256Pattern.hasMatch(expectedSha256) ||
        expectedSize <= 0 ||
        expectedSize > kUpdateAssetMaxBytes ||
        !isSafeUpdaterFileName(fileName) ||
        !fileName.endsWith('.apk') ||
        !isSafeUpdaterFileName('$fileName.part')) {
      return Err(
        ApkDownloadFailure(
          ApkDownloadFailureReason.invalidRequest,
          expectedSize: expectedSize,
        ),
      );
    }
    if (!isAllowedAssetUrl(url, repo: repo)) {
      return Err(
        ApkDownloadFailure(
          ApkDownloadFailureReason.invalidUrl,
          expectedSize: expectedSize,
        ),
      );
    }

    final int freeBytes;
    try {
      freeBytes = await freeStorageBytes();
    } on Object {
      return Err(
        ApkDownloadFailure(
          ApkDownloadFailureReason.storageUnavailable,
          expectedSize: expectedSize,
        ),
      );
    }
    if (freeBytes < 0) {
      return Err(
        ApkDownloadFailure(
          ApkDownloadFailureReason.storageUnavailable,
          expectedSize: expectedSize,
        ),
      );
    }
    final requiredFreeBytes =
        expectedSize * 2 + kApkDownloadFreeSpaceHeadroomBytes;
    if (freeBytes < requiredFreeBytes) {
      return Err(
        ApkDownloadFailure(
          ApkDownloadFailureReason.insufficientStorage,
          expectedSize: expectedSize,
        ),
      );
    }
    if (cancellation?.isCancelled ?? false) {
      return const Err(ApkDownloadFailure(ApkDownloadFailureReason.cancelled));
    }

    final partFileName = '$fileName.part';
    RandomAccessFile? handle;
    StreamIterator<List<int>>? iterator;
    var committed = false;

    try {
      handle = await storage.createFreshWritableFile(partFileName);
      if (handle == null) {
        return Err(
          ApkDownloadFailure(
            ApkDownloadFailureReason.ioFailure,
            expectedSize: expectedSize,
          ),
        );
      }

      final digestSink = AccumulatorSink<Digest>();
      final hashInput = sha256.startChunkedConversion(digestSink);

      DateTime? lastProgressAt;
      void reportProgress(int received) {
        if (onProgress == null) return;
        final now = _clock();
        final last = lastProgressAt;
        if (last != null && now.difference(last) < progressInterval) return;
        lastProgressAt = now;
        try {
          onProgress(received, expectedSize);
        } on Object {
          // A UI listener failure must not abort a download.
        }
      }

      reportProgress(0);

      var current = url;
      var redirects = 0;
      UpdaterHttpResponse? response;
      while (true) {
        if (cancellation?.isCancelled ?? false) {
          return const Err(
            ApkDownloadFailure(ApkDownloadFailureReason.cancelled),
          );
        }
        if (!isAllowedUpdaterHopUrl(current)) {
          return Err(
            ApkDownloadFailure(
              ApkDownloadFailureReason.invalidRedirect,
              expectedSize: expectedSize,
            ),
          );
        }
        final sent = await _send(current, cancellation);
        if (sent case Err(:final error)) {
          return Err(
            ApkDownloadFailure(
              error.reason,
              statusCode: error.statusCode,
              expectedSize: expectedSize,
            ),
          );
        }
        final received =
            (sent as Ok<UpdaterHttpResponse, ApkDownloadFailure>).value;
        final status = received.statusCode;
        if (_isRedirect(status)) {
          if (redirects >= maxRedirects) {
            await _discard(received.body);
            return Err(
              ApkDownloadFailure(
                ApkDownloadFailureReason.tooManyRedirects,
                expectedSize: expectedSize,
              ),
            );
          }
          final next = resolveAllowedUpdaterRedirect(
            current,
            received.location,
          );
          await _discard(received.body);
          if (next == null) {
            return Err(
              ApkDownloadFailure(
                ApkDownloadFailureReason.invalidRedirect,
                expectedSize: expectedSize,
              ),
            );
          }
          current = next;
          redirects++;
          continue;
        }
        if (status != HttpStatus.ok) {
          await _discard(received.body);
          return Err(
            ApkDownloadFailure(
              ApkDownloadFailureReason.httpStatus,
              statusCode: status,
              expectedSize: expectedSize,
            ),
          );
        }
        response = received;
        break;
      }

      final encoding = response.contentEncoding?.trim().toLowerCase();
      if (encoding != null && encoding.isNotEmpty && encoding != 'identity') {
        await _discard(response.body);
        return Err(
          ApkDownloadFailure(
            ApkDownloadFailureReason.unsupportedEncoding,
            expectedSize: expectedSize,
          ),
        );
      }
      final declaredLength = response.contentLength?.trim();
      if (declaredLength != null && declaredLength.isNotEmpty) {
        final parsedLength = int.tryParse(declaredLength);
        if (parsedLength == null || parsedLength != expectedSize) {
          await _discard(response.body);
          return Err(
            ApkDownloadFailure(
              ApkDownloadFailureReason.sizeMismatch,
              expectedSize: expectedSize,
            ),
          );
        }
      }

      iterator = StreamIterator<List<int>>(response.body);
      final buffer = Uint8List(kApkDownloadChunkBytes);
      var buffered = 0;
      var totalReceived = 0;

      while (true) {
        if (cancellation?.isCancelled ?? false) {
          return const Err(
            ApkDownloadFailure(ApkDownloadFailureReason.cancelled),
          );
        }
        final outcome = await _nextChunk(iterator, cancellation);
        if (outcome is _ChunkCancelled) {
          return const Err(
            ApkDownloadFailure(ApkDownloadFailureReason.cancelled),
          );
        }
        if (outcome is _ChunkTimeout) {
          return Err(
            ApkDownloadFailure(
              ApkDownloadFailureReason.timeout,
              expectedSize: expectedSize,
              receivedSize: totalReceived,
            ),
          );
        }
        if (outcome is _ChunkError) {
          return Err(
            ApkDownloadFailure(
              ApkDownloadFailureReason.networkFailure,
              expectedSize: expectedSize,
              receivedSize: totalReceived,
            ),
          );
        }
        if (!(outcome as _ChunkValue).hasValue) break;
        final chunk = iterator.current;
        totalReceived += chunk.length;
        if (totalReceived > expectedSize) {
          return Err(
            ApkDownloadFailure(
              ApkDownloadFailureReason.sizeMismatch,
              expectedSize: expectedSize,
              receivedSize: totalReceived,
            ),
          );
        }
        var offset = 0;
        while (offset < chunk.length) {
          final take = min(
            kApkDownloadChunkBytes - buffered,
            chunk.length - offset,
          );
          buffer.setRange(buffered, buffered + take, chunk, offset);
          buffered += take;
          offset += take;
          if (buffered == kApkDownloadChunkBytes) {
            final written = await _writeBlock(
              handle,
              buffer,
              kApkDownloadChunkBytes,
              hashInput,
            );
            if (!written) {
              return Err(
                ApkDownloadFailure(
                  ApkDownloadFailureReason.ioFailure,
                  expectedSize: expectedSize,
                  receivedSize: totalReceived,
                ),
              );
            }
            buffered = 0;
          }
        }
        reportProgress(totalReceived);
      }

      if (buffered > 0) {
        final written = await _writeBlock(handle, buffer, buffered, hashInput);
        if (!written) {
          return Err(
            ApkDownloadFailure(
              ApkDownloadFailureReason.ioFailure,
              expectedSize: expectedSize,
              receivedSize: totalReceived,
            ),
          );
        }
      }

      hashInput.close();
      final digest = digestSink.events.single.toString();
      await handle.flush();
      await handle.close();
      handle = null;

      if (totalReceived != expectedSize) {
        return Err(
          ApkDownloadFailure(
            ApkDownloadFailureReason.sizeMismatch,
            expectedSize: expectedSize,
            receivedSize: totalReceived,
          ),
        );
      }
      if (digest != expectedSha256) {
        return Err(
          ApkDownloadFailure(
            ApkDownloadFailureReason.hashMismatch,
            expectedSize: expectedSize,
            receivedSize: totalReceived,
          ),
        );
      }
      if (cancellation?.isCancelled ?? false) {
        return const Err(
          ApkDownloadFailure(ApkDownloadFailureReason.cancelled),
        );
      }

      final finalPath = await storage.commitPartFile(
        partFileName: partFileName,
        finalFileName: fileName,
      );
      if (finalPath == null) {
        return Err(
          ApkDownloadFailure(
            ApkDownloadFailureReason.ioFailure,
            expectedSize: expectedSize,
            receivedSize: totalReceived,
          ),
        );
      }
      committed = true;
      return Ok(
        DownloadedApk(path: finalPath, sha256: digest, size: totalReceived),
      );
    } on Object {
      return Err(
        ApkDownloadFailure(
          ApkDownloadFailureReason.ioFailure,
          expectedSize: expectedSize,
        ),
      );
    } finally {
      try {
        await iterator?.cancel();
      } on Object {
        // Best-effort cleanup only.
      }
      try {
        await handle?.close();
      } on Object {
        // Best-effort cleanup only.
      }
      if (!committed) {
        await storage.deleteFile(partFileName);
      }
    }
  }

  Future<bool> _writeBlock(
    RandomAccessFile handle,
    Uint8List buffer,
    int length,
    ByteConversionSink hashInput,
  ) async {
    try {
      hashInput.add(
        length == buffer.length
            ? buffer
            : Uint8List.sublistView(buffer, 0, length),
      );
      await handle.writeFrom(buffer, 0, length);
      return true;
    } on Object {
      return false;
    }
  }

  Future<Object> _nextChunk(
    StreamIterator<List<int>> iterator,
    ApkDownloadCancellation? cancellation,
  ) async {
    if (cancellation?.isCancelled ?? false) {
      return const _ChunkCancelled();
    }
    final completer = Completer<Object>();
    void settle(Object outcome) {
      if (!completer.isCompleted) completer.complete(outcome);
    }

    final timer = Timer(stallTimeout, () => settle(const _ChunkTimeout()));
    StreamSubscription<void>? cancelSubscription;
    if (cancellation != null) {
      cancelSubscription = cancellation.onCancel.listen(
        (_) => settle(const _ChunkCancelled()),
      );
      if (cancellation.isCancelled) settle(const _ChunkCancelled());
    }
    unawaited(
      iterator.moveNext().then(
        (hasValue) => settle(_ChunkValue(hasValue: hasValue)),
        onError: (Object error, StackTrace stackTrace) {
          if (!completer.isCompleted) {
            completer.completeError(error, stackTrace);
          }
        },
      ),
    );

    try {
      final outcome = await completer.future;
      timer.cancel();
      await cancelSubscription?.cancel();
      if (outcome is _ChunkTimeout || outcome is _ChunkCancelled) {
        await iterator.cancel();
      }
      return outcome;
    } on Object {
      timer.cancel();
      await cancelSubscription?.cancel();
      await iterator.cancel();
      return const _ChunkError();
    }
  }

  Future<Result<UpdaterHttpResponse, ApkDownloadFailure>> _send(
    Uri uri,
    ApkDownloadCancellation? cancellation,
  ) async {
    Future<UpdaterHttpResponse>? pending;
    Timer? timer;
    try {
      pending = _transport.send(uri, _requestHeaders);
      final responseFuture = pending;
      final completer = Completer<Object>();
      void settle(Object outcome) {
        if (!completer.isCompleted) completer.complete(outcome);
      }

      timer = Timer(requestTimeout, () => settle(const _SendTimedOut()));
      unawaited(
        responseFuture.then(
          settle,
          onError: (Object error, StackTrace stackTrace) {
            if (!completer.isCompleted) {
              completer.completeError(error, stackTrace);
            }
          },
        ),
      );
      if (cancellation != null) {
        unawaited(
          cancellation.cancelled.then((_) => settle(const _SendCancelled())),
        );
      }
      final outcome = await completer.future;
      timer.cancel();
      if (outcome is UpdaterHttpResponse) return Ok(outcome);
      unawaited(_discardLate(responseFuture));
      if (outcome is _SendCancelled) {
        return const Err(
          ApkDownloadFailure(ApkDownloadFailureReason.cancelled),
        );
      }
      return const Err(ApkDownloadFailure(ApkDownloadFailureReason.timeout));
    } on Object {
      timer?.cancel();
      if (pending != null) unawaited(_discardLate(pending));
      return const Err(
        ApkDownloadFailure(ApkDownloadFailureReason.networkFailure),
      );
    }
  }

  Future<void> _discardLate(Future<UpdaterHttpResponse> future) async {
    try {
      final response = await future;
      await _discard(response.body);
    } on Object {
      return;
    }
  }

  Future<void> _discard(Stream<List<int>> body) async {
    try {
      final subscription = body.listen(null, onError: (Object _) {});
      await subscription.cancel();
    } on Object {
      return;
    }
  }

  static bool _isRedirect(int status) =>
      status == HttpStatus.movedPermanently ||
      status == HttpStatus.found ||
      status == HttpStatus.seeOther ||
      status == HttpStatus.temporaryRedirect ||
      status == HttpStatus.permanentRedirect;

  /// Closes the underlying transport when this downloader owns it.
  void close() {
    if (_ownsTransport) _transport.close();
  }
}

final class _ChunkValue {
  const _ChunkValue({required this.hasValue});
  final bool hasValue;
}

final class _ChunkCancelled {
  const _ChunkCancelled();
}

final class _ChunkTimeout {
  const _ChunkTimeout();
}

final class _ChunkError {
  const _ChunkError();
}

final class _SendCancelled {
  const _SendCancelled();
}

final class _SendTimedOut {
  const _SendTimedOut();
}
