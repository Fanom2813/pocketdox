// Dart only: requests, events and logins through hooks of scripts. Upstream only tests that the hooks exist.
import 'dart:async';
import 'dart:convert';

import 'package:dox_core/testing.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/tools/mailer/mailer.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../../support/api_scenario.dart';
import '../../support/test_app.dart';
import 'support.dart';

typedef Send = Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

/// Runs requests against an app with the hooks [source].
void requests(
  String name,
  String source,
  Future<void> Function(JsApp js, Send send) run, {
  Map<String, String> files = const <String, String>{},
}) {
  late JsApp js;
  ApiScenario(
    name: name,
    testAppFactory: () async {
      js = await testJsApp(files: <String, String>{...files, 'pb_hooks/main.pb.js': source});
      return js.app;
    },
    disableTestAppCleanup: true,
    sequenceFunc: (TestApp app, Send send) => run(js, send),
  ).test();
}

Map<String, Object?> json(TestResponse r) => jsonDecode(r.body) as Map<String, Object?>;

void main() {
  requests(
    'the hash of a new password can be read at once, and the isolate stays free',
    r'''
      routerAdd("GET", "/hash", (e) => {
        const users = $app.findCollectionByNameOrId("users");
        const r = new Record(users);
        r.setPassword("first_password");
        const first = r.getString("password:hash");
        r.set("password", "second_password");
        const second = r.get("password:hash");
        const same = second === r.getString("password:hash");
        const valid = [r.validatePassword("first_password"), r.validatePassword("second_password")];
        r.setPassword("a".repeat(80));
        return e.json(200, [first.startsWith("$2"), first !== second, same, valid, r.getString("password:hash")]);
      });
      routerAdd("GET", "/slow", (e) => {
        const users = $app.findCollectionByNameOrId("users");
        users.fields.getByName("password").cost = 12;
        const r = new Record(users);
        r.setPassword("first_password");
        return e.json(200, r.getString("password:hash").startsWith("$2a$12$"));
      });
    ''',
    (JsApp js, Send send) async {
      expect(jsonDecode((await send('GET', '/hash')).body), <Object?>[
        true,
        true,
        true,
        <bool>[false, true],
        '',
      ]);

      int ticks = 0;
      final Stopwatch watch = Stopwatch()..start();
      final Timer timer = Timer.periodic(const Duration(milliseconds: 10), (_) => ticks++);
      expect((await send('GET', '/slow')).body, 'true');
      timer.cancel();
      // (a hash that is made in this isolate stops the timer for nearly all of the time)
      expect(ticks * 10, greaterThan(watch.elapsedMilliseconds ~/ 3), reason: '$ticks ticks in ${watch.elapsed}');
    },
  );

  requests(
    'a password that a hook sets is checked, hashed and saved',
    r'''
      onRecordCreate((e) => {
        e.record.setPassword(e.record.getString("name"));
        e.record.set("name", e.record.getString("password:hash"));
        e.next();
      }, "users");
    ''',
    (JsApp js, Send send) async {
      Record user(String name) => Record(js.app.findCollectionByNameOrId('users'))
        ..set('name', name)
        ..setEmail('$name@example.com')
        ..setPassword('not_this_one');

      await js.app.save(user('from_the_hook'));
      final Record saved = js.app.findAuthRecordByEmail('users', 'from_the_hook@example.com');
      expect(saved.getString('password:hash'), startsWith(r'$2'));
      expect(saved.getString('password:hash'), saved.getString('name'));
      expect(await saved.validatePassword('from_the_hook'), isTrue);
      expect(await saved.validatePassword('not_this_one'), isFalse);

      for (final String bad in <String>['short', 'a' * 80]) {
        await expectLater(Future<void>.sync(() => js.app.save(user(bad))), throwsMessage(contains('password')));
        expect(() => js.app.findAuthRecordByEmail('users', '$bad@example.com'), throwsException);
      }
    },
  );

  requests(
    'a write that returns rows waits for the lock',
    r'''
      routerAdd("GET", "/returning", (e) => {
        const r = new DynamicModel({title: ""});
        $app.db().newQuery("UPDATE demo2 SET title = 'waited' WHERE id = 'llvuca81nly1qls' RETURNING title").one(r);
        return e.json(200, r.title);
      });
    ''',
    (JsApp js, Send send) async {
      final Database other = sqlite3.open('${js.app.dataDir()}/data.db')..execute('BEGIN IMMEDIATE');
      Timer(const Duration(milliseconds: 300), () => other
        ..execute('COMMIT')
        ..close());
      expect((await send('GET', '/returning')).body, '"waited"');
    },
  );

  requests(
    'a handler that ends with return e.next() keeps the order of the handlers, and its errors',
    r'''
      const order = [];
      routerUse((e) => { order.push("a"); return e.next(); });
      routerUse(function (e) { order.push("b"); e.response.header().set("X-B", "1"); return e.next(); });
      routerUse((e) => { order.push("c"); const r = e.next(); order.push("c-after"); return r; });
      routerUse((e) => e.next());
      routerUse((e) => { try { return e.next(); } catch (err) { if (!e.request.url.query().get("catch")) throw err; return e.json(200, "caught " + err.message); } });
      routerUse((e) => { if (e.request.url.query().get("stop")) return e.json(200, "stopped"); return e.next(); });
      routerAdd("GET", "/order", (e) => { order.push("route"); return e.json(200, order.splice(0)); });
      routerAdd("GET", "/fail", (e) => { throw new BadRequestError("boom"); });
    ''',
    (JsApp js, Send send) async {
      expect(
        jsonDecode((await send('GET', '/order')).body),
        <Object?>['a', 'b', 'c', 'route'],
      );
      // (the code after next() of the third handler ran after the route, in the request before)
      expect(
        jsonDecode((await send('GET', '/order')).body),
        <Object?>['c-after', 'a', 'b', 'c', 'route'],
      );
      expect((await send('GET', '/order?stop=1')).body, '"stopped"');
      expect((await send('GET', '/fail?catch=1')).body, '"caught Boom."');
      // (the error goes through the handlers that end with return e.next())
      final TestResponse failed = await send('GET', '/fail');
      expect(failed.status, 400);
      expect(json(failed)['message'], 'Boom.');
    },
  );

  requests(
    'a middleware can change the address and the headers',
    r'''
      routerUse((e) => {
        if (e.request.header.get("X-Only") != "") {
          const q = e.request.url.query();
          q.set("filter", `title = "${e.request.header.get("X-Only")}"`);
          e.request.url.rawQuery = q.encode();
          e.request.header.set("X-Added", "yes");
        }
        return e.next();
      });
      routerAdd("GET", "/address", (e) => {
        e.request.url.path = "/a b";
        const info = e.requestInfo();
        return e.json(200, [e.request.url.string(), info.query.filter, info.headers.x_added, e.request.requestURI]);
      });
    ''',
    (JsApp js, Send send) async {
      final Map<String, Object?> list = json(
        await send('GET', '/api/collections/demo2/records?perPage=5', headers: <String, String>{'X-Only': 'test2'}),
      );
      expect(list['totalItems'], 1);
      expect(list['perPage'], 5);
      expect(
        jsonDecode((await send('GET', '/address?a=1', headers: <String, String>{'X-Only': 'a&b'})).body),
        <Object?>[endsWith('/a%20b?a=1&filter=title+%3D+%22a%26b%22'), 'title = "a&b"', 'yes', '/address?a=1'],
      );
    },
  );

  requests(
    'the request and the response',
    r'''
      routerAdd("POST", "/info/{name}", (e) => {
        const info = e.requestInfo();
        const body = new DynamicModel({ title: "", total: 0, list: [] });
        e.bindBody(body);
        e.response.header().set("X-Test", "abc");
        return e.json(201, {
          name: e.request.pathValue("name"),
          q: e.request.url.query().get("q"),
          query: info.query,
          header: [e.request.header.get("X-In"), info.headers["x_in"]],
          method: e.request.method,
          body: info.body,
          title: body.title,
          total: body.total,
          ip: e.realIP() != "",
          auth: e.auth,
        });
      });
      routerAdd("GET", "/html", (e) => e.html(200, $template.loadString("<b>{{.name}}</b>").render({ name: "<x>" })));
      routerAdd("GET", "/files", (e) => e.html(200, $template.loadFiles(`${__hooks}/a.html`, `${__hooks}/b.html`).render({ name: "n" })));
      routerAdd("GET", "/redirect", (e) => e.redirect(307, "/html"));
      routerAdd("GET", "/none", (e) => e.noContent(204));
      routerAdd("GET", "/blob", (e) => e.blob(200, "application/x-test", [104, 105]));
      routerAdd("GET", "/nothing", (e) => {});
      routerAdd("GET", "/throws", (e) => { throw new Error("secret detail"); });
      routerAdd("GET", "/forbidden", (e) => { throw e.forbiddenError("nope", { id: new ValidationError("code_x", "Msg") }); });
      routerAdd("GET", "/static/{path...}", $apis.static($os.dirFS(`${__hooks}/public`), false));
      routerAdd("GET", "/record", (e) => e.json(200, $app.findFirstRecordByFilter("demo2", "title = {:t}", { t: "test1" })));
    ''',
    (JsApp js, Send send) async {
      final TestResponse r = await send(
        'POST',
        '/info/n%20m?q=1&z=2',
        body: <String, Object?>{'title': 'T', 'total': 5},
        headers: <String, String>{'X-In': 'in'},
      );
      expect(r.status, 201);
      expect(r.headers['x-test'], 'abc');
      expect(json(r), <String, Object?>{
        'name': 'n m',
        'q': '1',
        'query': <String, Object?>{'q': '1', 'z': '2'},
        'header': <String>['in', 'in'],
        'method': 'POST',
        'body': <String, Object?>{'title': 'T', 'total': 5},
        'title': 'T',
        'total': 5,
        'ip': true,
        'auth': null,
      });
      Future<(int, String)> get(String url) async {
        final TestResponse r = await send('GET', url);
        return (r.status, r.body);
      }

      expect(await get('/html'), (200, '<b>&lt;x&gt;</b>'));
      expect(await get('/files'), (200, '<i>n!</i>'));
      expect((await send('GET', '/none')).status, 204);
      final TestResponse blob = await send('GET', '/blob');
      expect((blob.body, blob.headers['content-type']), ('hi', 'application/x-test'));
      expect(await get('/nothing'), (200, ''));
      final (int status, String body) = await get('/throws');
      expect(status, 400);
      expect(body, isNot(contains('secret')));
      final TestResponse f = await send('GET', '/forbidden');
      expect(json(f), <String, Object?>{
        'status': 403,
        'message': 'Nope.',
        'data': <String, Object?>{
          'id': <String, Object?>{'code': 'code_x', 'message': 'Msg.'},
        },
      });
      expect(await get('/static/a.txt'), (200, 'A'));
      expect((await send('GET', '/static/missing.txt')).status, 404);
      expect(json(await send('GET', '/record')), containsPair('title', 'test1'));
    },
    files: <String, String>{
      'pb_hooks/public/a.txt': 'A',
      'pb_hooks/a.html': '<i>{{template "b" .}}</i>',
      'pb_hooks/b.html': '{{define "b"}}{{.name}}!{{end}}',
    },
  );

  // In Go every write goes to the connection: the first status and the headers of that moment stay, bodies are joined.
  requests(
    'several writes of one response',
    r'''
      routerUse((e) => {
        const what = e.request.header.get("X-Hook");
        if (what == "answers") return e.string(202, "from the hook");
        if (what == "status") e.response.writeHeader(202);
        if (what == "write") e.response.write("a");
        e.next();
        if (what == "late") {
          e.response.header().set("X-Late", "1");
          e.response.header().set("X-Early", "changed");
          e.json(400, { more: 1 });
        }
        if (what == "throws") throw new BadRequestError("too late");
      });
      routerAdd("GET", "/json", (e) => { e.response.header().set("X-Early", "1"); return e.json(200, { a: 1 }); });
      routerAdd("GET", "/html", (e) => { e.response.write("<h1>a</h1>"); e.response.write("b"); });
      routerAdd("GET", "/status", (e) => e.response.writeHeader(418));
      routerAdd("GET", "/flush", (e) => {
        e.response.header().set("X-Early", "1");
        e.response.write("a");
        e.flush();
        e.response.header().set("X-Late", "1");
        e.string(500, "b");
        e.flush();
        e.response.write("c");
        if (e.request.url.query().get("throw")) throw new BadRequestError("too late");
      });
      routerAdd("GET", "/gzip", (e) => { e.response.write("a"); e.flush(); e.response.write("b"); }, $apis.gzip());
      routerAdd("GET", "/gzip-late", (e) => { e.response.writeHeader(201); e.response.write("<p>a</p>"); }, $apis.gzip());
    ''',
    (JsApp js, Send send) async {
      final Map<String, List<Object?>> got = <String, List<Object?>>{};
      Future<void> add(String name, String url, [String hook = '']) async {
        final TestResponse r = await send('GET', url, headers: <String, String>{'X-Hook': hook});
        got[name] = <Object?>[r.status, r.body, r.headers['content-type'], r.headers['x-early'], r.headers['x-late']];
      }

      await add('the hook answers', '/json', 'answers');
      await add('a status before the body', '/json', 'status');
      await add('a body before the body', '/json', 'write');
      await add('header and body after the body', '/json', 'late');
      await add('an error after the body', '/json', 'throws');
      await add('the type comes from the body', '/html');
      await add('only a status', '/status');
      await add('flush', '/flush');
      await add('an error after a flush', '/flush?throw=1');
      await add('gzip and flush', '/gzip');
      await add('gzip after a status', '/gzip-late');

      const String text = 'text/plain; charset=utf-8', html = 'text/html; charset=utf-8';
      expect(got, <String, List<Object?>>{
        'the hook answers': <Object?>[202, 'from the hook', text, null, null],
        'a status before the body': <Object?>[202, '{"a":1}', text, null, null],
        'a body before the body': <Object?>[200, 'a{"a":1}', text, null, null],
        'header and body after the body': <Object?>[200, '{"a":1}{"more":1}', 'application/json', '1', null],
        'an error after the body': <Object?>[200, '{"a":1}', 'application/json', '1', null],
        'the type comes from the body': <Object?>[200, '<h1>a</h1>b', html, null, null],
        'only a status': <Object?>[418, '', null, null, null],
        'flush': <Object?>[200, 'abc', text, '1', null],
        'an error after a flush': <Object?>[200, 'abc', text, '1', null],
        'gzip and flush': <Object?>[200, 'ab', text, null, null],
        'gzip after a status': <Object?>[201, '<p>a</p>', html, null, null],
      });
    },
  );

  const String changeLater = r'''
    onRecordViewRequest((e) => { e.next(); e.record.set("title", "changed"); }, "demo2");
    onRecordsListRequest((e) => { e.next(); e.records[0].set("title", "changed"); }, "demo2");
    onRecordCreateRequest((e) => { e.next(); e.record.set("title", "changed"); }, "demo2");
    onRecordUpdateRequest((e) => e.json(200, { mine: "ü" }), "demo2");
  ''';
  Map<String, String> superuser(JsApp js) => <String, String>{
    'Authorization': js.app.findAuthRecordByEmail('_superusers', 'test@example.com').newAuthToken(),
  };

  requests('a change after the answer is written is not sent', changeLater, (JsApp js, Send send) async {
    final Map<String, String> headers = superuser(js);
    final String id = js.app.findFirstRecordByFilter('demo2', "title = 'test1'").id;
    const String url = '/api/collections/demo2/records';

    final TestResponse view = await send('GET', '$url/$id', headers: headers);
    expect(json(view)['title'], 'test1');
    expect(view.headers['content-type'], 'application/json');
    expect((await send('GET', url, headers: headers)).body, isNot(contains('changed')));
    expect((await send('GET', '$url/$id?fields=title', headers: headers)).body, '{"title":"test1"}');
    expect(json(await send('POST', url, headers: headers, body: <String, Object?>{'title': 'new'}))['title'], 'new');

    js.app.settings().batch
      ..enabled = true
      ..maxRequests = 5
      ..timeout = 10;
    final TestResponse batch = await send(
      'POST',
      '/api/batch',
      headers: headers,
      body: <String, Object?>{
        'requests': <Object?>[
          <String, Object?>{'method': 'POST', 'url': url, 'body': <String, Object?>{'title': 'part 1'}},
          <String, Object?>{'method': 'PATCH', 'url': '$url/$id', 'body': <String, Object?>{'title': 'part 2'}},
        ],
      },
    );
    expect(batch.status, 200, reason: batch.body);
    final List<dynamic> parts = jsonDecode(batch.body) as List<dynamic>;
    expect(parts[0]['body']['title'], 'part 1');
    expect(parts[1]['body'], <String, Object?>{'mine': 'ü'});
  });

  requests(
    'a change in a route or a middleware after the answer is written is not sent',
    r'''
      routerUse((e) => {
        const r = $app.findFirstRecordByFilter("demo2", "title = 'test1'");
        e.set("record", r);
        e.next();
        r.set("title", "changed");
      });
      routerAdd("GET", "/route", (e) => {
        const r = $app.findFirstRecordByFilter("demo2", "title = 'test1'");
        e.json(200, { r });
        r.set("title", "changed");
      });
      routerAdd("GET", "/middleware", (e) => e.json(200, { r: e.get("record") }));
    ''',
    (JsApp js, Send send) async {
      for (final String url in <String>['/route', '/middleware']) {
        expect((json(await send('GET', url))['r']! as Map<String, Object?>)['title'], 'test1', reason: url);
      }
      // (this type shows that the JSON was made at once)
      expect((await send('GET', '/api/health')).headers['content-type'], 'application/json');
    },
  );

  requests('without custom code Dox writes the JSON', '//', (JsApp js, Send send) async {
    // (the test app counts the events with a handler on every hook)
    js.app.onRecordsListRequest().unbindAll();
    for (final String url in <String>['/api/health', '/api/collections/demo2/records']) {
      final TestResponse r = await send('GET', url, headers: superuser(js));
      expect((r.status, r.headers['content-type']), (200, 'application/json; charset=utf-8'), reason: url);
    }
  });

  requests(
    'middlewares',
    r'''
      const log = [];
      routerUse(new Middleware((e) => { log.length = 0; log.push("global"); e.set("a", { b: 1 }); return e.next(); }, -10, "first"));
      routerAdd("GET", "/auth", (e) => e.json(200, { id: e.auth.id, name: e.auth.collection().name, log, a: e.get("a") }),
        $apis.requireAuth("users"), (e) => { log.push("route"); return e.next(); });
      routerAdd("POST", "/small", (e) => e.json(200, e.requestInfo().body), $apis.bodyLimit(10));
    ''',
    (JsApp js, Send send) async {
      expect((await send('GET', '/auth')).status, 401);
      final Record user = js.app.findAuthRecordByEmail('users', 'test@example.com');
      final TestResponse r = await send(
        'GET',
        '/auth',
        headers: <String, String>{'Authorization': user.newAuthToken()},
      );
      expect(json(r), <String, Object?>{
        'id': user.id,
        'name': 'users',
        'log': <String>['global', 'route'],
        'a': <String, Object?>{'b': 1},
      });
      expect((await send('POST', '/small', body: '{"a":1}')).status, 200);
      expect((await send('POST', '/small', body: '{"a":"123456789"}')).status, 413);
    },
  );

  requests(
    'uploads',
    r'''
      routerAdd("POST", "/upload", (e) => {
        const files = e.findUploadedFiles("doc");
        const fsys = $app.newFilesystem();
        try {
          fsys.uploadFile(files[0], "js/test.txt");
          const reader = fsys.getReader("js/test.txt");
          const text = toString(reader);
          reader.close();
          const other = $filesystem.fileFromMultipart(e.request.multipartForm?.file?.doc?.[0] ?? files[0]);
          return e.json(200, { name: files[0].originalName, size: files[0].size, text, other: other.originalName, title: e.request.formValue("title") });
        } finally {
          fsys.close();
        }
      });
    ''',
    (JsApp js, Send send) async {
      const String body =
          '--x\r\nContent-Disposition: form-data; name="title"\r\n\r\nabc\r\n'
          '--x\r\nContent-Disposition: form-data; name="doc"; filename="a.txt"\r\nContent-Type: text/plain\r\n\r\nhello\r\n--x--\r\n';
      final TestResponse r = await send(
        'POST',
        '/upload',
        body: body,
        headers: <String, String>{'content-type': 'multipart/form-data; boundary=x'},
      );
      expect(json(r), <String, Object?>{'name': 'a.txt', 'size': 5, 'text': 'hello', 'other': 'a.txt', 'title': 'abc'});
    },
  );

  requests(
    'record requests',
    r'''
      onRecordCreateRequest((e) => {
        if (e.requestInfo().body.title === "bad") throw new BadRequestError("not this one");
        e.record.set("title", e.record.getString("title") + " by " + (e.hasSuperuserAuth() ? "superuser" : "guest"));
        e.next();
      }, "demo2");
      onRecordsListRequest((e) => { e.next(); }, "demo2");
      onRecordEnrich((e) => {
        e.record.hide("created");
        e.record.withCustomData(true);
        e.record.set("upper", e.record.get("title").toUpperCase());
        e.next();
      }, "demo2");
      onRecordValidate((e) => {
        if (e.record.get("title").startsWith("short")) throw new ValidationError("too_short", "Too short");
        return e.next();
      }, "demo2");
      onRecordAfterCreateSuccess(async (e) => {
        await e.next();
        $app.newMailClient().send(new MailerMessage({ to: [{ address: "a@example.com" }], subject: e.record.id, html: "x" }));
      }, "demo2");
      onMailerSend((e) => { e.message.subject = "[js] " + e.message.subject; return e.next(); });
    ''',
    (JsApp js, Send send) async {
      const String url = '/api/collections/demo2/records';
      final TestResponse made = await send('POST', url, body: <String, Object?>{'title': 'abc'});
      expect(json(made), allOf(containsPair('title', 'abc by guest'), containsPair('upper', 'ABC BY GUEST')));
      expect(json(made), isNot(contains('created')));
      final Message mail = js.app.testMailer.lastMessage();
      expect(mail.subject, '[js] ${json(made)['id']}');

      final TestResponse bad = await send('POST', url, body: <String, Object?>{'title': 'bad'});
      expect((bad.status, json(bad)['message']), (400, 'Not this one.'));
      expect((await send('POST', url, body: <String, Object?>{'title': 'short'})).status, 400);

      final TestResponse list = await send('GET', '$url?perPage=3&sort=title');
      final List<Object?> items = json(list)['items']! as List<Object?>;
      for (final Object? item in items) {
        final Map<String, Object?> m = item! as Map<String, Object?>;
        expect(m['upper'], '${m['title']}'.toUpperCase());
      }
      expect(items, hasLength(3));
    },
  );

  requests(
    'logins',
    r'''
      onRecordAuthWithPasswordRequest((e) => {
        if (e.identity === "blocked@example.com") throw new ForbiddenError("blocked");
        if (e.password === "magic") { $app.store().set("magic", e.identity); e.password = "1234567890"; }
        e.next();
      }, "clients");
      onRecordAuthRequest((e) => {
        e.meta = { from: "js", method: e.authMethod };
        e.record.set("username", "logged_in");
        $app.save(e.record);
        e.next();
      }, "clients");
      routerAdd("POST", "/login-as/{id}", (e) => {
        const record = e.app.findRecordById("clients", e.request.pathValue("id"));
        return $apis.recordAuthResponse(e, record, "js", { own: 1 });
      });
    ''',
    (JsApp js, Send send) async {
      Future<TestResponse> login(String who, String password) => send(
        'POST',
        '/api/collections/clients/auth-with-password',
        body: <String, Object?>{'identity': who, 'password': password},
      );
      final TestResponse r = await login('test@example.com', '1234567890');
      expect(r.status, 200, reason: r.body);
      expect(json(r)['meta'], <String, Object?>{'from': 'js', 'method': 'password'});
      expect(json(r)['token'], isNotEmpty);
      expect((json(r)['record']! as Map<String, Object?>)['username'], 'logged_in');
      expect(js.app.findAuthRecordByEmail('clients', 'test@example.com').get('username'), 'logged_in');

      expect((await login('test@example.com', 'magic')).status, 200);
      expect(await js.run(r'$app.store().get("magic")'), 'test@example.com');
      expect((await login('test@example.com', 'wrong')).status, 400);
      expect((await login('blocked@example.com', 'x')).status, 403);

      final String id = js.app.findAuthRecordByEmail('clients', 'test@example.com').id;
      final TestResponse as = await send('POST', '/login-as/$id');
      expect(as.status, 200, reason: as.body);
      expect(json(as)['token'], isNotEmpty);
      expect(json(as)['meta'], <String, Object?>{'from': 'js', 'method': 'js'});
    },
  );

  // Every hook with a handler that reads all properties of its event.
  const String everything = r'''
    globalThis.seen = {};
    const read = (v, depth) => {
      if (v === null || typeof v !== "object" || depth === 0) return;
      for (const k in v) {
        let x;
        try { x = v[k]; } catch (err) { throw new Error(`${v.constructor.name}.${k}: ${err}`); }
        read(x, depth - 1);
      }
    };
    for (const name of Object.keys(globalThis).filter((k) => /^on[A-Z]/.test(k))) {
      globalThis[name]((e) => {
        try { read(e, 2); } catch (err) { (seen.errors ??= []).push(`${name}: ${err}`); }
        seen[name] = (seen[name] ?? 0) + 1;
        return e.next();
      });
    }
  ''';

  requests('every event of the requests', everything, (JsApp js, Send send) async {
    final Map<String, String> auth = <String, String>{
      'Authorization': js.app.findAuthRecordByEmail('_superusers', 'test@example.com').newAuthToken(),
    };
    Future<Map<String, Object?>> ok(String method, String url, [Object? body]) async {
      final TestResponse r = await send(method, url, body: body, headers: auth);
      expect(r.status, anyOf(200, 204), reason: '$method $url: ${r.body}');
      return r.body.startsWith('{') ? json(r) : <String, Object?>{};
    }

    const String demo2 = '/api/collections/demo2/records';
    final Object? id = (await ok('POST', demo2, <String, Object?>{'title': 'abc'}))['id'];
    await ok('GET', demo2);
    await ok('GET', '$demo2/$id');
    await ok('PATCH', '$demo2/$id', <String, Object?>{'title': 'def'});
    await ok('DELETE', '$demo2/$id');
    await ok('GET', '/api/collections');
    final Object? collection = (await ok('POST', '/api/collections', <String, Object?>{'name': 'new_one', 'type': 'base'}))['id'];
    await ok('GET', '/api/collections/$collection');
    await ok('PATCH', '/api/collections/$collection', <String, Object?>{'name': 'new_two'});
    await ok('DELETE', '/api/collections/$collection');
    await ok('GET', '/api/settings');
    await ok('PATCH', '/api/settings', <String, Object?>{
      'meta': <String, Object?>{'appName': 'js'},
      'batch': <String, Object?>{'enabled': true, 'maxRequests': 5, 'timeout': 3},
    });
    await ok('POST', '/api/batch', <String, Object?>{
      'requests': <Object?>[
        <String, Object?>{'method': 'POST', 'url': demo2, 'body': <String, Object?>{'title': 'batch'}},
      ],
    });
    await ok('POST', '/api/files/token');
    await ok('POST', '/api/collections/clients/auth-with-password', <String, Object?>{
      'identity': 'test@example.com',
      'password': '1234567890',
    });
    await ok('POST', '/api/collections/users/request-password-reset', <String, Object?>{'email': 'test@example.com'});
    await ok('POST', '/api/collections/users/request-otp', <String, Object?>{'email': 'test@example.com'});

    final Map<String, Object?> seen = (await js.run('seen'))! as Map<String, Object?>;
    expect(seen['errors'], isNull);
    expect(seen.keys, containsAll(<String>[
      'onRecordsListRequest', 'onRecordViewRequest', 'onRecordCreateRequest', 'onRecordUpdateRequest', //
      'onRecordDeleteRequest', 'onRecordEnrich', 'onRecordValidate', 'onRecordCreateExecute', 'onModelDelete',
      'onRecordAfterDeleteSuccess', 'onCollectionsListRequest', 'onCollectionViewRequest', 'onCollectionCreateRequest',
      'onCollectionUpdateRequest', 'onCollectionDeleteRequest', 'onCollectionAfterUpdateSuccess',
      'onSettingsListRequest', 'onSettingsUpdateRequest', 'onSettingsReload', 'onBatchRequest', 'onFileTokenRequest',
      'onRecordAuthWithPasswordRequest', 'onRecordAuthRequest', 'onRecordRequestPasswordResetRequest',
      'onRecordRequestOTPRequest', 'onMailerSend',
    ]));
  });

  late JsApp realtime;
  ApiScenario(
    name: 'the events of realtime',
    method: 'GET',
    url: '/api/realtime',
    timeout: const Duration(milliseconds: 500),
    testAppFactory: () async {
      realtime = await testJsApp(
        files: <String, String>{
          'pb_hooks/main.pb.js': '''$everything
            onRealtimeConnectRequest((e) => { seen.id = e.client.id(); return e.next(); });
            onRealtimeMessageSend((e) => { e.message.data = e.message.name + ":js"; return e.next(); });
          ''',
        },
      );
      return realtime.app;
    },
    disableTestAppCleanup: true,
    expectedStatus: 200,
    expectedContent: <String>['PB_CONNECT:js'],
    afterTestFunc: (TestApp app, _) async {
      final Map<String, Object?> seen = (await realtime.run('seen'))! as Map<String, Object?>;
      expect(seen['errors'], isNull);
      expect(seen['id'], isNotEmpty);
      expect(seen.keys, containsAll(<String>['onRealtimeConnectRequest', 'onRealtimeMessageSend']));
    },
  ).test();
}
