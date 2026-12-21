// Dart only: PocketBase has one memory for all goroutines. Here every isolate has its own app, so this starts a real
// server with three of them and checks that a change in one isolate counts in the others.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/dox_core.dart' show Dox;
import 'package:pocketdox/src/serve.dart';
import 'package:pocketdox/src/core/backup.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/cron_share.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/plugins/jsvm/jsvm.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

const int _count = 3;

/// The routes of every isolate. (Top-level, because it is sent to them.)
Future<void> _setup(BaseApp app) async {
  await registerJsvm(
    app,
    JsvmConfig(
      hooksDir: '${app.dataDir()}/no_hooks',
      migrationsDir: '${app.dataDir()}/no_migrations',
      embedded: const <String, String>{
        'pb_hooks/main.pb.js': r'''
          const note = (name) => $os.writeFile(`${$app.dataDir()}/${name}_${$security.randomString(10)}`, "", 0o644);
          onBootstrap((e) => {
            e.next();
            note("bootstrap");
            $app.settings().meta.senderAddress = $security.randomString(10).toLowerCase() + "@example.com";
          });
          onBootstrapClear((e) => { note("clear"); e.next(); });
          onTerminate((e) => { note("terminate"); e.next(); });
          onSettingsReload((e) => {
            e.next();
            const id = $security.randomString(10);
            $app.store().set("reload_" + id, 1);
            $app.settings().meta.senderName = "sender_" + id;
          });
        ''',
      },
    ),
  );
  app.cron()
    ..setInterval(const Duration(seconds: 1))
    ..add('early', '* * * * *', () => _note(app, 'ticks'));
  app.onFilesystemNewWriter().bindFunc((FilesystemNewWriterEvent e) {
    if (e.event.fileKey.contains('/thumbs_')) app.sharedStore().setRaw('thumb_${Dox().isolateId}', e.event.fileKey);
    return e.next();
  });
  app.onBackupCreate().bindFunc((BackupEvent e) {
    if (e.name != 'crash.zip') return e.next();
    app.sharedStore().setRaw('crashed', 'true');
    Isolate.exit();
  });
  app.onServe().bindFunc((ServeEvent se) {
    se.router
      ..get('/isolate', (RequestEvent e) => e.json(200, <String, Object?>{'id': Dox().isolateId}))
      ..get('/limited', (RequestEvent e) => e.noContent(204))
      ..post('/cron', (RequestEvent e) {
        CronShare.of(e.app)
          ..add('late', '0 0 1 1 *', () => _note(e.app, 'runs'))
          ..add('broken', '0 0 1 1 *', () async {
            _note(e.app, 'failures');
            await null;
            throw StateError('the job failed');
          });
        e.noContent(204);
      })
      // a change that the model hooks do not see, so the code reloads the caches itself
      ..post('/raw/{rule}', (RequestEvent e) async {
        Future<void> change(App app) async {
          await app.db().newQuery("UPDATE _collections SET listRule = ${e.pathValue('rule') == 'open' ? "''" : 'NULL'} WHERE name = 'demo2'").execute();
          await app
              .db()
              .newQuery("UPDATE _params SET value = json_set(value, '\$.meta.appName', 'raw_${e.pathValue('rule')}') WHERE id = 'settings'")
              .execute();
          app.reloadCachedCollections();
          await app.reloadSettings();
        }

        if (e.uri.queryParameters.containsKey('tx')) {
          await e.app.runInTransaction((App txApp) async {
            await change(txApp);
            // (an isolate that reloads now gets the state before the commit)
            await Future<void>.delayed(const Duration(milliseconds: 200));
          });
        } else {
          await change(e.app);
        }
        e.noContent(204);
      })
      ..get('/reloads', (RequestEvent e) {
        e.json(200, <String, Object?>{
          'runs': e.app.sharedStore().keys().where((String k) => k.startsWith('js:reload_')).length,
          'sender': e.app.settings().meta.senderName,
          'address': e.app.settings().meta.senderAddress,
        });
      })
      ..get('/backup', (RequestEvent e) {
        e.json(200, <String, Object?>{
          'active': activeBackupName(e.app),
          'crashed': e.app.sharedStore().getRaw('crashed') != null,
        });
      })
      ..get('/thumbs', (RequestEvent e) {
        e.json(200, <String>[
          for (final String k in e.app.sharedStore().keys())
            if (k.startsWith('thumb_')) k,
        ]);
      })
      ..get('/notes/{name}', (RequestEvent e) => e.json(200, _notes(e.app, e.pathValue('name'))));
    return se.next();
  });
}

