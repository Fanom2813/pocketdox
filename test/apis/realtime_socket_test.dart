// Dart only: /api/realtime/ws, the realtime API over a WebSocket.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pocketdox/pocketdox.dart';
import 'package:pocketdox/src/tools/subscriptions/subscriptions.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

/// A connection and what it got and did not read yet.
class _Socket {
  _Socket(this.ws) {
    ws.listen((Object? m) => _got.add(jsonDecode(m! as String) as List<Object?>));
  }

  final WebSocket ws;
  final List<List<Object?>> _got = <List<Object?>>[];

  static Future<_Socket> connect({String token = '', String origin = ''}) async {
    final Uri url = (await testServerUrl()).replace(scheme: 'ws', path: '/api/realtime/ws');
    final _Socket s = _Socket(
      await WebSocket.connect(
        '$url',
        headers: <String, Object>{if (token != '') 'Authorization': token, if (origin != '') 'Origin': origin},
      ),
    );
    expect((await s.next())[0], 'PB_CONNECT');
    return s;
  }

  Future<List<Object?>> next() async {
    await until(() => _got.isNotEmpty);
    return _got.removeAt(0);
  }

  Future<List<Object?>> subscribe(List<String> topics, [String? token]) {
    ws.add(jsonEncode(<Object?>['subscribe', <String, Object?>{'subscriptions': topics, 'token': ?token}]));
    return next();
  }
}

Future<void> until(bool Function() done) async {
  for (int i = 0; !done(); i++) {
    if (i > 400) fail('nothing came');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Matcher _error(int status) => predicate<List<Object?>>(
  (List<Object?> m) => m[0] == 'error' && (m[1]! as Map<String, Object?>)['status'] == status,
  'an error with the status $status',
);

Future<void> _create(TestApp app, String title) =>
    Future<void>.value(app.save(Record(app.findCollectionByNameOrId('demo2'))..set('title', title)));

void main() {
  ApiScenario(
    name: 'subscriptions, access rules and logins',
    sequenceFunc: (TestApp app, _) async {
      final Collection demo2 = app.findCollectionByNameOrId('demo2')..listRule = '@request.auth.id != ""';
      await app.save(demo2);
      final Record one = app.findAuthRecordByEmail('users', 'test@example.com');
      final Record two = app.findAuthRecordByEmail('users', 'test2@example.com');

      final _Socket guest = await _Socket.connect();
      final _Socket user = await _Socket.connect();
      final _Socket header = await _Socket.connect(token: one.newAuthToken());
      const List<Object?> ok = <Object?>['subscribed', <Object?>['demo2/*']];
      expect(await guest.subscribe(<String>['demo2/*']), ok);
      expect(await user.subscribe(<String>['demo2/*'], one.newAuthToken()), ok);
      expect(await header.subscribe(<String>['demo2/*']), ok);

      await _create(app, 'first');
      for (final _Socket s in <_Socket>[user, header]) {
        final List<Object?> m = await s.next();
        expect(m[0], 'demo2/*');
        expect(m[1], allOf(containsPair('action', 'create'), containsPair('record', containsPair('title', 'first'))));
      }

      // what is refused changes nothing
      expect(await user.subscribe(<String>[], two.newAuthToken()), _error(403));
      expect(await user.subscribe(<String>[], 'wrong'), _error(401));
      expect(await user.subscribe(<String>['a' * 2501]), _error(400));
      user.ws.add('{');
      expect(await user.next(), _error(400));
      await _create(app, 'second');
      expect((await user.next())[0], 'demo2/*');
      expect((await header.next())[0], 'demo2/*');

      // a new password ends the login, also for the next subscribe without a token
      one.refreshTokenKey();
      await app.save(one);
      expect(await header.subscribe(<String>['demo2/*']), ok);
      expect(await user.subscribe(<String>['demo2/*'], one.newAuthToken()), ok);
      await _create(app, 'third');
      expect((await user.next())[0], 'demo2/*');
      // (the answers come in order, so nothing was sent before these)
      expect(await header.subscribe(<String>[]), <Object?>['subscribed', <Object?>[]]);
      expect(await guest.subscribe(<String>[]), <Object?>['subscribed', <Object?>[]]);

      for (final _Socket s in <_Socket>[guest, user, header]) {
        await s.ws.close();
      }
      await until(() => app.subscriptionsBroker().totalClients() == 0);
    },
  ).test();

  ApiScenario(
    name: 'hooks, origins, rate limits and the superuser IPs',
    sequenceFunc: (TestApp app, _) async {
      app.onRealtimeSubscribeRequest().bindFunc((RealtimeSubscribeRequestEvent e) {
        if (e.subscriptions.contains('secret')) throw e.forbiddenError('Not this one.');
        return e.next();
      });
      app.onRealtimeMessageSend().bindFunc((RealtimeMessageEvent e) => e.message.name == 'hidden' ? null : e.next());
      app.onRealtimeConnectRequest().bindFunc((RealtimeConnectRequestEvent e) {
        if (e.requestHeader('authorization') != '') e.idleTimeout = const Duration(milliseconds: 100);
        return e.next();
      });

      SocketHub.of(app).allowedOrigins = const <String>['https://good.example'];
      await expectLater(_Socket.connect(origin: 'https://foreign.example'), throwsA(isA<WebSocketException>()));
      final _Socket s = await _Socket.connect(origin: 'https://good.example');

      expect(await s.subscribe(<String>['secret']), _error(403));
      expect((await s.subscribe(<String>['mine']))[0], 'subscribed');
      for (final String name in <String>['hidden', 'mine']) {
        for (final Client c in app.subscriptionsBroker().clients().values) {
          c.send(Message(name: name, data: utf8.encode('text')));
        }
      }
      expect(await s.next(), <Object?>['mine', 'text']);

      final Record user = app.findAuthRecordByEmail('users', 'test@example.com');
      final _Socket idle = await _Socket.connect(token: user.newAuthToken());
      await until(() => idle.ws.closeCode != null);
      expect(idle.ws.closeCode, 1001);

      final String superuser = app.findAuthRecordByEmail('_superusers', 'test@example.com').newAuthToken();
      app.settings().superuserIPs = <String>['1.2.3.4'];
      expect(await s.subscribe(<String>['mine'], superuser), _error(403));

      app.settings().rateLimits
        ..enabled = true
        ..rules = <RateLimitRule>[RateLimitRule(label: 'POST /api/realtime', maxRequests: 1, duration: 100)];
      expect((await s.subscribe(<String>['mine']))[0], 'subscribed');
      expect(await s.subscribe(<String>['mine']), _error(429));
    },
  ).test();

  ApiScenario(
    name: 'a client with too much waiting data is disconnected',
    sequenceFunc: (TestApp app, _) async {
      final Completer<void> slow = Completer<void>();
      app.onRealtimeMessageSend().bindFunc((RealtimeMessageEvent e) async {
        if (e.message.name == 'big') await slow.future;
        return e.next();
      });
      final _Socket s = await _Socket.connect();
      final Client client = app.subscriptionsBroker().clients().values.single;
      final Message big = Message(name: 'big', data: Uint8List(8 << 20));
      client
        ..send(big)
        ..send(big);
      // (both fit, so the connection still answers)
      expect((await s.subscribe(<String>['a']))[0], 'subscribed');
      client.send(big);
      await until(() => s.ws.closeCode != null);
      expect(s.ws.closeCode, 1001);
      slow.complete();
    },
  ).test();
}
