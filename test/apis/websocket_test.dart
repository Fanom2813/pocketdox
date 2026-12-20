// Dart only: WebSocket routes in Dart code (the routes of scripts use the same functions).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pocketdox/pocketdox.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  late SocketHub hub;

  ApiScenario(
    name: 'rooms, accounts and revoked sessions',
    beforeTestFunc: (TestApp app, ServeEvent e) {
      hub = SocketHub.of(app);
      e.router.ws(
        '/ws/{room}',
        SocketRoute(
          upgrade: (RequestEvent e) => e.pathValue('room') == 'none' ? throw newForbiddenError() : e.pathValue('room'),
          open: (SocketClient ws) {
            ws
              ..join('${ws.data}')
              ..emit('ready', ws.id);
          },
          events: <String, FutureOr<void> Function(SocketClient ws, Object? data)>{
            'chat': (SocketClient ws, Object? text) => ws.to('${ws.data}').emit('chat', text),
          },
        ),
        <Handler<RequestEvent>>[requireAuth()],
      );
    },
    sequenceFunc: (TestApp app, _) async {
      final Uri url = (await testServerUrl()).replace(scheme: 'ws');
      Future<(WebSocket, List<Object?>)> connect(String room, Record user, [String origin = '']) async {
        final WebSocket ws = await WebSocket.connect(
          url.replace(path: '/ws/$room').toString(),
          headers: <String, Object>{
            'Authorization': user.newAuthToken(),
            if (origin != '') 'Origin': origin,
          },
        );
        final List<Object?> got = <Object?>[];
        ws.listen((Object? m) => got.add(m is String && m.startsWith('[') ? jsonDecode(m) : m));
        return (ws, got);
      }

      Future<void> until(bool Function() done) async {
        for (int i = 0; !done(); i++) {
          if (i > 400) fail('nothing came');
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      final Record one = app.findAuthRecordByEmail('users', 'test@example.com');
      final Record two = app.findAuthRecordByEmail('users', 'test2@example.com');
      await expectLater(connect('none', one), throwsA(isA<WebSocketException>()));
      hub.allowedOrigins = const <String>['https://good.example'];
      await expectLater(connect('a', one, 'https://foreign.example'), throwsA(isA<WebSocketException>()));

      final (WebSocket a, List<Object?> gotA) = await connect('a', one, 'https://good.example');
      final (WebSocket _, List<Object?> gotB) = await connect('a', one, url.replace(scheme: 'http', path: '').toString());
      final (WebSocket c, List<Object?> gotC) = await connect('b', two);
      await until(() => gotA.length + gotB.length + gotC.length == 3);
      final String id = (gotA.removeAt(0)! as List<Object?>)[1]! as String;
      gotB.clear();
      gotC.clear();

      a.add('["chat",1]');
      await until(() => gotB.isNotEmpty);
      app.ws()
        ..toUser(one.id).emit('user', 2)
        ..toSocket(id).send('direct')
        ..toRooms(<String>['a', 'b']).exceptUser(one.id).send(<int>[1, 2])
        ..of('/ws/{room}').send('end');
      await until(() => <List<Object?>>[gotA, gotB, gotC].every((List<Object?> l) => l.contains('end')));
      expect(gotA, <Object?>[<Object?>['user', 2], 'direct', 'end']);
      expect(gotB, <Object?>[<Object?>['chat', 1], <Object?>['user', 2], 'end']);
      expect(gotC, <Object?>[<int>[1, 2], 'end']);

      one.refreshTokenKey();
      await app.save(one);
      await until(() => hub.clients.length == 1);
      expect(a.closeCode, 1008);
      c.add('["constructor",null]');
      await until(() => hub.clients.isEmpty);
      expect(c.closeCode, 1008);
    },
  ).test();

  ApiScenario(
    name: 'the token of a middleware ends the connection',
    beforeTestFunc: (TestApp app, ServeEvent e) {
      e.router.ws(
        '/ws/me',
        SocketRoute(open: (SocketClient ws) => ws.emit('hello', ws.userId)),
        <Handler<RequestEvent>>[
          Handler<RequestEvent>(
            func: (RequestEvent e) {
              final String token = e.uri.queryParameters['token']!;
              e
                ..auth = e.app.findAuthRecordByToken(token, <String>[tokenTypeAuth])
                ..state.headers = <String, String>{'authorization': token};
              return e.next();
            },
          ),
        ],
      );
    },
    sequenceFunc: (TestApp app, _) async {
      final Record user = app.findAuthRecordByEmail('users', 'test@example.com');
      final String token = user.newStaticAuthToken(const Duration(seconds: 2));
      final Uri url = (await testServerUrl()).replace(scheme: 'ws', path: '/ws/me', query: 'token=$token');
      final WebSocket ws = await WebSocket.connect('$url');
      expect(await ws.toList().timeout(const Duration(seconds: 15)), <Object?>['["hello","${user.id}"]']);
      expect((ws.closeCode, ws.closeReason), (1008, 'Session expired'));
    },
  ).test();
}
