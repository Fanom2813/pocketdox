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
  Future<HttpServer> bind(int port, Object? address, dox.ServerSettings settings) => super.bind(
    port,
    address,
    dox.ServerSettings(
      maxBodySize: noBodyLimit,
      maxMultipartSize: noBodyLimit,
      bodyTimeout: settings.bodyTimeout,
      idleTimeout: settings.idleTimeout,
      maxConnections: settings.maxConnections,
      compress: settings.compress,
      compressLevel: settings.compressLevel,
      maxConcurrentStreams: settings.maxConcurrentStreams,
      tlsHandshakesPerTick: settings.tlsHandshakesPerTick,
      fileThreads: settings.fileThreads,
      minBodyRate: settings.minBodyRate,
      minBodyRateGrace: settings.minBodyRateGrace,
      http2: settings.http2,
      tls: settings.tls,
    ),
  );
}
