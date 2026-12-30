// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:mobile/features/updater/data/services/updater_http_transport.dart';
import 'package:mobile/features/updater/data/services/updater_utf8.dart';
import 'package:mobile/features/updater/domain/update_manifest.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

/// Why [UpdateManifestFetcher.fetch] failed across all mirrors.
enum UpdateManifestFetchFailureReason {
  /// `BRICK_UPDATER_REPO` is not a safe `owner/name` value.
  invalidConfiguration,

  /// The transport failed or the response stream errored.
  networkFailure,

  /// The 10 s per-mirror deadline expired.
  timeout,

  /// The final response status was not `200`.
  httpStatus,

  /// More than three redirect hops were requested.
  tooManyRedirects,

  /// A redirect location was missing, malformed, downgraded, or disallowed.
  invalidRedirect,

  /// The body exceeded the 64 KiB cap.
  responseTooLarge,

  /// The response used an unsupported `Content-Encoding`.
  unsupportedEncoding,

  /// The body was not valid UTF-8.
  invalidEncoding,

  /// The payload parsed but failed manifest validation.
  invalidManifest,
}

/// Typed failure returned by [UpdateManifestFetcher.fetch].
final class UpdateManifestFetchFailure {
  /// Creates a fetch failure with [reason] and optional safe context.
  const UpdateManifestFetchFailure(
    this.reason, {
    this.statusCode,
    this.parseError,
  });

  /// Machine-readable failure reason.
  final UpdateManifestFetchFailureReason reason;

  /// Final HTTP status code, when relevant.
  final int? statusCode;

  /// Parser failure when [reason] is
  /// [UpdateManifestFetchFailureReason.invalidManifest].
  final UpdateManifestParseError? parseError;

  @override
  String toString() =>
      'UpdateManifestFetchFailure(${reason.name}'
      '${statusCode == null ? '' : ', status: $statusCode'})';
}

/// Fetches and validates the update manifest from the three mirrors.
///
/// Each mirror attempt enforces, in order: HTTPS-only on the initial URL and
/// every redirect hop, the host allowlist, at most [maxRedirects] redirects,
/// a whole-attempt [timeout], a 200-only status, an identity encoding, and a
/// [maxBytes] body cap applied incrementally. It never throws and never logs
/// or embeds a URL, host, or exception string in a failure.
final class UpdateManifestFetcher {
  /// Creates a fetcher over [transport], defaulting to a real HTTP client.
  UpdateManifestFetcher({
    UpdaterHttpTransport? transport,
    this.repo = kUpdaterRepo,
    this.timeout = kUpdateManifestFetchTimeout,
    this.maxRedirects = kUpdaterMaxRedirects,
    this.maxBytes = kUpdateManifestMaxBytes,
  }) : _transport = transport ?? HttpClientUpdaterTransport(),
       _ownsTransport = transport == null;

  final UpdaterHttpTransport _transport;
  final bool _ownsTransport;

  /// Repository whose manifest URLs and asset paths are allowed.
  final String repo;

  /// Whole-attempt deadline per mirror.
  final Duration timeout;

  /// Maximum redirect hops per mirror attempt.
  final int maxRedirects;

  /// Maximum accepted body size per mirror attempt.
  final int maxBytes;

  static const Map<String, String> _requestHeaders = <String, String>{
    'user-agent': kUpdaterUserAgent,
    'accept': 'application/json',
    'accept-encoding': 'identity',
  };

  /// Tries each manifest URL in order and returns the first valid manifest.
  ///
  /// A network failure, timeout, invalid response, or invalid manifest from
  /// one mirror falls through to the next; if all fail, the last failure is
  /// returned as a typed [Err]. Never throws.
  Future<Result<UpdateManifest, UpdateManifestFetchFailure>> fetch() async {
    try {
      final urls = resolveUpdaterManifestUrls(repo: repo);
      if (urls.isEmpty) {
        return const Err(
          UpdateManifestFetchFailure(
            UpdateManifestFetchFailureReason.invalidConfiguration,
          ),
        );
      }
      var lastFailure = const UpdateManifestFetchFailure(
        UpdateManifestFetchFailureReason.invalidConfiguration,
      );
      for (final url in urls) {
        final result = await _fetchFrom(url);
        if (result case Ok()) return result;
        lastFailure =
            (result as Err<UpdateManifest, UpdateManifestFetchFailure>).error;
      }
      return Err(lastFailure);
    } on Object {
      return const Err(
        UpdateManifestFetchFailure(
          UpdateManifestFetchFailureReason.networkFailure,
        ),
      );
    }
  }

