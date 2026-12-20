// Dart only: the start and stop of what the isolates of the server share (realtime, WebSockets and cron jobs).
import 'package:dox_core/dox_core.dart' as dox;

import 'package:pocketdox/app/services/realtime_hub.service.dart';
import 'package:pocketdox/app/services/websocket.service.dart';
import 'package:pocketdox/config/serve.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/cron_share.dart';

/// Connects the isolates for realtime, WebSockets and cron jobs. It needs the app of the PocketProvider, so it is
/// listed after it. Dox copies it to the isolates, so it only has plain options.
class RealtimeProvider extends dox.DoxProvider {
  RealtimeProvider({this.allowedOrigins = const <String>['*']});

  /// The CORS origins of the WebSockets, see [ServeConfig.allowedOrigins].
  final List<String> allowedOrigins;

  /// Static, because Dox copies the provider again to an isolate that restarts after a crash.
  static BaseApp? _app;

  @override
  void setup() {
    final BaseApp app = _app = dox.Dox().ioc.get<BaseApp>();
    RealtimeHub.of(app).start();
    CronShare.of(app).start();
    SocketHub.of(app)
      ..allowedOrigins = allowedOrigins
      ..start();
  }

  @override
  void shutdown() {
    final BaseApp? app = _app;
    if (app == null) return;
    RealtimeHub.of(app).stop();
    CronShare.of(app).stop();
    SocketHub.of(app).stop();
  }
}
