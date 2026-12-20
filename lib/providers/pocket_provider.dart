// Ported from: apis/serve.go (what runs when the server starts and stops)
import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart' as dox;

import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart' show useBodyLimitsOf;
import 'package:pocketdox/app/services/installer.dart';
import 'package:pocketdox/app/services/realtime_hub.dart';
import 'package:pocketdox/app/services/websocket.dart';
import 'package:pocketdox/config/serve.dart';
import 'package:pocketdox/routes/pocket_router.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/cron_share.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/http/dox_routes.dart';
import 'package:pocketdox/src/native/bindings.dart' show raiseOpenFiles;
import 'package:pocketdox/src/native/shared.dart';
import 'package:pocketdox/src/tools/color.dart';
import 'package:pocketdox/src/ui/ui.dart';

/// Starts and stops the app of each isolate. Dox copies it to the isolates, so it only has plain options.
class PocketProvider extends dox.DoxProvider {
  /// For a Dox app of your own. [setup] adds the hooks, routes and plugins, see [AppSetup] and `defaultPlugins`.
  PocketProvider({
    required String dataDir,
    String encryptionEnv = '',
    bool isDev = false,
    Duration queryTimeout = const Duration(seconds: 30),
    ServeConfig serve = const ServeConfig(),
    AppSetup? setup,
  }) : this._(
         BaseAppConfig(dataDir: dataDir, encryptionEnv: encryptionEnv, isDev: isDev, queryTimeout: queryTimeout),
         serve,
         setup,
       );

  PocketProvider._(this._appConfig, this._config, this._setup);

  /// For a program that has already started [app], with the latest migrations.
  factory PocketProvider.forApp(BaseApp app, ServeConfig config, {AppSetup? setup}) {
    _primaryApp = app;
    app.sharedStore().setRaw(_startedKey, 'done');
    return PocketProvider._(app.config, config, setup);
  }

  final BaseAppConfig _appConfig;
  final ServeConfig _config;
  final AppSetup? _setup;

  /// The app that the main isolate already has.
  static BaseApp? _primaryApp;

  static BaseApp? _app;

  /// The app of this isolate, for your own controllers. It has the current collections.
  static BaseApp get app {
    final BaseApp? app = _app;
    if (app == null) throw StateError('PocketDox has not started: add a PocketProvider to the config of Dox');
    final FutureOr<void> sync = app.syncShared();
    if (sync is Future<void>) unawaited(sync);
    return app;
  }

  @override
  Future<void> setup() async {
    final BaseApp app = _app = _primaryApp ?? await _newApp();
    dox.Dox().ioc.instance<BaseApp>(app);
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
    bool finished = false;
    await app.onServe().trigger(event, (ServeEvent e) {
      finished = true;
      PocketRouter.routes = DoxRoutes(e.app, e.router);
      if (dox.Dox().isPrimary) dox.Dox().onServerStarted((Uri url) => _onStarted(e, url));
    });
    if (!finished) {
      throw const AppError('The OnServe router was not initialized. Did you forget to call the ServeEvent.next() method?');
    }
  }

  Future<BaseApp> _newApp() async {
    if (dox.Dox().isPrimary) raiseOpenFiles();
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

    // the isolates start together, but only one of them can run the migrations
    final SharedStore store = app.sharedStore();
    while (true) {
      if (store.addRaw(_startedKey, 'running')) {
        try {
          await app.bootstrap();
          await app.runAllMigrations();
          store.setRaw(_startedKey, 'done');
          return app;
        } catch (_) {
          store.remove(_startedKey);
          rethrow;
        }
      }
      if (store.getRaw(_startedKey) == 'done') break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await app.bootstrap();
    return app;
  }

  static const String _startedKey = '@pocketdox:started';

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

void _onStarted(ServeEvent e, Uri url) {
  final ServeConfig config = e.config;
  final String baseURL = switch (config) {
    // (the address is in the config of the Dox app)
    ServeConfig(httpAddr: '', httpsAddr: '') => '$url'.replaceFirst(RegExp(r'/+$'), ''),
    ServeConfig(httpsAddr: '') => 'http://${_serverAddrToHost(e.addr)}',
    _ => 'https://${config.certificateDomains.isEmpty ? _serverAddrToHost(e.addr) : config.certificateDomains.first}',
  };
  e.startBannerFunc?.call(baseURL);
  final App app = e.app;
  unawaited(
    loadInstaller(app, baseURL, e.installerFunc).catchError((Object err) {
      app.logger().warn('Failed to initialize installer', <Object?>['error', err]);
    }),
  );
}

/// serverAddrToHost loosely converts http.Server.Addr string into a host to print.
String _serverAddrToHost(String addr) =>
    addr == '' || addr.endsWith(':http') || addr.endsWith(':https') ? '127.0.0.1' : addr;

void _defaultStartBannerFunc(String baseURL) {
  String two(int n) => '$n'.padLeft(2, '0');
  final DateTime d = DateTime.now();
  final String date =
      '${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  stdout.writeln(bold(green('$date Server started at ${cyan(baseURL)}')));
  if (dashboard != null) stdout.writeln('> Dashboard: ${cyan('$baseURL/_/')}');
  stdout.writeln('> REST API:  ${cyan('$baseURL/api/')}');
}
