// Ported from: apis/record_auth_methods_test.go

import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('RecordAuthMethodsList', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'missing collection',
        method: 'GET',
        url: '/api/collections/missing/auth-methods',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non auth collection',
        method: 'GET',
        url: '/api/collections/demo1/auth-methods',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'auth collection with none auth methods allowed',
        method: 'GET',
        url: '/api/collections/nologin/auth-methods',
        expectedStatus: 200,
        expectedContent: <String>['"password":{"identityFields":[],"enabled":false}', '"oauth2":{"providers":[],"enabled":false}', '"mfa":{"enabled":false,"duration":0}', '"otp":{"enabled":false,"duration":0}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'auth collection with all auth methods allowed',
        method: 'GET',
        url: '/api/collections/users/auth-methods',
        expectedStatus: 200,
        expectedContent: <String>['"password":{"identityFields":["email","username"],"enabled":true}', '"mfa":{"enabled":true,"duration":1800}', '"otp":{"enabled":true,"duration":300}', '"oauth2":{', '"providers":[{', '"name":"google"', '"name":"gitlab"', '"logo":"<svg', '"logo":""', '"state":', '"displayName":', '"codeVerifier":', '"codeChallenge":', '"codeChallengeMethod":', '"authURL":', 'redirect_uri="'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - nologin:listAuthMethods',
        method: 'GET',
        url: '/api/collections/nologin/auth-methods',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:listAuthMethods'), RateLimitRule(maxRequests: 0, label: 'nologin:listAuthMethods')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:listAuthMethods',
        method: 'GET',
        url: '/api/collections/nologin/auth-methods',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:listAuthMethods')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
