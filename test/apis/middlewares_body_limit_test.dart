// Ported from: apis/middlewares_body_limit_test.go
//
// Go drives `mux.ServeHTTP` against one router; here the requests go through ApiScenario.sequenceFunc
// (a PocketDox-only hook of test/support/api_scenario.dart).
//
// Differences from the Go test:
// - the "(lazy content-length check)" scenarios (req.ContentLength = -1) and the "io.ReadAll io.EOF
//   exact limit check" one (also lazy) are left out: the Dox test client always sends a Content-Length.
// - the handler reads the body with e.bindBody(), which returns a JSON object, so the body is
//   `{"a":"<n x a>"}` (8 bytes overhead) instead of the Go `"<n x a>"` (2 bytes overhead). The repeat
//   counts are adjusted to keep the same total body size as the Go scenarios (= limit and limit + 2).
import 'dart:convert';

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

typedef _Send = Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

String _body(int totalSize) => '{"a":"${'a' * (totalSize - 8)}"}';

void main() {
  group('BodyLimitMiddleware', () {
    const int customLimit = 20;

    final List<({String name, String url, String body, int expectedStatus})> scenarios =
        <({String name, String url, String body, int expectedStatus})>[
      (
        name: '(eager content-length check) with body = default limit',
        url: '/a',
        body: _body(defaultMaxBodySize),
        expectedStatus: 200,
      ),
      (
        name: '(eager content-length check) with body > default limit',
        url: '/a',
        body: _body(defaultMaxBodySize + 2),
        expectedStatus: 413,
      ),
      // ---
      (
        name: '(eager content-length check) with body = custom limit',
        url: '/b',
        body: _body(customLimit),
        expectedStatus: 200,
      ),
      (
        name: '(eager content-length check) with body > custom limit',
        url: '/b',
        body: _body(customLimit + 2),
        expectedStatus: 413,
      ),
    ];

    ApiScenario(
      name: 'body limit middleware',
      beforeTestFunc: (TestApp app, ServeEvent e) async {
        Future<void> testHandler(RequestEvent e) async {
          // read the body multiple times to ensure that the limited
          // reader guards and rereads are invoked
          e.bindBody();
          final Map<String, Object?> result = e.bindBody();

          e.json(200, result);
        }

        e.router.post('/a', testHandler); // default global BodyLimit check
        e.router.post('/b', testHandler).bind(<Handler<RequestEvent>>[bodyLimit(customLimit)]);
      },
      sequenceFunc: (TestApp app, _Send send) async {
        for (final ({String name, String url, String body, int expectedStatus}) s in scenarios) {
          final TestResponse res = await send('POST', s.url, body: utf8.encode(s.body));

          if (res.status != s.expectedStatus) {
            fail('[${s.name}] Expected response status ${s.expectedStatus}, got ${res.status}');
          }
        }
      },
    ).test();
  });
}
