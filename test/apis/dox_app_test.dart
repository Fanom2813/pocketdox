// Dart only: PocketDox as a part of a normal Dox app, with its own controllers, routes and errors (see docs/dox.md).
import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:dox_mailer/dox_mailer.dart' as mail;
import 'package:path/path.dart' as p;
import 'package:pocketdox/mailer.dart' show DoxMailer;
import 'package:pocketdox/pocketdox.dart' hide Route, Router, RouterGroup;
import 'package:pocketdox/pocketdox.dart' as pb show Router;
import 'package:pocketdox/src/http/dox_routes.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart' show NoRowsException, QueryRows, hashExp;
import 'package:pocketdox/src/tools/validation/validation.dart' show ValidationError, ValidationErrors;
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

/// What a controller of the app can throw.
final Map<String, Object> _failures = <String, Object>{
  'api': newForbiddenError('Not for you.', <String, Object?>{'title': const ValidationError('my_code', 'my message')}),
  'wrapped': AppError('secret', newNotFoundError('No such post.')),
  'rows': const NoRowsException(),
  'invalid': ValidationErrors(<String, Object>{'title': const ValidationError('my_code', 'my message')}),
  'dto': ValidationException(message: <String, Object?>{'title': 'The title is required'}),
  'exception': const FormatException('secret'),
  'bug': StateError('secret'),
};

class _ApiRouter extends Router {
  @override
  String get prefix => 'api';

  @override
  void register() {
    Route.get('/posts', _PostController.index);
    Route.get('/posts/{id}', _PostController.show);
    Route.get('/log', (DoxRequest req) {
      Logger.warn('from a controller', <String, Object?>{'id': 5}, 'billing');
      return 'ok';
    });
    Route.get('/health', (DoxRequest req) => 'my own health');
    Route.get('/fail/{kind}', (DoxRequest req) => throw _failures[req.param['kind']]!);
  }
}

ServeEvent? _serveEvent;

