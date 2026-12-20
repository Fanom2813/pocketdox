// Ported from: apis/serve.go
//
// Go starts one http.Server. Here Dox starts the server: one isolate per CPU, each with its own app, its own
// database connections and its own JavaScript engine. Dox calls the provider below in every isolate before it
// takes requests, and again when the server stops.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dox_core/dox_core.dart' as dox;
import 'package:dox_core/server/adapter/native_server_adapter.dart' show NativeServerAdapter;
import 'package:path/path.dart' as p;

import '../core/base.dart';
import '../core/cron_share.dart';
import '../core/errors.dart';
import '../core/event_request.dart';
import '../core/events.dart';
import '../core/serve_event.dart';
import '../tools/color.dart';
import '../tools/hook/hook.dart';
import '../tools/router/router.dart';
import '../tools/security/security.dart';
import '../ui/ui.dart';
import 'base.dart';
import 'cert_manager.dart';
import 'dox_routes.dart';
import 'extensions.dart';
import 'installer.dart';
import 'middlewares.dart';
import 'middlewares_body_limit.dart';
import 'middlewares_cors.dart';
import 'middlewares_gzip.dart';
import 'realtime_hub.dart';
import 'static.dart';
import 'websocket.dart';

/// Prepares the app of an isolate (hooks, routes, plugins) before its bootstrap.
///
/// It goes to the other isolates, so it must be a top level or static function.
typedef AppSetup = FutureOr<void> Function(BaseApp app);

/// ServeConfig defines a configuration struct for [serve].
class ServeConfig {
  const ServeConfig({
    this.showStartBanner = false,
    this.httpAddr = '',
    this.httpsAddr = '',
    this.certificateDomains = const <String>[],
    this.allowedOrigins = const <String>['*'],
    this.isolates,
  });

  /// ShowStartBanner indicates whether to show or hide the server start console message.
  final bool showStartBanner;

  /// HttpAddr is the TCP address to listen for the HTTP server (eg. "127.0.0.1:80").
  final String httpAddr;

  /// HttpsAddr is the TCP address to listen for the HTTPS server (eg. "127.0.0.1:443").
  final String httpsAddr;

  /// Optional domains list to use when issuing the TLS certificate.
  ///
  /// If not set, the host from the bound server address will be used.
  ///
  /// For convenience, for each "non-www" domain a "www" entry and
  /// redirect will be automatically added.
  final List<String> certificateDomains;

  /// AllowedOrigins is an optional list of CORS origins (default to "*").
  final List<String> allowedOrigins;

  /// The number of isolates (threads) that answer requests. Default: one per CPU, up to 8.
  final int? isolates;

  /// The address of the app itself. With HTTPS the HTTP one only redirects.
  String get mainAddr => httpsAddr == '' ? httpAddr : httpsAddr;

  /// The names for the certificate, without the implicit "www" ones.
  List<String> get _ownNames =>
      certificateDomains.isEmpty ? <String>[_splitAddr(mainAddr).$1 ?? ''] : certificateDomains;

  /// The "www" names that are redirected to the name without it.
  List<String> get wwwNames => <String>[
    for (final String host in _ownNames)
      if (!host.startsWith('www.') && !_ownNames.contains('www.$host')) 'www.$host',
  ];

  /// All host names of the server.
  List<String> get hostNames => <String>[..._ownNames, ...wwwNames];
}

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

  _primaryApp = app;
  final (String? host, int port) = _splitAddr(config.mainAddr);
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
    provider: PocketProvider(
      app.config,
      config,
      setup,
    ),
  );
  dox.Dox()
    ..initialize(doxConfig)
    ..onServerStarted(_onStarted);
  await dox.Dox().startServer(server: const _PocketServer());
}

/// The app that the main isolate already has.
BaseApp? _primaryApp;

ServeEvent? _serveEvent;

void _onStarted(Uri url) {
  final ServeEvent? e = _serveEvent;
  if (e == null) return;
  final ServeConfig config = e.config;
  final String baseURL = config.httpsAddr == ''
      ? 'http://${_serverAddrToHost(e.addr)}'
      : 'https://${config.certificateDomains.isEmpty ? _serverAddrToHost(e.addr) : config.certificateDomains.first}';
  e.startBannerFunc?.call(baseURL);
  final App app = e.app;
  unawaited(_startCertificates(app, config));
  unawaited(
    loadInstaller(app, baseURL, e.installerFunc).catchError((Object err) {
      app.logger().warn('Failed to initialize installer', <Object?>['error', err]);
    }),
  );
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
    final (String? host, int port) = _splitAddr(config.httpAddr);
    await manager.serveHTTP(host, port);
  } on SocketException catch (err) {
    app.logger().error('Failed to start the HTTP server for the redirects', <Object?>['error', '$err']);
  }
  manager.start(
    onNew: () => dox.Dox().server.reloadCertificate(),
    log: (String message, Object? err) => app.logger().error(message, <Object?>['error', '$err']),
  );
}

(String?, int) _splitAddr(String addr) {
  final int colon = addr.lastIndexOf(':');
  final String portText = colon < 0 ? '' : addr.substring(colon + 1);
  final int? port = switch (portText) {
    '' || 'http' => 80,
    'https' => 443,
    _ => int.tryParse(portText),
  };
  if (port == null) throw AppError('listen tcp: invalid address "$addr"');
  String host = colon < 0 ? addr : addr.substring(0, colon);
  if (host.startsWith('[') && host.endsWith(']')) host = host.substring(1, host.length - 1);
  return (host == '' ? null : host, port);
}

