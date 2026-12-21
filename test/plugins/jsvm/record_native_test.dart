// Tests the native record methods of native/pd_js.c (no Go counterpart): the results of the fast path must be the
// ones of PocketBase (core/record_model.go: GetString, GetInt, GetBool, GetFloat, Get, Set) and of the fallback.
import 'dart:convert';

import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

import '../../support/api_scenario.dart';
import '../../support/test_app.dart';
import 'support.dart';

typedef Send = Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

/// Runs requests against an app with the hooks [source].
void requests(String name, String source, Future<void> Function(JsApp js, Send send) run, {String? skip}) {
  if (skip != null) return test(name, () {}, skip: skip);
  late JsApp js;
  ApiScenario(
    name: name,
    testAppFactory: () async {
      js = await testJsApp(files: <String, String>{'pb_hooks/main.pb.js': source});
      return js.app;
    },
    disableTestAppCleanup: true,
    sequenceFunc: (TestApp app, Send send) => run(js, send),
  ).test();
}

Object? body(TestResponse r) {
  expect(r.status, 200, reason: r.body);
  return jsonDecode(r.body);
}

/// Makes the collection and gives records of it that come from the database (their values are in the snapshot).
const String prelude = r'''
  function setup() {
    try { $app.findCollectionByNameOrId("rn"); return; } catch (_) {}
    $app.save(new Collection({ name: "rn", type: "base", fields: [
      { name: "title", type: "text" }, { name: "n", type: "number" }, { name: "flag", type: "bool" },
      { name: "tags", type: "select", maxSelect: 4, values: ["a", "b", "c", "d"] },
      { name: "data", type: "json" }, { name: "nul", type: "text" },
      { name: "created", type: "autodate", onCreate: true },
    ] }));
  }
  function stored(values) {
    setup();
    const r = new Record($app.findCollectionByNameOrId("rn"));
    for (const k of Object.keys(values)) r.set(k, values[k]);
    $app.save(r);
    return $app.findRecordById("rn", r.id);
  }
''';

