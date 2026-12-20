// Dart only: ES modules in hooks and migrations, package.json "exports", embedded scripts, and the parts of the
// script API that have no Go test: rows(), lastInsertId, $app.onX() and the time limit.
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/plugins/jsvm/jsvm.dart';
import 'package:pocketdox/src/plugins/jsvm/native.dart';
import 'package:test/test.dart';

import '../../support/test_app.dart';
import 'support.dart';

Future<String> _newTitle(JsApp js, String title) async {
  final Record r = Record(js.app.findCollectionByNameOrId('demo2'))..set('title', title);
  await js.app.save(r);
  return r.getString('title');
}

void main() {
  group('import', () {
    test('modules, CommonJS, JSON and packages', () async {
      final JsApp js = await testJsApp(
        files: <String, String>{
          'pb_hooks/lib/text.js': '''
            import { mark } from "./mark.mjs";
            export const hello = (name) => `Hello \${name}\${mark}`;
            export default class Counter { #n = 0; next() { return ++this.#n; } }
            export const where = import.meta.filename, dir = import.meta.dirname;
          ''',
          'pb_hooks/lib/mark.mjs': 'const later = await Promise.resolve("!"); export { later as mark };',
          'pb_hooks/lib/old.js': 'exports.twice = (n) => n * 2; exports["not-a-name"] = 1; exports.delete = "word";',
          'pb_hooks/config.json': '{"limit": 5}',
          'pb_hooks/node_modules/@org/pkg/package.json':
              '{"exports": {".": {"import": "./esm.js", "require": "./cjs.js"}, "./parts/*": "./src/*.js"}}',
          'pb_hooks/node_modules/@org/pkg/esm.js': 'export const kind = "esm";',
          'pb_hooks/node_modules/@org/pkg/cjs.js': 'exports.kind = "cjs";',
          'pb_hooks/node_modules/@org/pkg/src/a.js': 'export default "part a";',
          'pb_hooks/main.pb.js': r'''
            import Counter, { hello, where, dir } from "./lib/text.js";
            import old, { twice, delete as word } from "./lib/old.js";
            import config from "./config.json" with { type: "json" };
            import { kind } from "@org/pkg";
            import part from "@org/pkg/parts/a";
            import { Buffer } from "node:buffer";

            const counter = new Counter();
            globalThis.seen = [twice(config.limit), old["not-a-name"], word, kind, part,
              Buffer.from("hi").toString("hex"), where.endsWith("lib/text.js"), dir.endsWith("lib")];

            onRecordCreate(async (e) => {
              const { mark } = await import("./lib/mark.mjs");
              e.record.set("title", hello(e.record.get("title")) + counter.next() + mark);
              return e.next();
            }, "demo2");
          ''',
          // a file without import stays a script that shares its variables
          'pb_hooks/other.pb.js': 'var shared = "import export";',
        },
      );
      expect(await js.run('seen'), <Object?>[10, 1, 'word', 'esm', 'part a', '6869', true, true]);
      expect(await js.run('shared'), 'import export');
      expect(await _newTitle(js, 'a'), 'Hello a!1!');
      expect(await _newTitle(js, 'b'), 'Hello b!2!');
      // require() takes both kinds and shares the module with import
      expect(await js.run(r'require("@org/pkg").kind'), 'cjs');
      expect(await js.run(r'require(`${__hooks}/lib/text.js`).hello("c")'), 'Hello c!');
      expect(await js.run(r'__await(import(`${__hooks}/lib/text.js`).then((m) => new m.default().next()))'), 1);
    });

    test('errors', () async {
      Future<void> fails(String source, Object matcher, [Map<String, String> more = const <String, String>{}]) =>
          expectLater(
            newJsApp(files: <String, String>{'pb_hooks/main.pb.js': source, ...more}),
            throwsMessage(allOf(contains('main.pb.js'), matcher)),
          );
      await fails('import "./missing.js"', contains("cannot find module './missing.js'"));
      await fails('import { b } from "./a.js"', contains('b'), <String, String>{'pb_hooks/a.js': 'export const a = 1'});
      await fails('import "./a.js"', contains('broken'), <String, String>{
        'pb_hooks/a.js': 'export const a = 1; throw new Error("broken")',
      });
    });

    test('a module that waits while it loads', () async {
      final JsApp js = await testJsApp(
        files: <String, String>{
          'pb_hooks/slow.js': 'sleep(5); export const a = 1;',
          'pb_hooks/main.pb.js': 'import { a } from "./slow.js"; sleep(5); globalThis.got = a;',
        },
      );
      expect(await js.run('got'), 1);
    });

    test('migrations', () async {
      final JsApp js = await testJsApp(
        files: <String, String>{
          'pb_migrations/name.js': 'export const name = "made_by_module";',
          'pb_migrations/1800000000_a.js': '''
            import { name } from "./name.js";
            migrate((app) => app.save(new Collection({ type: "base", name })), (app) => {});
          ''',
        },
      );
      await js.app.runAppMigrations();
      expect(js.app.findCollectionByNameOrId('made_by_module').name, 'made_by_module');
    });
  });

  test('scripts inside of the program', () async {
    final TestApp app = await newTestApp();
    final Directory dir = await Directory.systemTemp.createTemp('pb_embed_');
    addTearDown(() async {
      await app.cleanup();
      await dir.delete(recursive: true);
    });
    late ScriptHost host;
    await registerJsvm(
      app,
      JsvmConfig(
        hooksDir: p.join(dir.path, 'pb_hooks'),
        migrationsDir: p.join(dir.path, 'pb_migrations'),
        // (the last engine is the one of the hooks)
        onInit: (ScriptHost h) => host = h,
        embedded: const <String, String>{
          'pb_hooks/main.pb.js': r'import { a } from "./lib/a.js"; globalThis.got = a + require(`${__hooks}/lib/b.js`);',
          'pb_hooks/lib/a.js': 'export const a = "a";',
          'pb_hooks/lib/b.js': 'module.exports = "b";',
          'pb_hooks/views/a.html': 'Hi {{.name}}',
          'pb_hooks/views/posts/b.html': "@include('a', { _: _ }) {{ appName }}",
          'pb_migrations/1800000001_inside.js': 'migrate((app) => app.save(new Collection({ type: "base", name: "inside" })))',
        },
      ),
    );
    expect(await host.evaluate('got'), 'ab');
    expect(await host.evaluate(r'$template.loadFiles(`${__hooks}/views/a.html`).render({ name: "<b>" })'), 'Hi &lt;b&gt;');
    expect(
      await host.evaluate(r'$template.addGlobals({ appName: "A&B" }).view("posts/b").render({ name: "<b>" })'),
      'Hi &lt;b&gt; A&amp;B',
    );
    expect(await host.evaluate(r'toString($os.readFile(`${__hooks}/views/a.html`))'), 'Hi {{.name}}');
    await app.runAppMigrations();
    expect(app.findCollectionByNameOrId('inside').name, 'inside');
  });

  test('rows() and lastInsertId', () async {
    final JsApp js = await testJsApp();
    expect(
      await js.run(r'''
        $app.db().newQuery("CREATE TABLE numbers (id INTEGER PRIMARY KEY, name TEXT)").execute();
        const ids = ["a", null].map((name) =>
          $app.db().newQuery("INSERT INTO numbers (name) VALUES ({:name})").bind({ name }).execute().lastInsertId());
        $app.runInTransaction((tx) => {
          ids.push(tx.db().insert("numbers", { name: "c" }).execute().lastInsertId());
        });
        const rows = $app.db().select("id", "name").from("numbers").rows(), out = [ids, rows.columns()];
        const id = [], model = new DynamicModel({ id: 0, name: "" }), map = {};
        while (rows.next()) {
          rows.scan(id);
          rows.scanStruct(model);
          rows.scanMap(map);
          out.push([id[0], model.name, map.name]);
        }
        rows.close();
        out
      '''),
      <Object?>[
        <int>[1, 2, 3],
        <String>['id', 'name'],
        <Object?>[1, 'a', <String, Object?>{'string': 'a', 'valid': true}],
        <Object?>[2, '', <String, Object?>{'string': '', 'valid': false}],
        <Object?>[3, 'c', <String, Object?>{'string': 'c', 'valid': true}],
      ],
    );
  });

  test(r'$native', () async {
    final JsApp js = await testJsApp();
    js.app
      ..native('add', (List<Object?> a) => (a[0]! as num) + (a[1]! as num))
      ..native('later', (List<Object?> a) => Future<Object?>.delayed(const Duration(milliseconds: 5), () => a))
      ..native('title', (List<Object?> a) => (a[0]! as Record).getString('title'))
      ..native('fails', (List<Object?> a) => throw const FormatException('no'));
    expect(
      await js.run(r'''
        const r = new Record($app.findCollectionByNameOrId("demo2")); r.set("title", "t");
        [$native.add(1, 2), $native.later({ a: [1] }, null), $native.title(r)]
      '''),
      <Object?>[3, <Object?>[<String, Object?>{'a': <int>[1]}, null], 't'],
    );
    await expectLater(js.run(r'$native.fails()'), throwsMessage(contains('no')));
    await expectLater(js.run(r'$native.missing()'), throwsMessage(contains(r'$native.missing is not defined')));
  });

  test(r'$app.onX()', () async {
    final JsApp js = await testJsApp(
      files: <String, String>{
        'pb_hooks/main.pb.js': r'''
          const add = (text) => (e) => { e.record.set("title", e.record.get("title") + text); return e.next(); };
          onRecordCreate(add("1"), "demo2");
          $app.onRecordCreate("demo2").bindFunc(add("2"));
          $app.onRecordCreate("demo2").bind({ id: "first", func: add("0"), priority: -1 });
          $app.onRecordCreate("demo1").bindFunc(add("other"));
          const removed = $app.onRecordCreate("demo2").bindFunc(add("removed"));
          $app.onRecordCreate().unbind(removed);
        ''',
      },
    );
    expect(await _newTitle(js, 'a'), 'a012');
    await expectLater(js.run(r'$app.onRecordCreate().bindFunc(() => {})'), throwsMessage(contains('top level')));
  });

  test('the time limit of a script', () async {
    final TestApp app = await newTestApp();
    final Directory dir = await Directory.systemTemp.createTemp('pb_limit_');
    addTearDown(() async {
      await app.cleanup();
      await dir.delete(recursive: true);
    });
    File(p.join(dir.path, 'a.pb.js')).writeAsStringSync('var ok = 1');
    late ScriptHost host;
    await registerJsvm(
      app,
      JsvmConfig(
        hooksDir: dir.path,
        migrationsDir: p.join(dir.path, 'none'),
        onInit: (ScriptHost h) => host = h,
        scriptTimeLimit: const Duration(milliseconds: 100),
      ),
    );
    await expectLater(host.evaluate('for (;;) {}'), throwsMessage(contains('interrupted')));
    // waiting does not count, and the engine still works
    expect(await host.evaluate('sleep(150); ok'), 1);
  });
}
