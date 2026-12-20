// Dart only: the loading of hooks and migrations (jsvm.go has no tests upstream), async scripts, live reload.
import 'dart:async';
import 'dart:io';

import 'package:dox_core/testing.dart';
import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/migrations_list.dart';
import 'package:pocketdox/src/core/migrations_runner.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/cron/cron.dart';
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:test/test.dart';

import '../../support/api_scenario.dart';
import '../../support/test_app.dart';
import 'support.dart';

typedef Send = Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

Map<String, String> hooks(String source) => <String, String>{'pb_hooks/main.pb.js': source};

Future<Record> newDemo2(TestApp app, String title) async {
  final Record r = Record(app.findCollectionByNameOrId('demo2'))..set('title', title);
  await app.save(r);
  return r;
}

void main() {
  group('loading', () {
    test('order, pattern and the variables of a file', () async {
      final JsApp js = await testJsApp(
        files: <String, String>{
          'pb_hooks/b.pb.js': 'seen.push("b");',
          'pb_hooks/a.pb.js': 'globalThis.seen = ["a"]; const local = "of a"; globalThis.read = () => local;',
          'pb_hooks/c.pb.ts': 'const other = "of c"; globalThis.seen.push(other);',
          'pb_hooks/ignored.js': 'throw new Error("no hooks file")',
          'pb_hooks/sub/d.pb.js': 'throw new Error("only direct files are loaded")',
        },
      );
      expect(await js.run('[globalThis.seen, globalThis.read()]'), <Object?>[
        <String>['a', 'b', 'of c'],
        'of a',
      ]);
    });

    test('an error has the file and the line', () async {
      await expectLater(
        testJsApp(files: hooks('const a = 1;\n\nmissing();')),
        throwsMessage(allOf(contains('failed to execute main.pb.js:\n - '), contains('missing is not defined'), contains('main.pb.js:3'))),
      );
      await expectLater(
        testJsApp(files: hooks('const a = 1;\nconst b = ;')),
        throwsMessage(allOf(contains('SyntaxError'), contains('main.pb.js:2'))),
      );
    });

    test('the error of a handler has the file and the line', () async {
      final JsApp js = await testJsApp(
        files: hooks('onRecordCreate((e) => {\n  const r = null;\n  r.test();\n}, "demo2")'),
      );
      await expectLater(newDemo2(js.app, 'a'), throwsMessage(allOf(contains('TypeError'), contains('main.pb.js:3'))));
    });

    test('the types file and the reference of empty files', () async {
      final JsApp js = await testJsApp(files: hooks(''));
      await js.app.bootstrap();
      expect(
        File(p.join(js.hooksDir, 'main.pb.js')).readAsStringSync(),
        matches(RegExp(r'^/// <reference path="[^"]+types\.d\.ts" />\n\n$')),
      );
      final String types = File(p.join(js.app.dataDir(), 'types.d.ts')).readAsStringSync();
      expect(types, contains('declare function onRecordCreate('));
      expect(types, contains('declare function go<T>'));
    });

    test('require', () async {
      final JsApp js = await testJsApp(
        files: <String, String>{
          'pb_hooks/lib/utils.js': '''
            const other = require("./other");
            module.exports = { hello: (name) => other.prefix + name, count: 0, dir: __dirname };
          ''',
          'pb_hooks/lib/other.js': 'exports.prefix = "Hello ";',
          'pb_hooks/config.json': '{"a": [1, 2]}',
          'pb_hooks/node_modules/pkg/package.json': '{"main": "dist/main.js"}',
          'pb_hooks/node_modules/pkg/dist/main.js': 'module.exports = "pkg";',
          'pb_hooks/main.pb.js': r'''
            onRecordCreate((e) => {
              const utils = require(`${__hooks}/lib/utils.js`);
              utils.count++;
              e.record.set("title", utils.hello(e.record.get("title")) + utils.count);
              e.next();
            }, "demo2")
          ''',
        },
      );
      expect((await newDemo2(js.app, 'a')).get('title'), 'Hello a1');
      // (a module is only run once)
      expect((await newDemo2(js.app, 'b')).get('title'), 'Hello b2');
      expect(await js.run(r'require(`${__hooks}/config.json`).a'), <int>[1, 2]);
      expect(await js.run(r'require("pkg")'), 'pkg');
      await expectLater(js.run(r'require("missing")'), throwsMessage(contains('missing')));
    });

    test('tags and next()', () async {
      final JsApp js = await testJsApp(
        files: hooks(r'''
          globalThis.log = [];
          onRecordCreate((e) => { log.push("demo1"); e.next(); }, "demo1");
          onRecordCreate((e) => { log.push("before"); e.next(); log.push("after:" + !e.record.isNew()); }, "demo2", "demo3");
          onRecordCreate((e) => { log.push("inner"); e.next(); });
        '''),
      );
      await newDemo2(js.app, 'abc');
      expect(await js.run('log'), <String>['before', 'inner', 'after:true']);
    });
  });

  group('async', () {
    test('handlers wait for promises', () async {
      final JsApp js = await testJsApp(
        files: hooks(r'''
          const wait = (ms, v) => new Promise((ok) => setTimeout(() => ok(v), ms));
          onRecordCreate(async (e) => {
            const title = await wait(20, "waited");
            e.record.set("title", title);
            await e.next();
            e.record.set("active", true);
            await wait(5);
            $app.save(e.record);
          }, "demo2");
          onRecordCreate(async (e) => { await wait(5); throw new BadRequestError("async error"); }, "demo1");
        '''),
      );
      final Record r = await newDemo2(js.app, 'a');
      final Record saved = js.app.findRecordById('demo2', r.id);
      expect(<Object?>[saved.get('title'), saved.get('active')], <Object?>['waited', true]);

      await expectLater(
        js.app.save(Record(js.app.findCollectionByNameOrId('demo1'))),
        throwsA(isA<ApiError>().having((ApiError e) => e.message, 'message', 'Async error.')),
      );
    });

    test('a script that waits does not stop the others', () async {
      final JsApp js = await testJsApp();
      final Stopwatch w = Stopwatch()..start();
      await Future.wait(<Future<Object?>>[for (int i = 0; i < 20; i++) js.run('sleep(100)')]);
      expect(w.elapsedMilliseconds, lessThan(1000));
      expect(
        await js.run('await Promise.all([1, 2, 3].map((n) => go(() => { sleep(20); return n * 2; })))'.replaceFirst('await ', '')),
        isNotNull,
      );
    });

    test(r'scripts that wait at the same time keep their own $app and record', () async {
      final JsApp js = await testJsApp(
        files: hooks(r'''
          globalThis.seen = [];
          onRecordCreate((e) => {
            const before = $app.isTransactional();
            e.record.set("title", e.record.get("title") + "!");
            sleep(30);
            seen.push([e.record.get("title"), before, $app.isTransactional()]);
            e.next();
          }, "demo2");
        '''),
      );
      const String save = r'new Record($app.findCollectionByNameOrId("demo2"), { title: "in tx" })';
      final (Object? _, Object? outside) = await (
        js.run('\$app.runInTransaction((txApp) => { txApp.save($save); })'),
        js.run(r'const out = []; for (let i = 0; i < 10; i++) { out.push($app.isTransactional()); sleep(5); } out'),
      ).wait;
      expect(outside, List<bool>.filled(10, false));
      expect(await js.run('seen'), <Object?>[
        <Object?>['in tx!', true, true],
      ]);
      expect(await js.run(r'$app.isTransactional()'), false);
      expect(await js.run(r'$app.countRecords("demo2", $dbx.hashExp({ title: "in tx!" }))'), 1);
    });

    test('a transaction that fails', () async {
      final JsApp js = await testJsApp();
      await expectLater(
        js.run(r'''
          $app.runInTransaction((txApp) => {
            const record = new Record(txApp.findCollectionByNameOrId("demo2"), { title: "in tx" });
            txApp.save(record);
            sleep(5);
            if (txApp.countRecords("demo2", $dbx.hashExp({ title: "in tx" })) != 1) throw new Error("not saved");
            throw new Error("rollback");
          })
        '''),
        throwsMessage(contains('rollback')),
      );
      expect(await js.run(r'$app.countRecords("demo2", $dbx.hashExp({ title: "in tx" }))'), 0);
    });
  });

  group('memory', () {
    test('the objects of a script are freed', () async {
      final JsApp js = await testJsApp(
        files: hooks(r'''
          onRecordEnrich((e) => { e.record.withCustomData(true); e.record.set("extra", e.record.id); e.next(); });
        '''),
      );
      Future<(int, int)> repeat(int times) async {
        for (int i = 0; i < times; i++) {
          await js.run(r'$app.findRecordsByFilter("demo2", "1=1", "-created", 10).map((r) => r.get("title")).length');
        }
        js.host.engine.collect();
        await js.run('1');
        return (js.host.objectCount, js.host.engine.memory);
      }

      final (int objects, int memory) = await repeat(100);
      final (int objects2, int memory2) = await repeat(500);
      expect(objects2, lessThanOrEqualTo(objects));
      expect(memory2 - memory, lessThan(100000));
    });
  });

  group('cron', () {
    test('add, run, replace and remove', () async {
      final JsApp js = await testJsApp(
        files: hooks(r'''
          globalThis.runs = 0;
          cronAdd("test", "*/5 * * * *", () => { runs++; });
          cronAdd("gone", "@daily", () => {});
          cronRemove("gone");
        '''),
      );
      Job? job(String id) => js.app.cron().jobs().where((Job j) => j.id() == id).firstOrNull;
      expect(job('test')!.expression(), '*/5 * * * *');
      expect(job('gone'), isNull);
      await job('test')!.run();
      expect(await js.run('runs'), 1);

      await js.run('cronAdd("later", "@hourly", () => { runs += 10; })');
      await job('later')!.run();
      expect(await js.run('runs'), 11);
      await js.run('cronRemove("later")');
      expect(job('later'), isNull);
    });

    test('tasks of Dox', () async {
      final JsApp js = await testJsApp(
        files: hooks(r'''
          globalThis.log = [];
          $app.cron().call("report", () => { log.push("run"); })
            .weekdays().dailyAt("08:00").timezone("Europe/Sofia")
            .withoutOverlapping(60).timeout(5).when(() => true)
            .before(() => { log.push("before"); })
            .onSuccess(async () => { log.push("success"); });
          $app.cron().call("fails", () => { throw new BadRequestError("oops"); })
            .everyTenSeconds().onFailure((e) => { log.push(e.message); });
          $app.cron().exec("sh", ["-c", "echo $0"], "shell").hourlyAt(5).onOutput((o) => { log.push(o.trim()); });
          globalThis.next = $app.cron().call("next", () => {}).yearlyOn(6, 1, "17:00").nextRun().format("01-02 15:04");
          cronRemove("next");
        '''),
      );
      Job? job(String id) => js.app.cron().jobs().where((Job j) => j.id() == id).firstOrNull;
      expect(job('report')!.expression(), '0 8 * * 1-5');
      expect(js.app.cron().find('report')!.zone.name, 'Europe/Sofia');
      expect(js.app.cron().find('fails')!.repeatSeconds, 10);
      expect(job('next'), isNull);
      expect(await js.run('next'), '06-01 17:00');
      for (final String id in <String>['report', 'fails', 'shell']) {
        await job(id)!.run();
      }
      expect(await js.run('log.join()'), matches(RegExp(r'^before,run,success,[Oo]ops\.?,sh$')));

      await expectLater(
        js.run(r'$app.cron().call("late", () => {})'),
        throwsMessage(contains('can only be used at the top level')),
      );
      await expectLater(
        testJsApp(files: hooks(r'$app.cron().call("bad", () => {}).dailyAt("25:00")')),
        throwsA(anything),
      );
    });

    test('a bad expression', () async {
      await expectLater(
        testJsApp(files: hooks('cronAdd("test", "a b c", () => {})')),
        throwsMessage(contains('[cronAdd] failed to register cron job test: ')),
      );
    });
  });

  group('migrations', () {
    tearDown(() => appMigrations.items().removeWhere((Migration m) => m.file.endsWith('.js')));

    test('up and down', () async {
      final JsApp js = await testJsApp(
        files: <String, String>{
          'pb_migrations/1700000002_second.js': r'''
            const name = "total"; // (each file has its own variables)
            migrate((app) => {
              const c = app.findCollectionByNameOrId("js_test");
              c.fields.add(new NumberField({ name }));
              app.save(c);
              app.save(new Record(c, { title: "a", total: 2 }));
            }, (app) => { app.delete(app.findFirstRecordByData("js_test", "title", "a")); });
          ''',
          'pb_migrations/1700000001_first.js': r'''
            const name = "js_test";
            migrate(async (app) => {
              const collection = new Collection({ type: "base", name, fields: [{ name: "title", type: "text" }] });
              await null;
              return app.save(collection);
            }, (app) => {
              const collection = app.findCollectionByNameOrId("js_test");
              return app.delete(collection);
            });
          ''',
        },
      );
      expect(appMigrations.items().map((Migration m) => m.file), containsAllInOrder(<String>[
        '1700000001_first.js',
        '1700000002_second.js',
      ]));
      final MigrationsRunner runner = MigrationsRunner(js.app, appMigrations);
      expect(await runner.up(), <String>['1700000001_first.js', '1700000002_second.js']);
      expect(js.app.findFirstRecordByData('js_test', 'title', 'a').get('total'), 2);
      expect(await runner.down(2), <String>['1700000002_second.js', '1700000001_first.js']);
      expect(() => js.app.findCollectionByNameOrId('js_test'), throwsException);
    });

    test('an error takes everything back', () async {
      final JsApp js = await testJsApp(
        files: <String, String>{
          'pb_migrations/1700000001_first.js': r'''
            migrate((app) => {
              app.save(new Collection({ type: "base", name: "js_test" }));
              throw new Error("stop");
            });
          ''',
        },
      );
      await expectLater(MigrationsRunner(js.app, appMigrations).up(), throwsMessage(contains('stop')));
      expect(() => js.app.findCollectionByNameOrId('js_test'), throwsException);
    });

    test('a file with an error', () async {
      await expectLater(
        testJsApp(files: <String, String>{'pb_migrations/1700000001_first.js': 'onRecordCreate(() => {})'}),
        throwsMessage(contains('failed to run migration 1700000001_first.js: ')),
      );
    });
  });

  group('live reload', () {
    // Runs a server over the files with a watcher.
    void reload(String name, Map<String, String> files, Future<void> Function(JsApp js, Send send) run) {
      late JsApp js;
      ApiScenario(
        name: name,
        testAppFactory: () async {
          js = await newJsApp(files: files, watch: true);
          return js.app;
        },
        disableTestAppCleanup: true,
        sequenceFunc: (TestApp app, Send send) async {
          try {
            await run(js, send);
          } finally {
            await js.close();
          }
        },
      ).test();
    }

    Future<void> until(FutureOr<bool> Function() done) async {
      final Stopwatch w = Stopwatch()..start();
      while (!await done()) {
        if (w.elapsed > const Duration(seconds: 15)) fail('the change did not arrive');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    Future<String> get(Send send, String url) async {
      final TestResponse r = await send('GET', url);
      return '${r.status} ${r.body}';
    }

    reload(
      'routes, hooks and cron jobs',
      hooks(r'''
        routerAdd("GET", "/hello", (e) => e.string(200, "one"));
        routerAdd("GET", "/old", (e) => e.string(200, "old"));
        onRecordCreate((e) => { e.record.set("title", "one"); e.next(); }, "demo2");
        cronAdd("one", "@daily", () => {});
      '''),
      (JsApp js, Send send) async {
        expect(await get(send, '/hello'), '200 one');
        js.write('pb_hooks/main.pb.js', r'''
          const text = require(`${__hooks}/text.js`);
          routerAdd("GET", "/hello", (e) => e.string(200, text));
          routerAdd("GET", "/new", (e) => e.string(200, "new"));
          onRecordCreate((e) => { e.record.set("title", text); e.next(); }, "demo2");
          cronAdd("two", "@daily", () => {});
        ''');
        js.write('pb_hooks/text.js', 'module.exports = "two";');
        await until(() async => await get(send, '/hello') == '200 two');
        expect(await get(send, '/new'), '200 new');
        expect((await send('GET', '/old')).status, 404);
        expect((await newDemo2(js.app, 'x')).get('title'), 'two');
        expect(js.app.cron().jobs().map((Job j) => j.id()), allOf(contains('two'), isNot(contains('one'))));

        // a module that only a handler or another file uses
        js.write('pb_hooks/text.js', 'module.exports = "three";');
        await until(() async => await get(send, '/hello') == '200 three');
      },
    );

    reload(
      'an error leaves the old hooks active',
      hooks('routerAdd("GET", "/hello", (e) => e.string(200, "one"));'),
      (JsApp js, Send send) async {
        final ScriptHostRef before = ScriptHostRef(js);
        js.write('pb_hooks/main.pb.js', 'routerAdd("GET", "/hello", (e) => e.string(200, "two");');
        await until(() => before.changed);
        // a route that exists already
        js.write('pb_hooks/main.pb.js', 'routerAdd("GET", "/api/health", (e) => e.string(200, "two"));');
        final ScriptHostRef second = ScriptHostRef(js);
        await until(() => second.changed);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(await get(send, '/hello'), '200 one');
        expect((await send('GET', '/api/health')).status, 200);

        js.write('pb_hooks/main.pb.js', 'routerAdd("GET", "/hello", (e) => e.string(200, "fixed"));');
        await until(() async => await get(send, '/hello') == '200 fixed');
        File(p.join(js.hooksDir, 'main.pb.js')).deleteSync();
        await until(() async => (await send('GET', '/hello')).status == 404);
      },
    );

    reload(
      'a request that runs ends with the old code',
      hooks(r'''
        routerAdd("GET", "/slow", (e) => { $app.store().set("started", true); sleep(1500); return e.string(200, "old"); });
      '''),
      (JsApp js, Send send) async {
        final Future<String> slow = get(send, '/slow');
        await until(() => js.run(r'$app.store().get("started") === true').then((Object? v) => v == true));
        js.write('pb_hooks/main.pb.js', 'routerAdd("GET", "/slow", (e) => e.string(200, "new"));');
        await until(() async => await get(send, '/slow') == '200 new');
        expect(await slow, '200 old');
      },
    );
  });
}

/// Tells when a new engine was made.
class ScriptHostRef {
  ScriptHostRef(this._js) : _host = _js.host;

  final JsApp _js;
  final Object _host;

  bool get changed => !identical(_js.host, _host);
}