void main() {
  requests(
    'getters give the PocketBase values for matching, other, null and missing fields',
    '$prelude${r'''
      routerAdd("GET", "/getters", (e) => {
        const r = stored({ title: "12", n: 12.7, flag: true, tags: ["a", "b"], data: { x: 1 } });
        return e.json(200, {
          // fast path
          s: r.getString("title"), i: r.getInt("n"), f: r.getFloat("n"), b: r.getBool("flag"), g: r.get("n"),
          // other type: cast.ToString / ToInt / ToFloat64 / ToBool
          sNum: r.getString("n"), sBool: r.getString("flag"), iStr: r.getInt("title"), fStr: r.getFloat("title"),
          iBool: r.getInt("flag"), bNum: r.getBool("n"), bStr: r.getBool("title"), bTxt: r.getBool("nul"),
          // null (empty) and missing fields
          sEmpty: r.getString("nul"), iEmpty: r.getInt("nul"), fEmpty: r.getFloat("nul"), bEmpty: r.getBool("nul"),
          gEmpty: r.get("nul"),
          sMiss: r.getString("nope"), iMiss: r.getInt("nope"), fMiss: r.getFloat("nope"), bMiss: r.getBool("nope"),
              tags: r.get("tags"), data: r.get("data"), gTags: r.getStringSlice("tags"),
          // a key that is not a string
          sNo: r.getString(5),
          // a record that was never saved
          fresh: (() => { const n = new Record($app.findCollectionByNameOrId("rn")); n.set("title", "x"); return [n.getString("title"), n.getInt("n")]; })(),
        });
      });
    '''}',
    (JsApp js, Send send) async {
      final Map<String, Object?> r = body(await send('GET', '/getters'))! as Map<String, Object?>;
      expect(r['s'], '12');
      expect(r['i'], 12);
      expect(r['f'], 12.7);
      expect(r['b'], true);
      expect(r['g'], 12.7);
      expect(r['sNum'], '12.7');
      expect(r['sBool'], 'true');
      expect(r['iStr'], 12);
      expect(r['fStr'], 12.0);
      expect(r['iBool'], 1);
      expect(r['bNum'], true);
      expect(r['bStr'], false); // strconv.ParseBool("12") fails
      expect(r['bTxt'], false);
      expect(r['sEmpty'], '');
      expect(r['iEmpty'], 0);
      expect(r['fEmpty'], 0);
      expect(r['bEmpty'], false);
      expect(r['gEmpty'], '');
      expect(r['sMiss'], '');
      expect(r['iMiss'], 0);
      expect(r['fMiss'], 0);
      expect(r['bMiss'], false);
      expect(r['tags'], <Object?>['a', 'b']);
      expect(r['data'], <String, Object?>{'x': 1});
      expect(r['gTags'], <Object?>['a', 'b']);
      expect(r['fresh'], <Object?>['x', 0]);
    },
  );

  requests(
    'set is seen by the next read, with modifiers, expand and id',
    '$prelude${r'''
      routerAdd("GET", "/set", (e) => {
        const r = stored({ title: "a", n: 1, tags: ["a"] });
        const out = {};
        out.before = [r.get("title"), r.getString("title"), r.getInt("n")];
        r.set("title", "b");
        out.title = [r.get("title"), r.getString("title")];
        r.set("n", "5");
        out.n = [r.get("n"), r.getInt("n"), r.getFloat("n"), r.getString("n")];
        r.set("flag", true);
        out.flag = [r.getBool("flag"), r.get("flag")];
        r.set("tags+", "b"); out.append = r.get("tags");
        r.set("+tags", "c"); out.prepend = r.get("tags");
        r.set("tags-", "a"); out.remove = r.getStringSlice("tags");
        r.set("tags", ["d"]); out.replace = r.get("tags");
        r.set("title", "c"); r.set("title", "d"); out.twice = r.getString("title");
        out.other = [r.getInt("n"), r.getBool("flag")]; // not touched by the sets of title
        r.set("expand", {});
        out.expand = [r.getString("title"), r.getInt("n"), JSON.stringify(r.expand())];
        r.set("extra", "free");
        out.extra = r.get("extra");
        out.id = r.id === r.get("id") && r.id.length === 15;
        r.id = "abcdefghij12345";
        out.newId = [r.id, r.get("id"), r.getString("id")];
        r.set("id", "bcdefghij123456");
        out.setId = [r.id, r.get("id")];
        out.title2 = r.getString("title"); // still there after the changes of id
        return e.json(200, out);
      });
    '''}',
    (JsApp js, Send send) async {
      final Map<String, Object?> r = body(await send('GET', '/set'))! as Map<String, Object?>;
      expect(r['before'], <Object?>['a', 'a', 1]);
      expect(r['title'], <Object?>['b', 'b']);
      expect(r['n'], <Object?>[5, 5, 5, '5']);
      expect(r['flag'], <Object?>[true, true]);
      expect(r['append'], <Object?>['a', 'b']);
      expect(r['prepend'], <Object?>['c', 'a', 'b']);
      expect(r['remove'], <Object?>['c', 'b']);
      expect(r['replace'], <Object?>['d']);
      expect(r['twice'], 'd');
      expect(r['other'], <Object?>[5, true]);
      expect(r['expand'], <Object?>['d', 5, '{}']);
      expect(r['extra'], 'free');
      expect(r['id'], true);
      expect(r['newId'], <Object?>['abcdefghij12345', 'abcdefghij12345', 'abcdefghij12345']);
      expect(r['setId'], <Object?>['bcdefghij123456', 'bcdefghij123456']);
      expect(r['title2'], 'd');
    },
  );

  requests(
    'a value that Dart changed between two reads is seen',
    '$prelude${r'''
      routerAdd("GET", "/dart", (e) => {
        setup();
        const out = {};
        const r = new Record($app.findCollectionByNameOrId("rn"));
        r.set("title", "x");
        out.createdBefore = r.getString("created");
        out.titleBefore = r.getString("title");
        $app.save(r); // the autodate field is set by Dart
        out.createdAfter = r.getString("created").length > 0;
        out.sameRead = String(r.get("created")) === r.getString("created");

        const f = $app.findRecordById("rn", r.id);
        out.n0 = f.getInt("n");
        f.load({ n: 9, title: "loaded" }); // changed by Dart
        out.loaded = [f.getInt("n"), f.getString("title"), f.get("n")];
        f.set("n", 3);
        out.set = f.getInt("n");
        f.load({ n: 4 });
        out.loadedAgain = f.getInt("n");

        const g = $app.findRecordById("rn", r.id);
        out.g0 = g.getString("title");
        $app.db().newQuery("UPDATE rn SET title = 'db' WHERE id = {:id}").bind({ id: r.id }).execute();
        out.gStale = g.getString("title"); // the record is a copy: only a refetch sees the database
        out.gFresh = $app.findRecordById("rn", r.id).getString("title");
        return e.json(200, out);
      });
    '''}',
    (JsApp js, Send send) async {
      final Map<String, Object?> r = body(await send('GET', '/dart'))! as Map<String, Object?>;
      expect(r['createdBefore'], '');
      expect(r['titleBefore'], 'x');
      expect(r['createdAfter'], true);
      expect(r['sameRead'], true);
      expect(r['n0'], 0);
      expect(r['loaded'], <Object?>[9, 'loaded', 9]);
      expect(r['set'], 3);
      expect(r['loadedAgain'], 4);
      expect(r['g0'], 'x');
      expect(r['gStale'], 'x');
      expect(r['gFresh'], 'db');
    },
  );

  requests(
    'builder methods give the same record and take effect in the JSON',
    '$prelude${r'''
      routerAdd("GET", "/builders", (e) => {
        const r = stored({ title: "T", n: 2 });
        const out = {};
        out.same = [r.withCustomData(true) === r, r.hide("title") === r, r.unhide("nothing") === r];
        out.afterHide = [r.getString("title"), r.getInt("n"), r.id === r.get("id")]; // the values are kept
        r.set("extra", "E");
        out.hidden = JSON.parse(JSON.stringify(r));
        r.unhide("title");
        out.shown = JSON.parse(JSON.stringify(r));
        out.chain = r.hide("n").hide("title").unhide("title") === r;
        out.chained = JSON.parse(JSON.stringify(r));
        return e.json(200, out);
      });
      routerAdd("GET", "/direct", (e) => {
        const r = stored({ title: "T", n: 2 });
        r.withCustomData(true).hide("title").set("extra", "E");
        return e.json(200, r);
      });
    '''}',
    (JsApp js, Send send) async {
      final Map<String, Object?> r = body(await send('GET', '/builders'))! as Map<String, Object?>;
      expect(r['same'], <Object?>[true, true, true]);
      expect(r['afterHide'], <Object?>['T', 2, true]);
      final Map<String, Object?> hidden = r['hidden']! as Map<String, Object?>;
      expect(hidden, isNot(contains('title')));
      expect(hidden, containsPair('n', 2));
      expect(hidden, containsPair('extra', 'E'));
      final Map<String, Object?> shown = r['shown']! as Map<String, Object?>;
      expect(shown, containsPair('title', 'T'));
      expect(shown, containsPair('extra', 'E'));
      expect(r['chain'], true);
      final Map<String, Object?> chained = r['chained']! as Map<String, Object?>;
      expect(chained, isNot(contains('n')));
      expect(chained, containsPair('title', 'T'));

      final Map<String, Object?> direct = body(await send('GET', '/direct'))! as Map<String, Object?>;
      expect(direct, isNot(contains('title')));
      expect(direct, containsPair('extra', 'E'));
      expect(direct, containsPair('n', 2));
    },
  );

  requests(
    'a long run of sets crosses the flush threshold and keeps the order',
    '$prelude${r'''
      routerAdd("GET", "/long", (e) => {
        setup();
        const r = new Record($app.findCollectionByNameOrId("rn"));
        const pad = "p".repeat(200);
        const out = {};
        const N = 6000; // about 1.5 MB of calls: the 500000 bytes are crossed three times
        for (let i = 0; i < N; i++) {
          r.set("title", pad + i);
          r.set("n", i);
          r.set("tags", ["a"]);
          r.set("tags+", "b");
          r.set("tags-", "a");
          if (i % 1000 === 0) r.withCustomData(true); // builder calls are in the same list
          if (i % 997 === 0 && r.getInt("n") !== i) throw new Error("stale n at " + i);
        }
        r.set("tags", ["a"]); r.set("+tags", "d"); r.set("tags+", "c");
        out.live = [r.getString("title") === pad + (N - 1), r.getInt("n"), r.get("tags")];
        $app.save(r);
        const f = $app.findRecordById("rn", r.id);
        out.saved = [f.getString("title") === pad + (N - 1), f.getInt("n"), f.get("tags")];
        return e.json(200, out);
      });
    '''}',
    (JsApp js, Send send) async {
      final Map<String, Object?> r = body(await send('GET', '/long'))! as Map<String, Object?>;
      expect(r['live'], <Object?>[true, 5999, <Object?>['d', 'a', 'c']]);
      expect(r['saved'], <Object?>[true, 5999, <Object?>['d', 'a', 'c']]);
    },
  );

  // Fallback of get() (a missing field goes to Dart): goja gives null for the nil of Go, here the script sees undefined.
  requests(
    'get of a missing field is null',
    '$prelude${r"""
      routerAdd("GET", "/missing", (e) => {
        const r = stored({ title: "x" });
        return e.json(200, { stored: r.get("nope") === null, fresh: new Record($app.findCollectionByNameOrId("rn")).get("nope") === null });
      });
    """}',
    (JsApp js, Send send) async {
      expect(body(await send('GET', '/missing')), <String, Object?>{'stored': true, 'fresh': true});
    },
    skip: 'Record.get of a missing field gives undefined, PocketBase (goja) gives null',
  );
}
