// Dart only: PocketBase has no counterpart. Dox reads a request body before the middlewares run and the Dox HTTP
// layer has no http.MaxBytesReader, so the Dart port has to enforce by itself what Go gets from its router:
// - the body limit of a route for chunked bodies (middlewares_body_limit.dart),
// - the decision of the routes without a body limit to read the body of a superuser only (dox_routes.dart),
// - the stricter isInternalIP of the OAuth2 avatar download (a deliberate difference, see docs/DIFFERENCES.md).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pocketdox/src/http/dox_routes.dart';
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/app/http/controllers/auth/oauth2.controller.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

/// Sends a chunked POST over a raw socket (the HTTP client of the tests always sends a Content-Length)
/// and gives the status of the response.
Future<int> _postChunked(
  Uri base,
  String path,
  String contentType,
  List<int> body, {
  int chunkSize = 7,
}) async {
  final Socket socket = await Socket.connect(base.host, base.port);
  try {
    socket.write(
      'POST $path HTTP/1.1\r\nHost: ${base.host}:${base.port}\r\nContent-Type: $contentType\r\n'
      'Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n',
    );
    for (int i = 0; i < body.length; i += chunkSize) {
      final List<int> chunk = body.sublist(
        i,
        i + chunkSize > body.length ? body.length : i + chunkSize,
      );
      socket.write('${chunk.length.toRadixString(16)}\r\n');
      socket.add(chunk);
      socket.write('\r\n');
    }
    socket.write('0\r\n\r\n');
    await socket.flush();
    final String head = utf8.decode(
      await socket.expand((List<int> c) => c).take(64).toList(),
      allowMalformed: true,
    );
    return int.parse(head.split(' ')[1]);
  } finally {
    socket.destroy();
  }
}

const int _limit = 40;
const String _boundary = 'pocketdoxtestboundary0123456789abcdef';

List<int> _json(String text) =>
    utf8.encode('{"a":"$text"}'); // 8 bytes of overhead
List<int> _urlEncoded(String text) =>
    utf8.encode('a=$text'); // 2 bytes of overhead
List<int> _multipart(String text) => utf8.encode(
  '--$_boundary\r\nContent-Disposition: form-data; name="a"\r\n\r\n$text\r\n--$_boundary--\r\n',
); // counted as the name (1 byte) and the value

