// Ported from: apis/record_auth_password_reset_request_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('RecordRequestPasswordReset', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'not an auth collection',
        method: 'POST',
        url: '/api/collections/demo1/request-password-reset',
        body: '',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'empty data',
        method: 'POST',
        url: '/api/collections/users/request-password-reset',
        body: '',
        expectedStatus: 400,
        expectedContent: <String>['"data":{"email":{"code":"validation_required","message":"Cannot be blank."}}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid data',
        method: 'POST',
        url: '/api/collections/users/request-password-reset',
        body: '{"email',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'existing auth record in a collection with disabled password login',
        method: 'POST',
        url: '/api/collections/nologin/request-password-reset',
        body: '{"email":"test@example.com"}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'missing auth record',
        method: 'POST',
        url: '/api/collections/users/request-password-reset',
        body: '{"email":"missing@example.com"}',
        delay: const Duration(milliseconds: 100),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 0) {
					fail('Expected zero emails, got ${app.testMailer.totalSend()}');
				}
			},
      ),
      ApiScenario(
        name: 'existing auth record',
        method: 'POST',
        url: '/api/collections/users/request-password-reset',
        body: '{"email":"test@example.com"}',
        delay: const Duration(milliseconds: 100),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordRequestPasswordResetRequest': 1, 'OnMailerSend': 1, 'OnMailerRecordPasswordResetSend': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (!app.testMailer.lastMessage().html.contains('/auth/confirm-password-reset')) {
					fail('Expected password reset email, got\n${app.testMailer.lastMessage().html}');
				}
			},
      ),
      ApiScenario(
        name: 'existing auth record (after already sent)',
        method: 'POST',
        url: '/api/collections/users/request-password-reset',
        body: '{"email":"test@example.com"}',
        delay: const Duration(milliseconds: 100),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0},
        beforeTestFunc: (TestApp app, ServeEvent e) async {

				final Record authRecord = app.findAuthRecordByEmail('users', 'test@example.com');

				final String resendKey = '@limitPasswordResetEmail_${authRecord.collection().id}${authRecord.id}';
				setTemporary(app, resendKey, true, const Duration(minutes: 2));
			},
      ),
      ApiScenario(
        name: 'OnRecordRequestPasswordResetRequest tx body write check',
        method: 'POST',
        url: '/api/collections/users/request-password-reset',
        body: '{"email":"test@example.com"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordRequestPasswordResetRequest().bindFunc((RecordRequestPasswordResetRequestEvent e) async {
					final App original = e.app;
					return await e.app.runInTransaction((App txApp) async {
						e.app = txApp;
						try {
						await e.next();

						throw e.badRequestError('TX_ERROR', null);
					} finally { e.app = original; }
});
				});
			},
        expectedStatus: 400,
        expectedEvents: <String, int>{'OnRecordRequestPasswordResetRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'RateLimit rule - users:requestPasswordReset',
        method: 'POST',
        url: '/api/collections/users/request-password-reset',
        body: '{"email":"missing@example.com"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:requestPasswordReset'), RateLimitRule(maxRequests: 0, label: 'users:requestPasswordReset')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:requestPasswordReset',
        method: 'POST',
        url: '/api/collections/users/request-password-reset',
        body: '{"email":"missing@example.com"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:requestPasswordReset')];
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
