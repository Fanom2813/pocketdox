// Ported from: core/event_request_test.go
//
// Go builds a core.RequestEvent by hand (http.NewRequest). A RequestEvent of this port needs a live Dox request,
// so each scenario registers a probe route in the app router, runs the Go test body inside of the handler and
// reports the failures of the body from the sequence (like test/tools/router/event_test.dart).
//
// - TestEventRequestRealIP sends the repeated headers over a raw socket (the ApiScenario client takes one
//   value per header name and dart:io folds repeated lines into one). The remote address is the loopback one of the test server.
import 'dart:async';
import 'dart:io';

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/deterministic_json.dart';
import '../support/test_app.dart';

typedef _Send = Future<TestResponse> Function(
  String method,
  String url, {
  Object? body,
  Map<String, String> headers,
});

/// Runs [fn] inside of a route handler and fails the test with the error of [fn] (if any).
void _eventTest(
  String name,
  FutureOr<void> Function(TestApp app, RequestEvent e) fn, {
  String method = 'GET',
  String url = '/probe',
  Object? body,
  Map<String, String> headers = const <String, String>{},
  Future<void> Function(TestApp app, _Send send)? sequence,
}) {
  Object? failure;
  StackTrace? failureStack;

  ApiScenario(
    name: name,
    beforeTestFunc: (TestApp app, ServeEvent e) {
      e.router.any('/probe', (RequestEvent e) async {
        try {
          await fn(app, e);
        } catch (err, st) {
          failure = err;
          failureStack = st;
        }
        e.noContent(204);
      });
    },
    sequenceFunc: (TestApp app, _Send send) async {
      if (sequence != null) {
        await sequence(app, send);
      } else {
        await send(method, url, body: body, headers: headers);
      }
      if (failure != null) {
        Error.throwWithStackTrace(failure!, failureStack!);
      }
    },
  ).test();
}

/// Go builds the request by hand, so it has only the headers of the test. A real request also carries the headers of
/// the HTTP client, which are removed here.
RequestInfo _requestInfo(RequestEvent e) {
  final RequestInfo info = e.requestInfo();
  for (final String name in <String>[
    'accept_encoding',
    'content_length',
    'host',
    'user_agent',
  ]) {
    info.headers.remove(name);
  }
  return info;
}

