// Ported from: apis/middlewares_rate_limit_test.go
//
// Go drives `mux.ServeHTTP` several times against one router (and a fake clock via synctest).
// Here the same request sequence goes through ApiScenario.sequenceFunc (a PocketDox-only hook of
// test/support/api_scenario.dart) against the real Dox server, with the real clock.
import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

typedef _Send = Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

void main() {
  group('DefaultRateLimitMiddleware', () {
    final List<({String url, int wait, bool authenticated, int expectedStatus})> scenarios =
        <({String url, int wait, bool authenticated, int expectedStatus})>[
      (url: '/norate', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/norate', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/norate', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/norate', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/norate', wait: 0, authenticated: false, expectedStatus: 200),

      (url: '/rate/a', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/a', wait: 900, authenticated: false, expectedStatus: 200), // (fixed window check) wait enough to ensure that it can't fit more than 2 requests in 1s
      (url: '/rate/a', wait: 900, authenticated: false, expectedStatus: 200),
      (url: '/rate/a', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/a', wait: 0, authenticated: false, expectedStatus: 429),
      (url: '/rate/a', wait: 0, authenticated: false, expectedStatus: 429),
      (url: '/rate/a', wait: 1000, authenticated: false, expectedStatus: 200),
      (url: '/rate/a', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/a', wait: 0, authenticated: false, expectedStatus: 429),

      (url: '/rate/b', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/b', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/b', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/b', wait: 0, authenticated: false, expectedStatus: 429),
      (url: '/rate/b', wait: 1000, authenticated: false, expectedStatus: 200),
      (url: '/rate/b', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/b', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/b', wait: 0, authenticated: false, expectedStatus: 429),

      // "auth" with guest (should fallback to the /rate/ rule)
      (url: '/rate/auth', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/auth', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/auth', wait: 0, authenticated: false, expectedStatus: 429),
      (url: '/rate/auth', wait: 0, authenticated: false, expectedStatus: 429),

      // "auth" rule with regular user (should match the /rate/auth rule)
      (url: '/rate/auth', wait: 0, authenticated: true, expectedStatus: 200),
      (url: '/rate/auth', wait: 0, authenticated: true, expectedStatus: 429),
      (url: '/rate/auth', wait: 0, authenticated: true, expectedStatus: 429),

      // "guest" with guest (should match the /rate/guest rule)
      (url: '/rate/guest', wait: 0, authenticated: false, expectedStatus: 200),
      (url: '/rate/guest', wait: 0, authenticated: false, expectedStatus: 429),
      (url: '/rate/guest', wait: 0, authenticated: false, expectedStatus: 429),

      // "guest" rule with regular user (should fallback to the /rate/ rule)
      (url: '/rate/guest', wait: 1000, authenticated: true, expectedStatus: 200),
      (url: '/rate/guest', wait: 0, authenticated: true, expectedStatus: 200),
      (url: '/rate/guest', wait: 0, authenticated: true, expectedStatus: 429),
      (url: '/rate/guest', wait: 0, authenticated: true, expectedStatus: 429),
    ];

    ApiScenario(
      name: 'default rate limit middleware',
      beforeTestFunc: (TestApp app, ServeEvent e) async {
        app.settings().rateLimits.enabled = true;
        app.settings().rateLimits.rules = <RateLimitRule>[
          RateLimitRule(label: '/rate/', maxRequests: 2, duration: 1),
          RateLimitRule(label: '/rate/b', maxRequests: 3, duration: 1),
          RateLimitRule(label: 'POST /rate/b', maxRequests: 1, duration: 1),
          RateLimitRule(label: '/rate/guest', maxRequests: 1, duration: 1, audience: rateLimitRuleAudienceGuest),
          RateLimitRule(label: '/rate/auth', maxRequests: 1, duration: 1, audience: rateLimitRuleAudienceAuth),
        ];

        e.router.get('/norate', (RequestEvent e) => e.string(200, 'norate')).bindFunc((RequestEvent e) => e.next());
        e.router.get('/rate/a', (RequestEvent e) => e.string(200, 'a'));
        e.router.get('/rate/b', (RequestEvent e) => e.string(200, 'b'));
        e.router.get('/rate/guest', (RequestEvent e) => e.string(200, 'guest'));
        e.router.get('/rate/auth', (RequestEvent e) => e.string(200, 'auth'));
      },
      sequenceFunc: (TestApp app, _Send send) async {
        for (int i = 0; i < scenarios.length; i++) {
          final ({String url, int wait, bool authenticated, int expectedStatus}) s = scenarios[i];
          final String prefix = '[${s.url}:${i + 1}] ';

          final Map<String, String> headers = <String, String>{};
          if (s.authenticated) {
            final Record auth = app.findAuthRecordByEmail('users', 'test@example.com');
            headers['Authorization'] = auth.newAuthToken();
          }

          if (s.wait > 0) {
            await Future<void>.delayed(Duration(milliseconds: s.wait));
          }

          final TestResponse res = await send('GET', s.url, headers: headers);

          if (res.status != s.expectedStatus) {
            fail('${prefix}Expected response status ${s.expectedStatus}, got ${res.status}');
          }
        }
      },
    ).test();
  });

  group('DefaultRateLimitMiddlewareSkipChecks', () {
    Future<List<int>> hit(_Send send, {Map<String, String> headers = const <String, String>{}}) async {
      final List<int> statusCodes = <int>[];
      for (int i = 0; i < 3; i++) {
        statusCodes.add((await send('GET', '/rate', headers: headers)).status);
      }
      return statusCodes;
    }

    void checkStatusCodes(List<int> got, List<int> expected) {
      if (expected.length != got.length) {
        fail('Expected status codes $expected, got $got');
      }

      for (int i = 0; i < expected.length; i++) {
        if (got[i] != expected[i]) {
          fail('Expected $i status code to be ${expected[i]}, got ${got[i]}:\n$got');
        }
      }
    }

    // Go loads the test IP from a "testIP" query param with an extra middleware, but none of the
    // sub-tests uses it (they set the x-test-ip header directly), so the middleware is not ported.
    //
    // Go runs the sub-tests one after the other against the same app/router (the limiter state is
    // shared between them) - the same is done with a single sequence here.
    ApiScenario(
      name: 'skip checks',
      beforeTestFunc: (TestApp app, ServeEvent e) async {
        app.settings().rateLimits.enabled = true;
        app.settings().rateLimits.rules = <RateLimitRule>[
          RateLimitRule(label: '/rate', maxRequests: 1, duration: 5),
        ];

        e.router.get('/rate', (RequestEvent e) => e.string(200, 'test'));
      },
      sequenceFunc: (TestApp app, _Send send) async {
        // base check
        app.settings().rateLimits.enabled = true;
        checkStatusCodes(await hit(send), <int>[200, 429, 429]);

        // disabled rate limiter
        app.settings().rateLimits.enabled = false;
        checkStatusCodes(await hit(send), <int>[200, 200, 200]);

        // authenticated as superuser
        app.settings().rateLimits.enabled = true;
        final Record superuser = app.findAuthRecordByEmail(collectionNameSuperusers, 'test@example.com');
        checkStatusCodes(
          await hit(send, headers: <String, String>{'Authorization': superuser.newAuthToken()}),
          <int>[200, 200, 200],
        );

        // excludedIPs (different)
        app.settings().rateLimits.enabled = true;
        app.settings().rateLimits.excludedIPs = <String>['10.0.0.0'];
        app.settings().trustedProxy.headers = <String>['x-test-ip'];
        // note: Go's request IP (httptest: 192.0.2.1) differs from the header IP, so the limiter bucket
        // of the "base check" is not reused. The real client IP of Dox is 127.0.0.1, so a different
        // header value is used to get a fresh bucket.
        checkStatusCodes(await hit(send, headers: <String, String>{'x-test-ip': '127.0.0.2'}), <int>[200, 429, 429]);

        // excludedIPs (match)
        app.settings().rateLimits.enabled = true;
        app.settings().rateLimits.excludedIPs = <String>['127.0.0.1'];
        app.settings().trustedProxy.headers = <String>['x-test-ip'];
        checkStatusCodes(await hit(send, headers: <String, String>{'x-test-ip': '127.0.0.1'}), <int>[200, 200, 200]);
      },
    ).test();
  });
}
