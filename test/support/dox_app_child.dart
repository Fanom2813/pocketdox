// Dart only: the child process of test/apis/dox_app_start_test.dart, a small Dox app with PocketDox in it.
// Arguments: the data directory and the port.
import 'package:dox_core/dox_core.dart';
import 'package:pocketdox/pocketdox.dart'
    show App, BaseApp, PocketConfig, PocketProvider, PocketServer, Record, ServeEvent, defaultPlugins;

class _ApiRouter extends Router {
  @override
  void register() => Route.get(
    '/isolate',
    (DoxRequest req) => <String, Object?>{
      'id': Dox().isolateId,
      'collections': PocketProvider.app.cachedCollections?.list.length,
    },
  );
}

// (the default installer opens the browser)
void _setup(BaseApp app) => app.onServe().bindFunc((ServeEvent e) {
  e.installerFunc = (App _, Record _, String baseURL) => print('installer $baseURL');
  return e.next();
});

Future<void> main(List<String> args) async {
  Dox().initialize(
    PocketConfig(
      host: '127.0.0.1',
      port: int.parse(args[1]),
      isolates: 4,
      routers: <Router>[_ApiRouter()],
      provider: PocketProvider(dataDir: args[0], setup: defaultPlugins(hooksWatch: false, setup: _setup)),
    ),
  );
  await Dox().startServer(server: const PocketServer());
}