void main() {
  group('EventRequestRealIP', () {
    const Map<String, List<String>> headers = <String, List<String>>{
      'CF-Connecting-IP': <String>['1.2.3.4', '1.1.1.1'],
      'Fly-Client-IP': <String>['1.2.3.4', '1.1.1.2'],
      'X-Real-IP': <String>['1.2.3.4', '1.1.1.3,1.1.1.4'],
      'X-Forwarded-For': <String>['1.2.3.4', 'invalid,1.1.1.5,1.1.1.6,invalid'],
    };

    final List<
      ({
        String name,
        List<String> trustedHeaders,
        bool useLeftmostIP,
        String expected,
      })
    >
    scenarios =
        <
          ({
            String name,
            List<String> trustedHeaders,
            bool useLeftmostIP,
            String expected,
          })
        >[
          (
            name: 'no trusted headers',
            trustedHeaders: <String>[],
            useLeftmostIP: false,
            expected: '127.0.0.1',
          ),
          (
            name: 'non-matching trusted header',
            trustedHeaders: <String>['header1', 'header2'],
            useLeftmostIP: false,
            expected: '127.0.0.1',
          ),
          (
            name: 'trusted X-Real-IP (rightmost)',
            trustedHeaders: <String>['header1', 'x-real-ip', 'x-forwarded-for'],
            useLeftmostIP: false,
            expected: '1.1.1.4',
          ),
          (
            name: 'trusted X-Real-IP (leftmost)',
            trustedHeaders: <String>['header1', 'x-real-ip', 'x-forwarded-for'],
            useLeftmostIP: true,
            expected: '1.1.1.3',
          ),
          (
            name: 'trusted X-Forwarded-For (rightmost)',
            trustedHeaders: <String>['header1', 'x-forwarded-for'],
            useLeftmostIP: false,
            expected: '1.1.1.6',
          ),
          (
            name: 'trusted X-Forwarded-For (leftmost)',
            trustedHeaders: <String>['header1', 'x-forwarded-for'],
            useLeftmostIP: true,
            expected: '1.1.1.5',
          ),
        ];

    for (final ({
          String name,
          List<String> trustedHeaders,
          bool useLeftmostIP,
          String expected,
        })
        s
        in scenarios) {
      _eventTest(
        s.name,
        (TestApp app, RequestEvent e) {
          // the settings of the test app are shared with the handler
          expect(e.realIP(), s.expected);
        },
        sequence: (TestApp app, _Send send) async {
          app.settings().trustedProxy.headers = s.trustedHeaders;
          app.settings().trustedProxy.useLeftmostIP = s.useLeftmostIP;

          // dart:io folds repeated header lines into one "a, b" line, so the request is written by hand to keep
          // every value on its own header line like http.Header.Add of the Go test
          final Uri url = (await testServerUrl()).resolve('/probe');
          final Socket socket = await Socket.connect(url.host, url.port);
          try {
            final StringBuffer raw = StringBuffer(
              'GET ${url.path} HTTP/1.1\r\nHost: ${url.host}:${url.port}\r\nConnection: close\r\n',
            );
            headers.forEach((String k, List<String> values) {
              for (final String v in values) {
                raw.write('$k: $v\r\n');
              }
            });
            raw.write('\r\n');
            socket.write(raw.toString());
            await socket.flush();
            await socket.drain<void>();
          } finally {
            socket.destroy();
          }
        },
      );
    }
  });

  group('EventRequestHasSuperUserAuth', () {
    for (final (String name, String? collection, bool expected)
        in <(String, String?, bool)>[
          ('nil record', null, false),
          ('regular user record', 'users', false),
          ('superuser record', collectionNameSuperusers, true),
        ]) {
      _eventTest(name, (TestApp app, RequestEvent e) {
        e.auth = collection == null
            ? null
            : app.findAuthRecordByEmail(collection, 'test@example.com');

        expect(e.hasSuperuserAuth(), expected);
      });
    }
  });

  _eventTest(
    'RequestEventRequestInfo',
    (TestApp app, RequestEvent event) {
      final Collection userCol = app.findCollectionByNameOrId('users');

      final Record user1 = Record(userCol)
        ..id = 'user1'
        ..setEmail('test1@example.com');

      final Record user2 = Record(userCol)
        ..id = 'user2'
        ..setEmail('test2@example.com');

      event.set(requestEventKeyInfoContext, 'test');
      event.auth = user1;

      // init
      RequestInfo info = _requestInfo(event);

      String rawStr = deterministicJson(info, keepTopLevelOrder: true);

      String expected =
          '{"query":{"q1":"123","q2":"456"},"headers":{"content_type":"application/json","x_test":"test"},"body":{"a":123,"b":"test"},"auth":{"avatar":"","collectionId":"_pb_users_auth_","collectionName":"users","created":"","emailVisibility":false,"file":[],"id":"user1","name":"","rel":"","updated":"","username":"","verified":false},"method":"POST","context":"test"}';

      expect(rawStr, expected, reason: 'init');

      // change user and context
      event.set(requestEventKeyInfoContext, 'test2');
      event.auth = user2;

      info = _requestInfo(event);

      rawStr = deterministicJson(info, keepTopLevelOrder: true);

      expected = '{"query":{"q1":"123","q2":"456"},"headers":{"content_type":"application/json","x_test":"test"},"body":{"a":123,"b":"test"},"auth":{"avatar":"","collectionId":"_pb_users_auth_","collectionName":"users","created":"","emailVisibility":false,"file":[],"id":"user2","name":"","rel":"","updated":"","username":"","verified":false},"method":"POST","context":"test2"}';

      expect(rawStr, expected, reason: 'change user and context');
    },
    method: 'POST',
    url: '/probe?q1=123&q2=456',
    body: '{"a":123,"b":"test"}',
    headers: <String, String>{
      'content-type': 'application/json',
      'x-test': 'test',
    },
  );

  group('RequestInfoHasSuperuserAuth', () {
    for (final (String name, String? collection, bool expected)
        in <(String, String?, bool)>[
          ('nil record', null, false),
          ('regular user record', 'users', false),
          ('superuser record', collectionNameSuperusers, true),
        ]) {
      _eventTest(
        name,
        (TestApp app, RequestEvent event) {
          event.auth = collection == null
              ? null
              : app.findAuthRecordByEmail(collection, 'test@example.com');

          final RequestInfo info = _requestInfo(event);

          expect(info.hasSuperuserAuth(), expected);
        },
        method: 'POST',
        url: '/probe?q1=123&q2=456',
        body: '{"a":123,"b":"test"}',
      );
    }
  });

  _eventTest(
    'RequestInfoClone',
    (TestApp app, RequestEvent event) {
      final Collection userCol = app.findCollectionByNameOrId('users');

      final Record user = Record(userCol)
        ..id = 'user1'
        ..setEmail('test1@example.com');

      event.auth = user;

      final RequestInfo info = _requestInfo(event);

      final RequestInfo clone = info.clone();

      // modify the clone fields to ensure that it is a shallow copy
      clone.headers['new_header'] = 'test';
      clone.query['new_query'] = 'test';
      clone.body['new_body'] = 'test';
      clone.auth!.id = 'user2'; // should be a Fresh copy of the record

      // check the original data
      // ---
      final String originalRawStr = deterministicJson(
        info,
        keepTopLevelOrder: true,
      );

      const String expectedRawStr =
          '{"query":{"q1":"123","q2":"456"},"headers":{"content_type":"application/json"},"body":{"a":123,"b":"test"},"auth":{"avatar":"","collectionId":"_pb_users_auth_","collectionName":"users","created":"","emailVisibility":false,"file":[],"id":"user1","name":"","rel":"","updated":"","username":"","verified":false},"method":"POST","context":"default"}';
      expect(originalRawStr, expectedRawStr, reason: 'original info');

      // check the clone data
      // ---
      final String cloneRawStr = deterministicJson(
        clone,
        keepTopLevelOrder: true,
      );

      const String expectedCloneStr =
          '{"query":{"new_query":"test","q1":"123","q2":"456"},"headers":{"content_type":"application/json","new_header":"test"},"body":{"a":123,"b":"test","new_body":"test"},"auth":{"avatar":"","collectionId":"_pb_users_auth_","collectionName":"users","created":"","emailVisibility":false,"file":[],"id":"user2","name":"","rel":"","updated":"","username":"","verified":false},"method":"POST","context":"default"}';
      expect(cloneRawStr, expectedCloneStr, reason: 'clone info');
    },
    method: 'POST',
    url: '/probe?q1=123&q2=456',
    body: '{"a":123,"b":"test"}',
  );
}