final mail.ArrayTransport _otherMails = mail.ArrayTransport();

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
        providers: <DoxProvider>[
          mail.MailProvider(
            mail.MailConfig(
              defaultMailer: 'pocketbase',
              mailers: <String, mail.Transport>{'pocketbase': PocketTransport(), 'other': _otherMails},
              from: const mail.Address('app@example.com'),
            ),
          ),
        ],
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

  test('an error of a controller of the app is answered as PocketBase does', () async {
    const Map<String, Object?> none = <String, Object?>{};
    const Map<String, Object?> field = <String, Object?>{
      'title': <String, Object?>{'code': 'my_code', 'message': 'My message.'},
    };
    const String wrong = 'Something went wrong while processing your request.';
    for (final (String kind, int status, String message, Map<String, Object?> data)
        in <(String, int, String, Map<String, Object?>)>[
          ('api', 403, 'Not for you.', field),
          ('wrapped', 404, 'No such post.', none),
          ('rows', 404, "The requested resource wasn't found.", none),
          ('invalid', 400, wrong, field),
          ('dto', 422, 'Unprocessable Entity.', const <String, Object?>{
            'title': <String, Object?>{'code': 'validation_failed', 'message': 'The title is required.'},
          }),
          ('exception', 500, wrong, none),
          ('bug', 500, wrong, none),
        ]) {
      final TestResponse res = await get('/api/fail/$kind');
      expect(res.status, status, reason: '$kind: ${res.body}');
      expect(jsonDecode(res.body), <String, Object?>{'data': data, 'message': message, 'status': status}, reason: kind);
    }
  });

  test('only an error of the server is reported', () {
    final List<Object> reported = <Object>[];
    void listen(Object error, StackTrace stack) => reported.add(error);
    ExceptionHandler.listen(listen);
    addTearDown(() => ExceptionHandler.removeListener(listen));
    for (final Object error in _failures.values) {
      const PocketExceptionHandler().report(error, StackTrace.empty);
    }
    expect(reported, <Object>[_failures['exception']!, _failures['bug']!]);
  });

  test('the logs of both are in both loggers', () async {
    final List<LogEvent> events = <LogEvent>[];
    Logger.listen(events.add);
    addTearDown(() => Logger.removeListener(events.add));
    final BaseApp app = PocketProvider.app;
    app.logger().error('from a hook', <Object?>['status', 400]);
    app.logger().debug('hidden');
    await get('/api/log');
    await get('/api/fail/bug');
    Logger.info('Server started', null, 'server');
    expect(
      <Object?>[
        for (final LogEvent e in events)
          if (e.tag == 'pocketbase' && !'${e.message}'.startsWith('GET ')) (e.level, e.message, '${e.data}'),
      ],
      <Object?>[('error', 'from a hook', '{data: {status: 400}}')],
    );

    await app.logger().handler.writeAll(block: true);
    Log? find(String message) {
      final QueryRows r = app.logQuery().andWhere(hashExp(<String, Object?>{'message': message})).rows();
      return r.isEmpty ? null : Log.fromRow(r[0]);
    }

    expect(find('from a hook')?.data, <String, Object?>{'status': 400});
    // (the id starts with the time, in the format of the other ids)
    expect(find('from a hook')?.id, matches(RegExp(r'^[a-z0-9]{15}$')));
    expect(
      int.parse(find('from a hook')!.id.substring(0, 8), radix: 36),
      DateTime.parse('${find('from a hook')!.created}').millisecondsSinceEpoch,
    );
    expect(find('from a controller')?.level, 4);
    expect(find('from a controller')?.data, <String, Object?>{'source': 'billing', 'id': 5});
    expect(find('Bad state: secret')?.data, <String, Object?>{'source': 'error'}, reason: 'the error of a controller');
    expect(find('Server started'), isNull);
  });

  test('a URL in the logs of Dox has no secrets and no control characters', () async {
    final List<LogEvent> events = <LogEvent>[];
    Logger.listen(events.add);
    addTearDown(() => Logger.removeListener(events.add));
    await get('/from-hook?a=1&token=x%26s3cret&b=%0A%1B%5B31mfake');
    PocketProvider.app.logger().error('nested', <Object?>[
      'request',
      <String, Object?>{
        'headers': <String, Object?>{'Authorization': 's3cret'},
        'subscriptions': <String>['demo/*?options={"query":\n {"a": "s3cret"}}'],
      },
    ]);
    expect('${events.last.data}', allOf(contains('REDACTED'), contains('demo/*?options='), isNot(contains('s3cret'))));
    final LogEvent e = events.singleWhere((LogEvent e) => '${e.message}'.startsWith('GET /from-hook'));
    expect(e.message, 'GET /from-hook?a=1&token=[REDACTED]&b=%0A%1B%5B31mfake');
    expect('${e.data}', allOf(contains('token=[REDACTED]&b='), isNot(contains('s3cret'))));
  });

  test('the mails of Dox use the settings and hooks of PocketBase', () async {
    final BaseApp app = PocketProvider.app;
    final mail.ArrayTransport box = mail.ArrayTransport();
    final String id = app.onMailerSend().bindFunc((MailerEvent e) {
      e.mailer_ = DoxMailer(box);
      return e.next();
    });
    addTearDown(() => app.onMailerSend().unbind(<String>[id]));
    mail.Attachment file(String text, [String? cid]) => mail.Attachment(utf8.encode(text), 'a.txt', cid: cid);
    // (the sender of the settings is used when a message has none)
    await PocketTransport().send(
      mail.Message(
        to: const <mail.Address>[mail.Address('ann@example.com', 'Ann')],
        replyTo: const <mail.Address>[mail.Address('reply@example.com')],
        subject: 'Hi',
        html: '<b>x</b>',
        attachments: <mail.Attachment>[file('1'), file('2'), file('3', 'logo')],
      ),
    );
    final mail.Message m = box.messages.single;
    expect(m.from!.email, app.settings().meta.senderAddress);
    expect((m.to.single.name, m.replyTo.single.email, m.text), ('Ann', 'reply@example.com', 'x'));
    expect(
      <Object?>[for (final mail.Attachment a in m.attachments) (a.filename, a.cid, utf8.decode(a.bytes))],
      <Object?>[('a.txt', null, '1'), ('2-a.txt', null, '2'), ('logo', 'logo', '3')],
    );

    // `Mail` of Dox, with the default mailer and another one
    final mail.Message hello = mail.Message(
      to: const <mail.Address>[mail.Address('ann@example.com')],
      subject: 'Hello',
      text: 'x',
    );
    await mail.Mail.send(hello);
    expect((box.messages.last.subject, box.messages.last.from!.email), ('Hello', 'app@example.com'));
    await mail.Mail.mailer('other').send(hello);
    expect((box.messages.length, _otherMails.messages.single.subject), (2, 'Hello'));
  });

  test('the app is in the container', () => expect(Dox().ioc.get<BaseApp>(), same(PocketProvider.app)));
}