  Future<Result<UpdateManifest, UpdateManifestFetchFailure>> _fetchFrom(
    Uri initial,
  ) async {
    final stopwatch = Stopwatch()..start();
    var current = initial;
    var redirects = 0;

    while (true) {
      final remaining = timeout - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        return const Err(
          UpdateManifestFetchFailure(UpdateManifestFetchFailureReason.timeout),
        );
      }
      if (!isAllowedUpdaterHopUrl(current)) {
        return const Err(
          UpdateManifestFetchFailure(
            UpdateManifestFetchFailureReason.invalidRedirect,
          ),
        );
      }

      final sent = await _send(current, remaining);
      if (sent case Err(:final error)) return Err(error);
      final response =
          (sent as Ok<UpdaterHttpResponse, UpdateManifestFetchFailure>).value;

      final status = response.statusCode;
      if (_isRedirect(status)) {
        if (redirects >= maxRedirects) {
          await _discard(response.body);
          return const Err(
            UpdateManifestFetchFailure(
              UpdateManifestFetchFailureReason.tooManyRedirects,
            ),
          );
        }
        final next = resolveAllowedUpdaterRedirect(current, response.location);
        await _discard(response.body);
        if (next == null) {
          return const Err(
            UpdateManifestFetchFailure(
              UpdateManifestFetchFailureReason.invalidRedirect,
            ),
          );
        }
        current = next;
        redirects++;
        continue;
      }

      if (status != HttpStatus.ok) {
        await _discard(response.body);
        return Err(
          UpdateManifestFetchFailure(
            UpdateManifestFetchFailureReason.httpStatus,
            statusCode: status,
          ),
        );
      }

      final encoding = response.contentEncoding?.trim().toLowerCase();
      if (encoding != null && encoding.isNotEmpty && encoding != 'identity') {
        await _discard(response.body);
        return const Err(
          UpdateManifestFetchFailure(
            UpdateManifestFetchFailureReason.unsupportedEncoding,
          ),
        );
      }

      final body = await _readBounded(response.body, remaining);
      if (body case Err(:final error)) return Err(error);
      final bytes = (body as Ok<Uint8List, UpdateManifestFetchFailure>).value;
      final text = decodeStrictUtf8(bytes);
      if (text == null) {
        return const Err(
          UpdateManifestFetchFailure(
            UpdateManifestFetchFailureReason.invalidEncoding,
          ),
        );
      }

      final parsed = parseUpdateManifest(text, repo: repo);
      if (parsed case Err(:final error)) {
        return Err(
          UpdateManifestFetchFailure(
            UpdateManifestFetchFailureReason.invalidManifest,
            parseError: error,
          ),
        );
      }
      return Ok((parsed as Ok<UpdateManifest, UpdateManifestParseError>).value);
    }
  }

  Future<Result<UpdaterHttpResponse, UpdateManifestFetchFailure>> _send(
    Uri uri,
    Duration remaining,
  ) async {
    Future<UpdaterHttpResponse>? pending;
    try {
      pending = _transport.send(uri, _requestHeaders);
      final response = await pending.timeout(remaining);
      return Ok(response);
    } on TimeoutException {
      final late = pending;
      if (late != null) unawaited(_discardLate(late));
      return const Err(
        UpdateManifestFetchFailure(UpdateManifestFetchFailureReason.timeout),
      );
    } on Object {
      return const Err(
        UpdateManifestFetchFailure(
          UpdateManifestFetchFailureReason.networkFailure,
        ),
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

  Future<Result<Uint8List, UpdateManifestFetchFailure>> _readBounded(
    Stream<List<int>> stream,
    Duration remaining,
  ) {
    final completer =
        Completer<Result<Uint8List, UpdateManifestFetchFailure>>();
    final builder = BytesBuilder(copy: false);
    var total = 0;
    var finished = false;
    StreamSubscription<List<int>>? subscription;
    late final Timer timer;

    void finish(Result<Uint8List, UpdateManifestFetchFailure> result) {
      if (finished) return;
      finished = true;
      timer.cancel();
      if (!completer.isCompleted) completer.complete(result);
    }

    timer = Timer(remaining, () {
      unawaited(subscription?.cancel());
      finish(
        const Err(
          UpdateManifestFetchFailure(UpdateManifestFetchFailureReason.timeout),
        ),
      );
    });

    try {
      subscription = stream.listen(
        (chunk) {
          if (finished) return;
          total += chunk.length;
          if (total > maxBytes) {
            unawaited(subscription?.cancel());
            finish(
              const Err(
                UpdateManifestFetchFailure(
                  UpdateManifestFetchFailureReason.responseTooLarge,
                ),
              ),
            );
            return;
          }
          builder.add(chunk);
        },
        onError: (Object _) {
          finish(
            const Err(
              UpdateManifestFetchFailure(
                UpdateManifestFetchFailureReason.networkFailure,
              ),
            ),
          );
        },
        onDone: () {
          finish(Ok(builder.takeBytes()));
        },
        cancelOnError: true,
      );
    } on Object {
      finish(
        const Err(
          UpdateManifestFetchFailure(
            UpdateManifestFetchFailureReason.networkFailure,
          ),
        ),
      );
    }
    if (finished) {
      timer.cancel();
      unawaited(subscription?.cancel());
    }
    return completer.future;
  }

  static bool _isRedirect(int status) =>
      status == HttpStatus.movedPermanently ||
      status == HttpStatus.found ||
      status == HttpStatus.seeOther ||
      status == HttpStatus.temporaryRedirect ||
      status == HttpStatus.permanentRedirect;

  /// Closes the underlying transport when this fetcher owns it.
  void close() {
    if (_ownsTransport) _transport.close();
  }
}
