// Partial port of: apis/middlewares_gzip.go (missing: compression of a response that is flushed, it goes out as it is)
//
// -------------------------------------------------------------------
// This middleware is ported from echo/middleware to minimize the breaking
// changes and differences in the API behavior from earlier PocketBase versions
// (https://github.com/labstack/echo/blob/ec5b858dab6105ab4c3ed2627d1ebdfb6ae1ecb8/middleware/compress.go).
//
// The MIT License (MIT)
// Copyright (c) 2021 LabStack
// -------------------------------------------------------------------
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart' show JSON;
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/tools/filesystem/sniff.dart';
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:pocketdox/src/tools/router/response.dart';

const String _gzipScheme = 'gzip';

const String defaultGzipMiddlewareId = 'pbGzip';

/// GzipConfig defines the config for Gzip middleware.
class GzipConfig {
  const GzipConfig({this.level = -1, this.minLength = 0});

  /// Gzip compression level.
  final int level;

  /// Length threshold before gzip compression is applied.
  ///
  /// Most of the time you will not need to change the default. Compressing
  /// a short response might increase the transmitted data because of the
  /// gzip format overhead. Compressing the response will also consume CPU
  /// and time on the server and the client (for decompressing). Depending on
  /// your use case such a threshold might be useful.
  ///
  /// See also:
  /// https://webmasters.stackexchange.com/questions/31750/what-is-recommended-minimum-object-size-for-gzip-performance-benefits
  final int minLength;
}

/// Gzip returns a middleware which compresses HTTP response using Gzip compression scheme.
Handler<RequestEvent> gzip([GzipConfig config = const GzipConfig()]) {
  if (config.level < -2 || config.level > 9) throw ArgumentError('invalid gzip level');
  final GZipCodec codec = GZipCodec(level: config.level < 1 ? -1 : config.level);

  return Handler<RequestEvent>(
    id: defaultGzipMiddlewareId,
    func: (RequestEvent e) {
      e.response.header().add('Vary', 'Accept-Encoding');
      if (!e.requestHeader('accept-encoding').contains(_gzipScheme)) return e.next();

      final FutureOr<void> result = e.next();
      if (result is Future<void>) return result.then((_) => _compress(e.response, codec, config.minLength));
      _compress(e.response, codec, config.minLength);
    },
  );
}

/// A bigger body is compressed piece by piece, so it does not stop the other requests.
const int _atOnce = 32 << 10;

void _compress(ResponseWriter w, GZipCodec codec, int minLength) {
  // (the head of a flushed answer is out)
  if (w.streaming) return;
  final Object? body = w.body;
  final ResponseHeader h = w.sentHeader;
  // nothing to compress, or something that is compressed already
  if (body == null || h.get('Content-Encoding') != '') return;

  if (body is Stream<List<int>>) {
    h.del('Content-Length');
    h.set('Content-Encoding', _gzipScheme);
    w.body = body.transform(codec.encoder);
    return;
  }
  final List<int> bytes = switch (body) {
    String() => utf8.encode(body),
    List<int>() => body,
    _ => JSON.bytes(body),
  };
  if (bytes.isEmpty || bytes.length < minLength) return;
  if (h.get('Content-Type') == '') h.set('Content-Type', detectContentType(bytes));
  h.del('Content-Length');
  h.set('Content-Encoding', _gzipScheme);
  w.body = bytes.length <= _atOnce ? codec.encode(bytes) : _pieces(bytes).transform(codec.encoder);
}

Stream<List<int>> _pieces(List<int> bytes) async* {
  for (int i = 0; i < bytes.length; i += _atOnce) {
    yield bytes.sublist(i, i + _atOnce > bytes.length ? bytes.length : i + _atOnce);
  }
}
