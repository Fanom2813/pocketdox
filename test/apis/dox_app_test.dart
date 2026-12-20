// Dart only: PocketDox as a part of a normal Dox app, with its own controllers, routes and errors (see docs/dox.md).
import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:path/path.dart' as p;
import 'package:pocketdox/pocketdox.dart' hide Route, Router, RouterGroup;
import 'package:pocketdox/pocketdox.dart' as pb show Router;
import 'package:pocketdox/src/http/dox_routes.dart';
import 'package:test/test.dart';

import '../support/test_app.dart' show tempDirClone, testDataDir;

class _PostController {
  static Map<String, Object?> index(DoxRequest req) {
    final BaseApp app = PocketProvider.app;
    return <String, Object?>{
      'titles': <String>[for (final Record r in app.findAllRecords('demo2')) r.getString('title')]..sort(),
    };
  }

  static Object show(int id) => <String, Object?>{'id': id};
}

class _ApiRouter extends Router {
  @override
  String get prefix => 'api';

  @override
  void register() {
    Route.get('/posts', _PostController.index);
    Route.get('/posts/{id}', _PostController.show);
    Route.get('/health', (DoxRequest req) => 'my own health');
  }
}

ServeEvent? _serveEvent;

void _setup(BaseApp app) {
  app.onServe().bindFunc((ServeEvent e) {
    _serveEvent = e;
    e.router.get('/from-hook', (RequestEvent e) => e.string(200, 'hook'));
    return e.next();
  });
}

void main() {
  late DoxTestClient client;
  late Directory root;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('pd_dox_app_');
    final String data = p.join(root.path, 'pb_data');
    await Directory(await tempDirClone(testDataDir)).rename(data);
    final File hook = File(p.join(root.path, 'pb_hooks', 'main.pb.js'));
    await hook.create(recursive: true);
    await hook.writeAsString('routerAdd("GET", "/from-js", (e) => e.json(200, { js: true }))');

    client = await DoxTestClient.start(
      PocketConfig(
        routers: <Router>[_ApiRouter()],
        provider: PocketProvider(
          dataDir: data,
          encryptionEnv: 'pb_test_env',
          setup: defaultPlugins(hooksWatch: false, setup: _setup),
        ),
      ),
    );
  });

  tearDownAll(() async {
    await client.close();
    if (root.existsSync()) await root.delete(recursive: true);
  });

  Future<TestResponse> get(String url) => client.send('GET', url);

  Future<void> expectAll() async {
    // the routes of the app
    final TestResponse posts = await get('/api/posts');
    expect(posts.status, 200, reason: posts.body);
    expect((jsonDecode(posts.body) as Map<String, Object?>)['titles'], <String>['test1', 'test2', 'test3']);
    expect(jsonDecode((await get('/api/posts/5')).body), <String, Object?>{'id': 5});
    // its route wins over the one of PocketDox
    expect((await get('/api/health')).body, 'my own health');

    // the routes of PocketDox
    final TestResponse records = await get('/api/collections/demo2/records?fields=id');
    expect(records.status, 200, reason: records.body);
    expect((jsonDecode(records.body) as Map<String, Object?>)['totalItems'], 3);
    expect((await get('/api/settings')).status, 401);
    expect((await get('/from-hook')).body, 'hook');
    expect(jsonDecode((await get('/from-js')).body), <String, Object?>{'js': true});
    expect((await get('/_/')).status, isIn(<int>[200, 404])); // (404 without the Dashboard files)

    final TestResponse missing = await get('/missing');
    expect(missing.status, 404);
    expect(jsonDecode(missing.body), <String, Object?>{
      'data': <String, Object?>{},
      'message': "The requested resource wasn't found.",
      'status': 404,
    });
  }

  test('the routes of both work', expectAll);

  test('the routes of the app stay when the ones of PocketDox change', () async {
    final pb.Router<RequestEvent> router = _serveEvent!.router;
    // (what a changed hooks file does)
    for (int i = 0; i < 3; i++) {
      router.get('/late$i', (RequestEvent e) => e.string(200, 'late'));
      DoxRoutes(PocketProvider.app, router).register();
    }
    expect((await get('/late2')).body, 'late');
    await expectAll();

    final int before = Route().routes.length;
    DoxRoutes(PocketProvider.app, router).register();
    expect(Route().routes.length, before);
    expect(Route().fallbacks, hasLength(1));
    await expectAll();
  });

  test('the app is in the container', () => expect(Dox().ioc.get<BaseApp>(), same(PocketProvider.app)));
}
