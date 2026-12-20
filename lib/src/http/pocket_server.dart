// Dart only: the HTTP server of Dox, with body limits that can change.
import 'dart:io';

import 'package:dox_core/dox_core.dart' as dox;
import 'package:dox_core/server/adapter/native_server_adapter.dart' show NativeServerAdapter;

import '../../app/http/middleware/body_limit.middleware.dart' show noBodyLimit;

/// The native server of Dox. It has one body limit from start to end, but ours change with the collections and
/// settings. So Dox checks the limit of each request (see PocketConfig.maxBodySize), before it reads the body.
class PocketServer extends NativeServerAdapter {
  const PocketServer();

  @override
  Future<HttpServer> bind(int port, Object? address, dox.ServerSettings s) => super.bind(
    port,
    address,
    dox.ServerSettings(
      maxBodySize: noBodyLimit,
      maxMultipartSize: noBodyLimit,
      bodyTimeout: s.bodyTimeout,
      idleTimeout: s.idleTimeout,
      maxConnections: s.maxConnections,
      compress: s.compress,
      compressLevel: s.compressLevel,
      maxConcurrentStreams: s.maxConcurrentStreams,
      tlsHandshakesPerTick: s.tlsHandshakesPerTick,
      fileThreads: s.fileThreads,
      minBodyRate: s.minBodyRate,
      minBodyRateGrace: s.minBodyRateGrace,
      http2: s.http2,
      tls: s.tls,
    ),
  );
}
