// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

/// One raw HTTP response returned by an [UpdaterHttpTransport].
final class UpdaterHttpResponse {
  /// Creates a response with lower-cased [headers] and a streaming [body].
  const UpdaterHttpResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
  });

  /// HTTP status code.
  final int statusCode;

  /// Response headers with lower-cased names (first value wins).
  final Map<String, String> headers;

  /// Response body stream; the caller owns and must cancel/drain it.
  final Stream<List<int>> body;

  /// The `Location` header, when present.
  String? get location => headers['location'];

  /// The `Content-Encoding` header, when present.
  String? get contentEncoding => headers['content-encoding'];

  /// The `Content-Length` header, when present.
  String? get contentLength => headers['content-length'];
}

/// Testable seam for one HTTP round trip.
///
/// Implementations must perform exactly one request and must not follow
/// redirects: the updater re-validates HTTPS and the host allowlist on every
/// redirect hop itself.
abstract interface class UpdaterHttpTransport {
  /// Sends one GET request to [uri] with [headers].
  Future<UpdaterHttpResponse> send(Uri uri, Map<String, String> headers);

  /// Releases any underlying network resources.
  void close();
}

/// Production transport backed by `dart:io`'s [HttpClient].
///
/// TLS certificate validation is left at the platform default; no
/// `badCertificateCallback` override exists. Automatic decompression is
/// disabled and callers request `identity` encoding so byte caps and hashes
/// apply to the exact bytes received.
final class HttpClientUpdaterTransport implements UpdaterHttpTransport {
  /// Creates a transport, optionally wrapping an injected [client].
  HttpClientUpdaterTransport({
    HttpClient? client,
    Duration connectionTimeout = const Duration(seconds: 10),
  }) : _client = client ?? HttpClient() {
    _client
      ..connectionTimeout = connectionTimeout
      ..autoUncompress = false
      ..idleTimeout = const Duration(seconds: 5);
  }

  final HttpClient _client;

  @override
  Future<UpdaterHttpResponse> send(Uri uri, Map<String, String> headers) async {
    final request = await _client.getUrl(uri);
    request
      ..followRedirects = false
      ..maxRedirects = 0;
    headers.forEach(request.headers.set);
    final response = await request.close();
    final responseHeaders = <String, String>{};
    response.headers.forEach((name, values) {
      if (values.isNotEmpty) {
        responseHeaders[name.toLowerCase()] = values.first;
      }
    });
    return UpdaterHttpResponse(
      statusCode: response.statusCode,
      headers: responseHeaders,
      body: response,
    );
  }

  @override
  void close() => _client.close(force: true);
}
