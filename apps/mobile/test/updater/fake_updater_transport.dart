// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:mobile/features/updater/data/services/updater_http_transport.dart';

typedef FakeUpdaterHandler = Future<UpdaterHttpResponse> Function(
  Uri uri,
  Map<String, String> headers,
);

/// Scriptable [UpdaterHttpTransport] that records every request.
final class FakeUpdaterTransport implements UpdaterHttpTransport {
  FakeUpdaterTransport(this.handler);

  FakeUpdaterHandler handler;

  final List<Uri> requests = <Uri>[];
  final List<Map<String, String>> requestHeaders = <Map<String, String>>[];
  bool closed = false;

  @override
  Future<UpdaterHttpResponse> send(Uri uri, Map<String, String> headers) {
    requests.add(uri);
    requestHeaders.add(Map<String, String>.from(headers));
    return handler(uri, headers);
  }

  @override
  void close() {
    closed = true;
  }
}

UpdaterHttpResponse fakeResponse({
  int statusCode = 200,
  String body = '',
  Map<String, String> headers = const <String, String>{},
  List<List<int>>? chunks,
  Stream<List<int>>? stream,
}) {
  final responseStream =
      stream ??
      (chunks != null
          ? Stream<List<int>>.fromIterable(chunks)
          : Stream<List<int>>.value(utf8.encode(body)));
  return UpdaterHttpResponse(
    statusCode: statusCode,
    headers: headers,
    body: responseStream,
  );
}

UpdaterHttpResponse fakeRedirect(String? location, {int statusCode = 302}) {
  return fakeResponse(
    statusCode: statusCode,
    headers: <String, String>{'location': ?location},
  );
}

/// A body stream whose chunks the test controls and whose cancellation is
/// observable.
final class ControllableBody {
  ControllableBody({this.onCancel}) {
    controller = StreamController<List<int>>(
      sync: true,
      onListen: () {
        if (!listened.isCompleted) listened.complete();
      },
      onCancel: () {
        _cancelled = true;
        onCancel?.call();
      },
    );
  }

  final void Function()? onCancel;
  late final StreamController<List<int>> controller;
  final Completer<void> listened = Completer<void>();
  bool _cancelled = false;

  /// Whether the consumer cancelled the stream.
  bool get cancelled => _cancelled;

  Stream<List<int>> get stream => controller.stream;

  void add(List<int> chunk) => controller.add(chunk);

  Future<void> close() => controller.close();

  void addError(Object error) {
    controller.addError(error);
  }
}

/// Convenience for building a deterministic payload of [length] bytes.
Uint8List fakeApkBytes(int length, {int seed = 1}) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = (i * 31 + seed) & 0xff;
  }
  return bytes;
}
