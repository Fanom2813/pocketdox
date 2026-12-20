// Ported from: apis/serve.go
//
// Go starts one http.Server. Here Dox starts the server: one isolate per CPU, each with its own app, its own
// database connections and its own JavaScript engine (see lib/providers/pocket_provider.dart).
import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart' as dox;
import 'package:path/path.dart' as p;

import '../app/services/cert_manager.service.dart';
import '../config/app.dart';
import '../config/serve.dart';
import '../providers/pocket_provider.dart';
import 'core/base.dart';
import 'http/pocket_server.dart';

export '../config/serve.dart';

/// Serve starts a new app web server.
///
/// NB! The app should be bootstrapped before starting the web server.
///
/// [setup] prepares the apps of the other isolates the same way as [app].
///
/// Example:
///
///	await app.bootstrap();
///	await serve(app, const ServeConfig(httpAddr: '127.0.0.1:8080'));
Future<void> serve(BaseApp app, ServeConfig config, {AppSetup? setup}) async {
  // ensure that the latest migrations are applied before starting the server
  await app.runAllMigrations();

  final (String? host, int port) = splitAddr(config.mainAddr);
  if (config.httpsAddr != '') {
    _certManager = CertManager(
      dir: p.join(app.dataDir(), localAutocertCacheDirName),
      names: config.hostNames,
    );
    await _certManager!.prepare();
  }
  final PocketConfig doxConfig = PocketConfig(
    host: host,
    port: port,
    isolates: config.isolates,
    certificatePath: _certManager?.certificatePath,
    keyPath: _certManager?.keyPath,
    provider: PocketProvider.forApp(app, config, setup: setup),
  );
  dox.Dox()
    ..initialize(doxConfig)
    ..onServerStarted((Uri _) => unawaited(_startCertificates(app, config)));
  await dox.Dox().startServer(server: const PocketServer());
}

CertManager? _certManager;

Future<void> _startCertificates(App app, ServeConfig config) async {
  final CertManager? manager = _certManager;
  if (manager == null) return;
  if (config.httpAddr == '') {
    if (manager.names.isNotEmpty) {
      app.logger().error('A TLS certificate needs the --http address too, the public port 80 must lead to it');
    }
    return;
  }
  try {
    // an additional HTTP server for redirecting the traffic to the HTTPS version
    final (String? host, int port) = splitAddr(config.httpAddr);
    await manager.serveHTTP(host, port);
  } on SocketException catch (err) {
    app.logger().error('Failed to start the HTTP server for the redirects', <Object?>['error', '$err']);
  }
  manager.start(
    onNew: () => dox.Dox().server.reloadCertificate(),
    log: (String message, Object? err) => app.logger().error(message, <Object?>['error', '$err']),
  );
}