void main() {
  group('BodyLimit chunked', () {
    // [name, content type, body, expected status]
    final List<(String, String, List<int>, int)> scenarios =
        <(String, String, List<int>, int)>[
          (
            'json ascii = limit',
            'application/json',
            _json('a' * (_limit - 8)),
            200,
          ),
          (
            'json ascii > limit',
            'application/json',
            _json('a' * (_limit - 7)),
            413,
          ),
          // 16 x 2 bytes = 32, but only 16 characters
          ('json non-ascii = limit', 'application/json', _json('é' * 16), 200),
          ('json non-ascii > limit', 'application/json', _json('é' * 17), 413),
          (
            'urlencoded ascii = limit',
            'application/x-www-form-urlencoded',
            _urlEncoded('a' * (_limit - 2)),
            200,
          ),
          (
            'urlencoded ascii > limit',
            'application/x-www-form-urlencoded',
            _urlEncoded('a' * (_limit - 1)),
            413,
          ),
          (
            'urlencoded non-ascii = limit',
            'application/x-www-form-urlencoded',
            _urlEncoded('é' * 19),
            200,
          ),
          (
            'urlencoded non-ascii > limit',
            'application/x-www-form-urlencoded',
            _urlEncoded('é' * 20),
            413,
          ),
          (
            'multipart non-ascii under limit',
            'multipart/form-data; boundary=$_boundary',
            _multipart('é' * 19),
            200,
          ),
          (
            'multipart non-ascii > limit',
            'multipart/form-data; boundary=$_boundary',
            _multipart('é' * 20),
            413,
          ),
          (
            'multipart ascii > limit',
            'multipart/form-data; boundary=$_boundary',
            _multipart('a' * _limit),
            413,
          ),
        ];

    ApiScenario(
      name: 'chunked bodies',
      beforeTestFunc: (TestApp app, ServeEvent e) {
        e.router
            .post('/c', (RequestEvent e) {
              e.bindBody();
              return e.json(200, <String, Object?>{});
            })
            .bind(<Handler<RequestEvent>>[bodyLimit(_limit)]);
      },
      sequenceFunc: (TestApp app, _) async {
        final Uri base = await testServerUrl();
        for (final (String name, String type, List<int> body, int status)
            in scenarios) {
          final int got = await _postChunked(base, '/c', type, body);
          expect(
            got,
            status,
            reason: '[$name] expected status $status, got $got',
          );
        }
      },
    ).test();
  });

  group('isSuperuserSender', () {
    late TestApp app;
    late String superuserToken;
    late String superuserFileToken;
    late String userToken;

    setUpAll(() async {
      app = await newTestApp();
      final Record superuser = app.findAuthRecordByEmail(
        collectionNameSuperusers,
        'test@example.com',
      );
      superuserToken = superuser.newAuthToken();
      superuserFileToken = superuser.newFileToken();
      userToken = app
          .findAuthRecordByEmail('users', 'test@example.com')
          .newAuthToken();
    });
    tearDownAll(() => app.cleanup());

    // [name, token, whitelist, trusted proxy headers, request headers, remote address, expected]
    final List<
      (
        String,
        String Function(),
        List<String>,
        List<String>,
        Map<String, List<String>>,
        String,
        bool,
      )
    >
    scenarios =
        <
          (
            String,
            String Function(),
            List<String>,
            List<String>,
            Map<String, List<String>>,
            String,
            bool,
          )
        >[
          (
            'no token',
            () => '',
            <String>[],
            <String>[],
            <String, List<String>>{},
            '127.0.0.1',
            false,
          ),
          (
            'regular user',
            () => userToken,
            <String>[],
            <String>[],
            <String, List<String>>{},
            '127.0.0.1',
            false,
          ),
          (
            'superuser file token',
            () => superuserFileToken,
            <String>[],
            <String>[],
            <String, List<String>>{},
            '127.0.0.1',
            false,
          ),
          (
            'superuser auth token',
            () => superuserToken,
            <String>[],
            <String>[],
            <String, List<String>>{},
            '127.0.0.1',
            true,
          ),
          (
            'superuser, empty whitelist, other IP',
            () => superuserToken,
            <String>[],
            <String>[],
            <String, List<String>>{},
            '1.2.3.4',
            true,
          ),
          (
            'superuser, whitelisted IP',
            () => superuserToken,
            <String>['127.0.0.1'],
            <String>[],
            <String, List<String>>{},
            '127.0.0.1',
            true,
          ),
          (
            'superuser, whitelisted subnet',
            () => superuserToken,
            <String>['10.0.0.0/8'],
            <String>[],
            <String, List<String>>{},
            '10.1.2.3',
            true,
          ),
          (
            'superuser, disallowed IP',
            () => superuserToken,
            <String>['10.0.0.1'],
            <String>[],
            <String, List<String>>{},
            '127.0.0.1',
            false,
          ),
          (
            'superuser, spoofed header without trusted proxy',
            () => superuserToken,
            <String>['10.0.0.1'],
            <String>[],
            <String, List<String>>{
              'x-forwarded-for': <String>['10.0.0.1'],
            },
            '1.2.3.4',
            false,
          ),
          (
            'superuser, whitelisted IP from the trusted proxy header',
            () => superuserToken,
            <String>['10.0.0.1'],
            <String>['x-forwarded-for'],
            <String, List<String>>{
              'x-forwarded-for': <String>['9.9.9.9', '10.0.0.1'],
            },
            '1.2.3.4',
            true,
          ),
          (
            'superuser, disallowed IP from the trusted proxy header',
            () => superuserToken,
            <String>['10.0.0.1'],
            <String>['x-forwarded-for'],
            <String, List<String>>{
              'x-forwarded-for': <String>['10.0.0.1', '9.9.9.9'],
            },
            '10.0.0.1',
            false,
          ),
        ];

    for (final (
          String,
          String Function(),
          List<String>,
          List<String>,
          Map<String, List<String>>,
          String,
          bool,
        )
        s
        in scenarios) {
      test(s.$1, () {
        app.settings().superuserIPs = s.$3;
        app.settings().trustedProxy.headers = s.$4;
        addTearDown(() {
          app.settings().superuserIPs = <String>[];
          app.settings().trustedProxy.headers = <String>[];
        });
        final String token = s.$2();
        expect(
          isSuperuserSender(
            app,
            token == '' ? '' : 'Bearer $token',
            (String h) => s.$5[h],
            s.$6,
          ),
          s.$7,
        );
      });
    }
  });

  group('isInternalIP', () {
    final List<(String, bool)> addresses = <(String, bool)>[
      // public ones stay allowed
      ('8.8.8.8', false),
      ('1.1.1.1', false),
      ('93.184.216.34', false),
      ('100.63.255.255', false),
      ('100.128.0.1', false),
      ('172.15.0.1', false),
      ('172.32.0.1', false),
      ('192.0.1.1', false),
      ('198.17.255.255', false),
      ('198.20.0.1', false),
      ('223.255.255.255', false),
      ('2606:4700:4700::1111', false),
      ('2001:4860:4860::8888', false),
      ('::ffff:8.8.8.8', false),
      ('64:ff9b::808:808', false), // NAT64 of 8.8.8.8
      ('2002:808:808::1', false), // 6to4 of 8.8.8.8
      ('::808:808', false), // IPv4-compatible 8.8.8.8
      // same as Go
      ('0.0.0.0', true),
      ('127.0.0.1', true),
      ('127.255.255.254', true),
      ('10.0.0.1', true),
      ('172.16.0.1', true),
      ('172.31.255.255', true),
      ('192.168.1.1', true),
      ('169.254.169.254', true),
      ('224.0.0.1', true),
      ('::', true),
      ('::1', true),
      ('fc00::1', true),
      ('fd12:3456::1', true),
      ('fe80::1', true),
      ('ff02::1', true),
      ('::ffff:127.0.0.1', true),
      ('::ffff:10.0.0.1', true),
      // stricter than Go
      ('0.1.2.3', true),
      ('100.64.0.1', true),
      ('100.127.255.255', true),
      ('192.0.0.8', true),
      ('198.18.0.1', true),
      ('198.19.255.255', true),
      ('240.0.0.1', true),
      ('255.255.255.255', true),
      ('::7f00:1', true), // IPv4-compatible 127.0.0.1
      ('::a00:1', true), // IPv4-compatible 10.0.0.1
      ('64:ff9b::7f00:1', true), // NAT64 of 127.0.0.1
      ('64:ff9b::a9fe:a9fe', true), // NAT64 of 169.254.169.254
      ('64:ff9b:1::1', true),
      ('2002:7f00:1::1', true), // 6to4 of 127.0.0.1
      ('2002:a9fe:a9fe::1', true), // 6to4 of 169.254.169.254
      ('::ffff:100.64.0.1', true),
    ];

    for (final (String ip, bool internal) in addresses) {
      test('$ip is ${internal ? 'internal' : 'public'}', () {
        expect(isInternalIP(InternetAddress(ip)), internal);
      });
    }
  });
}