/// serverAddrToHost loosely converts http.Server.Addr string into a host to print.
String _serverAddrToHost(String addr) =>
    addr == '' || addr.endsWith(':http') || addr.endsWith(':https') ? '127.0.0.1' : addr;

/// The native server of Dox. It has one body limit from start to end, but ours change with the collections and
/// settings. So Dox checks the limit of each request (see [PocketConfig.maxBodySize]), before it reads the body.
class _PocketServer extends NativeServerAdapter {
  const _PocketServer();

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

/// The Dox config of a PocketBase server.
class PocketConfig extends dox.AppConfig {
  PocketConfig({
    super.host,
    int port = 0,
    int? isolates,
    PocketProvider? provider,
    String? certificatePath,
    String? keyPath,
  }) : super(
        // Dox signs sessions and links with it, PocketBase has neither
        appKey: randomString(32),
        serverPort: port,
        http2: certificatePath != null,
        tls: certificatePath == null ? null : dox.TlsOptions(certificatePath: certificatePath, keyPath: keyPath!),
        // The Dart VM runs at most 8 isolates of one program at the same time, more only cost memory.
        totalIsolate: isolates ?? min(Platform.numberOfProcessors, 8),
        providers: <dox.DoxProvider>[?provider],
        routers: <dox.Router>[_PocketRouter()],
        exceptionHandler: const PocketExceptionHandler(),
        // higher defaults to accommodate large file uploads/downloads
        bodyTimeout: const Duration(minutes: 5),
        shutdownTimeout: const Duration(seconds: 1),
      );

  // the limits depend on the collections, so Dox gets the current ones for every request
  @override
  int get maxBodySize => maxRequestBody();

  @override
  int get maxMultipartSize => maxRequestBody();
}

/// The routes of this isolate, between the setup of the provider and the start of the router.
DoxRoutes? _routes;

class _PocketRouter extends dox.Router {
  @override
  void register() => _routes?.register();
}

/// Starts and stops the app of each isolate. It is copied to the isolates, so it only has plain options.
class PocketProvider extends dox.DoxProvider {
  PocketProvider(this._appConfig, this._config, this._setup);

  final BaseAppConfig _appConfig;
  final ServeConfig _config;
  final AppSetup? _setup;

  static BaseApp? _app;

  @override
  Future<void> setup() async {
    final BaseApp app = _app = _primaryApp ?? await _newApp();
    useBodyLimitsOf(app);
    RealtimeHub.of(app).start();
    CronShare.of(app).start();
    SocketHub.of(app)
      ..allowedOrigins = _config.allowedOrigins
      ..start();

    final ServeEvent event = ServeEvent()
      ..app = app
      ..addr = _config.mainAddr
      ..config = _config
      ..router = newServeRouter(app, _config)
      ..installerFunc = defaultInstallerFunc
      ..startBannerFunc = _config.showStartBanner ? _defaultStartBannerFunc : null;

    // trigger the OnServe hook
    await app.onServe().trigger(event, (ServeEvent e) {
      _serveEvent = e;
      _routes = DoxRoutes(e.app, e.router);
    });
    if (_routes == null) {
      throw const AppError('The OnServe router was not initialized. Did you forget to call the ServeEvent.next() method?');
    }
  }

  Future<BaseApp> _newApp() async {
    final BaseApp app = BaseApp(
      BaseAppConfig(
        dataDir: _appConfig.dataDir,
        encryptionEnv: _appConfig.encryptionEnv,
        isDev: _appConfig.isDev,
        queryTimeout: _appConfig.queryTimeout,
        isolate: dox.Dox().isolateId - 1,
      ),
    );
    await _setup?.call(app);
    await app.bootstrap();
    return app;
  }

  @override
  Future<void> shutdown() async {
    final BaseApp? app = _app;
    if (app == null) return;
    RealtimeHub.of(app).stop();
    CronShare.of(app).stop();
    SocketHub.of(app).stop();
    await app.onTerminate().trigger(
      TerminateEvent()..app = app,
      (TerminateEvent e) => e.app.clearBootstrap(),
    );
  }
}

/// The default router with everything that only a real server has: CORS and the Dashboard.
Router<RequestEvent> newServeRouter(App app, ServeConfig config) {
  final Router<RequestEvent> pbRouter = newRouter(app)
    ..bind(<Handler<RequestEvent>>[
      cors(
        CORSConfig(
          allowOrigins: config.allowedOrigins.isEmpty ? const <String>['*'] : config.allowedOrigins,
          allowMethods: const <String>['GET', 'HEAD', 'PUT', 'PATCH', 'POST', 'DELETE'],
        ),
      ),
    ]);

  final StaticFiles? ui = dashboard;
  if (ui != null) {
    pbRouter.get('/_/{path...}', staticFiles(ui))
      ..bindFunc((RequestEvent e) {
        // exclude root path
        setUIHeaders(e, cache: e.pathValue(staticWildcardParam) != '');
        return e.next();
      })
      ..bind(<Handler<RequestEvent>>[gzip()]);
  }

  // implicit www->non-www redirect(s)
  final List<String> wwwRedirects = config.wwwNames;
  if (wwwRedirects.isNotEmpty) pbRouter.bind(<Handler<RequestEvent>>[wwwRedirect(wwwRedirects)]);

  return pbRouter;
}

void _defaultStartBannerFunc(String baseURL) {
  String two(int n) => '$n'.padLeft(2, '0');
  final DateTime d = DateTime.now();
  final String date =
      '${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  stdout.writeln(bold(green('$date Server started at ${cyan(baseURL)}')));
  if (dashboard != null) stdout.writeln('> Dashboard: ${cyan('$baseURL/_/')}');
  stdout.writeln('> REST API:  ${cyan('$baseURL/api/')}');
}
