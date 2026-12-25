// Dart only: the enrich hooks of a list that run in one call (__batch in bridge.js) do the same as one by one.
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../../support/test_app.dart';
import 'support.dart';

/// The hooks [source], without the ones of a TestApp, which are in Dart.
Future<JsApp> load(String source) async {
  final TestApp app = await newTestApp();
  app.onRecordEnrich().unbindAll();
  final JsApp js = await newJsApp(files: <String, String>{'pb_hooks/main.pb.js': source}, app: app);
  addTearDown(js.close);
  return js;
}

const String source = r"""
  globalThis.seen = [];
  onRecordEnrich((e) => {
    const r = e.record;
    seen.push("a " + r.get("title"));
    r.withCustomData(true);
    r.set("label", r.getString("title").toUpperCase() + " " + r.getBool("active"));
    r.set("title", r.get("title") + "+");
    BODY
    return e.next();
  }, "demo2");
  onRecordEnrich(function (e) {
    seen.push("b " + e.record.get("title") + " " + e.record.get("label") + " " + e.app.findCollectionByNameOrId("demo2").name);
    e.record.hide("active");
    e.record.set("obj", [1, { a: e.record.id }]);
    return e.next();
  });
  onRecordEnrich((e) => { throw new Error("not for this collection"); return e.next(); }, "demo1");
""";

Future<String> run(JsApp js, [List<Record>? list]) async {
  int last = 0;
  final List<Record> records = list ?? js.app.findAllRecords('demo2');
  await js.run('seen.length = 0');
  Object? error;
  try {
    await triggerRecordEnrichHooks(js.app, RequestInfo(), records, () => last++);
  } on Exception catch (e) {
    error = '$e';
  }
  return jsonEncode(<Object?>[records, await js.run('seen'), last, error]);
}

void main() {
  for (final (String name, String body) in <(String, String)>[
    ('plain', ''),
    ('that waits', 'sleep(1);'),
    ('that calls the app', r'r.set("n", $app.countRecords("demo2"));'),
    ('that stops the rest', 'if (r.get("title") === "test2+") return;'),
    ('that gives an error back', 'if (r.get("title") === "test2+") return new BadRequestError("stop here");'),
    ('that throws', 'if (r.get("title") === "test2+") throw new BadRequestError("broken");'),
    ('that gives a promise', 'if (r.get("title") === "test2+") return Promise.resolve(1);'),
  ]) {
    test('$name gives the same in one call as one by one', () async {
      final JsApp js = await load(source.replaceFirst('BODY', body));
      expect(js.app.onRecordEnrich().batchable, isNotNull);
      final String batched = await run(js), again = await run(js);
      js.app.onRecordEnrich().bindFunc((RecordEnrichEvent e) => e.next());
      expect(js.app.onRecordEnrich().batchable, isNull);
      final String single = await run(js);
      expect(batched, single);
      expect(again, single);
      expect(single, contains('TEST'));
    });
  }

  test('only handlers with nothing after next() run in one call', () async {
    for (final String f in <String>[
      '(e) => { e.next(); }',
      'async (e) => { return e.next(); }',
      '(e) => { try { return e.next(); } finally { e.record.hide("id"); } }',
      r'(e) => { e.app = $app; return e.next(); }',
    ]) {
      expect((await load('onRecordEnrich($f)')).app.onRecordEnrich().batchable, isNull, reason: f);
    }
    expect((await load('onRecordEnrich((e) => e.next())')).app.onRecordEnrich().batchable, isNotNull);
  });

  test('a long list needs several calls', () async {
    final JsApp js = await load(source.replaceFirst('BODY', ''));
    final List<Record> all = js.app.findAllRecords('demo2');
    final List<Record> list = <Record>[for (int i = 0; i < 200; i++) all[i % all.length].fresh()];
    final String r = await run(js, list);
    expect('"label"'.allMatches(r).length, 200);
    expect(((jsonDecode(r) as List<Object?>)[1]! as List<Object?>).length, 400);
    expect((jsonDecode(r) as List<Object?>)[2], 1);
  });

  test('many lists at the same time, with handlers that wait', () async {
    final JsApp js = await load(source.replaceFirst('BODY', 'sleep(1);'));
    final List<List<Record>> lists = <List<Record>>[for (int i = 0; i < 40; i++) js.app.findAllRecords('demo2')];
    await Future.wait(<Future<void>>[
      for (final List<Record> l in lists)
        Future<void>.value(triggerRecordEnrichHooks(js.app, RequestInfo(), l, () {})),
    ]);
    final String expected = jsonEncode(lists.first);
    expect(expected, contains('TEST'));
    expect(lists.map(jsonEncode), everyElement(expected));
  });
}