/// Which isolates have run a job, for all isolates to see.
List<Object?> _notes(App app, String name) => jsonDecode(app.sharedStore().getRaw(name) ?? '[]') as List<Object?>;

void _note(App app, String name) =>
    app.sharedStore().setRaw(name, jsonEncode(<Object?>[..._notes(app, name), Dox().isolateId]));

/// One connection, so all of its requests go to the same isolate.
class _Client {
  _Client(this._base, this._token);

  final Uri _base;
  final String _token;
  final HttpClient _http = HttpClient()..maxConnectionsPerHost = 1;

  Future<HttpClientResponse> open(String method, String path, {Object? body, bool auth = true}) async {
    final HttpClientRequest req = await _http.openUrl(method, _base.resolve(path));
    if (auth) req.headers.set('Authorization', _token);
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    return req.close();
  }

  Future<(int, Object?)> send(String method, String path, {Object? body, bool auth = true}) async {
    final HttpClientResponse res = await open(method, path, body: body, auth: auth);
    final String text = await utf8.decodeStream(res);
    return (res.statusCode, text == '' ? null : jsonDecode(text));
  }

  void close() => _http.close(force: true);
}

/// Waits for [check], without a fixed delay.
Future<void> _until(String what, Future<bool> Function() check) async {
  final Stopwatch time = Stopwatch()..start();
  while (!await check()) {
    if (time.elapsed > const Duration(seconds: 20)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late TestApp app;
  late Uri base;
  late String token;
  late List<_Client> clients;

  /// How often the script has noted [name].
  int noted(String name) =>
      Directory(app.dataDir()).listSync().where((FileSystemEntity f) => f.path.contains('/${name}_')).length;

  setUpAll(() async {
    app = await newTestApp();
    token = app.findAuthRecordByEmail('_superusers', 'test@example.com').newAuthToken();
    await _setup(app);
    await app.bootstrap(); // (again, with the scripts)
    final ServerSocket free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${free.port}');
    await free.close();
    await serve(app, ServeConfig(httpAddr: base.authority, isolates: _count), setup: _setup);

    // a client for each isolate
    final Map<int, _Client> found = <int, _Client>{};
    await _until('a connection to each of the $_count isolates', () async {
      final _Client c = _Client(base, token);
      final Map<String, Object?> r;
      try {
        r = (await c.send('GET', '/isolate')).$2! as Map<String, Object?>;
      } on IOException {
        c.close(); // an isolate that still starts
        return false;
      }
      final int id = r['id']! as int;
      if (found.containsKey(id)) {
        c.close();
      } else {
        found[id] = c;
      }
      return found.length == _count;
    });
    clients = <_Client>[for (int i = 1; i <= _count; i++) found[i]!];
  });

  tearDownAll(() async {
    for (final _Client c in clients) {
      c.close();
    }
    await Dox().stop();
    // (one more clear, from the second bootstrap in setUpAll)
    expect((noted('terminate'), noted('clear'), noted('bootstrap')), (1, 2, 1));
    final Directory dir = Directory(app.dataDir());
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  // (the first test, because the next ones change the settings)
  test('a script hook for the start runs once, and its changes count in every isolate', () async {
    final Set<Object?> addresses = <Object?>{
      for (final _Client c in clients) ((await c.send('GET', '/reloads')).$2! as Map<String, Object?>)['address'],
    };
    expect(addresses, hasLength(1));
    expect(addresses.single, matches(r'^\w{10}@example\.com$'));
    expect(noted('bootstrap'), 1);
  });

  test('a cron job of all isolates runs in the first one only', () async {
    late List<Object?> ticks;
    await _until('three ticks', () async {
      ticks = (await clients[1].send('GET', '/notes/ticks')).$2! as List<Object?>;
      return ticks.length >= 3;
    });
    expect(ticks, everyElement(1));
  });

  test('a changed collection counts in every isolate', () async {
    const String list = '/api/collections/demo2/records?perPage=1';
    // (fills the cache of each isolate)
    for (final _Client c in clients) {
      expect((await c.send('GET', list, auth: false)).$1, 200);
    }
    for (int i = 0; i < _count; i++) {
      for (final (String? rule, int status) in <(String?, int)>[(null, 403), ('', 200)]) {
        final (int code, _) = await clients[i].send('PATCH', '/api/collections/demo2', body: <String, Object?>{'listRule': rule});
        expect(code, 200);
        for (final _Client c in clients) {
          expect((await c.send('GET', list, auth: false)).$1, status, reason: 'changed by isolate ${i + 1}');
        }
      }
    }
  });

  test('changed settings count in every isolate', () async {
    for (int i = 0; i < _count; i++) {
      final (int code, _) = await clients[i].send(
        'PATCH',
        '/api/settings',
        body: <String, Object?>{
          'meta': <String, Object?>{'appName': 'app_$i'},
        },
      );
      expect(code, 200);
      for (final _Client c in clients) {
        final Map<String, Object?> s = (await c.send('GET', '/api/settings')).$2! as Map<String, Object?>;
        expect((s['meta']! as Map<String, Object?>)['appName'], 'app_$i');
      }
    }
  });

  test('no logs retention stops the activity logs of every isolate', () async {
    Future<void> patch(Map<String, Object?> logs) async =>
        expect((await clients[0].send('PATCH', '/api/settings', body: <String, Object?>{'logs': logs})).$1, 200);
    await patch(<String, Object?>{'maxDays': 0});
    try {
      for (final _Client c in clients) {
        await c.send('GET', '/isolate'); // (reloads the settings of its isolate)
      }
      await Future<void>.delayed(const Duration(seconds: 4)); // (the logs of before are written or dropped)
      final int before = app.countLogs();
      for (int i = 0; i < 5; i++) {
        for (final _Client c in clients) {
          await c.send('GET', '/api/settings');
        }
      }
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(app.countLogs(), before);
    } finally {
      await patch(<String, Object?>{'maxDays': 5});
    }
  });

  for (final String query in <String>['', '?tx']) {
    test('caches that a hook reloads are reloaded in every isolate$query', () async {
      for (int i = 0; i < _count; i++) {
        for (final (String rule, int status) in <(String, int)>[('closed', 403), ('open', 200)]) {
          final Future<(int, Object?)> change = clients[i].send('POST', '/raw/$rule$query');
          // requests while it runs, so that an isolate that reloads too early keeps the old state
          bool done = false;
          unawaited(change.whenComplete(() => done = true));
          while (!done) {
            await clients[(i + 1) % _count].send('GET', '/isolate');
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          expect((await change).$1, 204);
          for (final _Client c in clients) {
            final (int code, _) = await c.send('GET', '/api/collections/demo2/records?perPage=1', auth: false);
            expect(code, status, reason: 'changed by isolate ${i + 1}');
            final Map<String, Object?> s = (await c.send('GET', '/api/settings')).$2! as Map<String, Object?>;
            expect((s['meta']! as Map<String, Object?>)['appName'], 'raw_$rule');
          }
        }
      }
    });
  }

  test('a script hook for changed settings runs once, and its changes count in every isolate', () async {
    Future<Map<String, Object?>> reloads(_Client c) async => (await c.send('GET', '/reloads')).$2! as Map<String, Object?>;

    for (int i = 0; i < _count; i++) {
      for (final (String method, String path, Object? body) in <(String, String, Object?)>[
        ('PATCH', '/api/settings', <String, Object?>{'meta': <String, Object?>{'appName': 'script_$i'}}),
        ('POST', '/raw/open', null),
        ('POST', '/raw/closed?tx', null),
        ('POST', '/raw/open?tx', null),
      ]) {
        final Map<String, Object?> before = await reloads(clients[0]);
        expect((await clients[i].send(method, path, body: body)).$1, lessThan(300));
        final List<Map<String, Object?>> after = <Map<String, Object?>>[for (final _Client c in clients) await reloads(c)];
        final String reason = '$method $path by isolate ${i + 1}';
        expect((await reloads(clients[0]))['runs'], (before['runs']! as int) + 1, reason: reason);
        expect(after.map((Map<String, Object?> r) => r['sender']).toSet(), hasLength(1), reason: reason);
        expect(after.first['sender'], allOf(startsWith('sender_'), isNot(before['sender'])), reason: reason);
      }
    }
  });

  test('a realtime client gets the changes of every isolate', () async {
    final _Client sse = _Client(base, token);
    addTearDown(sse.close);
    final HttpClientResponse res = await sse.open('GET', '/api/realtime');
    final List<Map<String, Object?>> got = <Map<String, Object?>>[];
    final StreamSubscription<String> sub = res.transform(utf8.decoder).transform(const LineSplitter()).listen((String l) {
      if (l.startsWith('data:')) got.add(jsonDecode(l.substring(5)) as Map<String, Object?>);
    });
    addTearDown(sub.cancel);
    await _until('the connect message', () async => got.isNotEmpty);
    final Object? clientId = got.single['clientId'];

    // each isolate can set the subscriptions, whoever has the connection
    for (final _Client c in clients) {
      await _until('isolate knows the client', () async {
        final (int code, _) = await c.send(
          'POST',
          '/api/realtime',
          body: <String, Object?>{
            'clientId': clientId,
            'subscriptions': <String>['demo2/*'],
          },
        );
        return code == 204;
      });
    }

    for (int i = 0; i < _count; i++) {
      got.clear();
      final (int code, _) = await clients[i].send(
        'POST',
        '/api/collections/demo2/records',
        body: <String, Object?>{'title': 'from_$i'},
      );
      expect(code, 200);
      await _until('the message of isolate ${i + 1}', () async => got.isNotEmpty);
      expect(got.single['action'], 'create');
      expect((got.single['record']! as Map<String, Object?>)['title'], 'from_$i');
    }
  });

  test('a cron job that is added later is in every isolate, and runs once in its own', () async {
    expect((await clients[1].send('POST', '/cron')).$1, 204);
    for (final _Client c in clients) {
      await _until('the job', () async {
        final List<Object?> jobs = (await c.send('GET', '/api/crons')).$2! as List<Object?>;
        return jobs.any((Object? j) => (j! as Map<String, Object?>)['id'] == 'late');
      });
    }
    for (int i = 0; i < _count; i++) {
      expect((await clients[i].send('POST', '/api/crons/late')).$1, 204);
      await _until('run ${i + 1}', () async => ((await clients[0].send('GET', '/notes/runs')).$2! as List<Object?>).length > i);
    }
    expect((await clients[0].send('GET', '/notes/runs')).$2, <int>[2, 2, 2]);

    // a job that fails does not stop the isolate that runs it, which would lose its jobs
    expect((await clients[0].send('POST', '/api/crons/broken')).$1, 204);
    await _until('the failure', () async => ((await clients[0].send('GET', '/notes/failures')).$2! as List<Object?>).isNotEmpty);
    expect((await clients[0].send('POST', '/api/crons/late')).$1, 204);
    await _until('a run after it', () async => ((await clients[0].send('GET', '/notes/runs')).$2! as List<Object?>).length > 3);
  });

  // (near the end, because the limit stays on)
  test('a rate limit counts the requests of all isolates together', () async {
    final (int code, Object? body) = await clients[0].send(
      'PATCH',
      '/api/settings',
      body: <String, Object?>{
        'rateLimits': <String, Object?>{
          'enabled': true,
          'rules': <Object?>[
            <String, Object?>{'label': '/limited', 'maxRequests': 4, 'duration': 600},
          ],
        },
      },
    );
    expect(code, 200, reason: '$body');
    final List<int> codes = <int>[
      for (int i = 0; i < 6; i++) (await clients[i % _count].send('GET', '/limited', auth: false)).$1,
    ];
    expect(codes, <int>[204, 204, 204, 204, 429, 429]);
  });

  test('a new thumb is made by one isolate only', () async {
    const String thumb = '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png?thumb=100x100';
    for (final FileSystemEntity f in Directory('${app.dataDir()}/storage').listSync(recursive: true)) {
      if (f is File && f.path.contains('100x100_300_1SEi6Q6U72')) f.deleteSync();
    }
    final List<(int, int)> got = await Future.wait(<Future<(int, int)>>[
      for (final _Client c in clients)
        c.open('GET', thumb).then((HttpClientResponse r) async => (r.statusCode, await r.fold(0, (int n, List<int> b) => n + b.length))),
    ]);
    expect(got.map(((int, int) r) => r.$1), everyElement(200));
    expect(got.map(((int, int) r) => r.$2).toSet(), hasLength(1));
    expect((await clients[0].send('GET', '/thumbs')).$2, hasLength(1));
  });

  // (the last test, because an isolate loses its connections)
  test('the backup of an isolate that crashes does not block the next one', () async {
    clients[1].send('POST', '/api/backups', body: <String, Object?>{'name': 'crash.zip'}).ignore();
    late Map<String, Object?> state;
    await _until('the end of the backup', () async {
      state = (await clients[0].send('GET', '/backup')).$2! as Map<String, Object?>;
      return state['crashed'] == true && state['active'] == null;
    });
    expect((await clients[0].send('POST', '/api/backups', body: <String, Object?>{'name': 'next.zip'})).$1, 204);

    // the new isolate answers requests, with the settings of the others
    final Object? reloads = (await clients[0].send('GET', '/reloads')).$2;
    await _until('the new isolate', () async {
      final _Client c = _Client(base, token);
      try {
        if (((await c.send('GET', '/isolate')).$2! as Map<String, Object?>)['id'] != 2) return false;
        expect((await c.send('GET', '/reloads')).$2, reloads);
        return true;
      } on IOException {
        return false;
      } finally {
        c.close();
      }
    });
  });
}
