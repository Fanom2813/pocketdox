// Ported from: apis/record_auth_verification_request_test.go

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
  group('RecordRequestVerification', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'not an auth collection',
        method: 'POST',
        url: '/api/collections/demo1/request-verification',
        body: '',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'empty data',
        method: 'POST',
        url: '/api/collections/users/request-verification',
        body: '',
        expectedStatus: 400,
        expectedContent: <String>['"data":{"email":{"code":"validation_required","message":"Cannot be blank."}}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid data',
        method: 'POST',
        url: '/api/collections/users/request-verification',
        body: '{"email',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'missing auth record',
        method: 'POST',
        url: '/api/collections/users/request-verification',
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
        name: 'already verified auth record',
        method: 'POST',
        url: '/api/collections/users/request-verification',
        body: '{"email":"test2@example.com"}',
        delay: const Duration(milliseconds: 100),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordRequestVerificationRequest': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 0) {
					fail('Expected zero emails, got ${app.testMailer.totalSend()}');
				}
			},
      ),
      ApiScenario(
        name: 'existing auth record',
        method: 'POST',
        url: '/api/collections/users/request-verification',
        body: '{"email":"test@example.com"}',
        delay: const Duration(milliseconds: 100),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordRequestVerificationRequest': 1, 'OnMailerSend': 1, 'OnMailerRecordVerificationSend': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (!app.testMailer.lastMessage().html.contains('/auth/confirm-verification')) {
					fail('Expected verification email, got\n${app.testMailer.lastMessage().html}');
				}
			},
      ),
      ApiScenario(
        name: 'existing auth record (after already sent)',
        method: 'POST',
        url: '/api/collections/users/request-verification',
        body: '{"email":"test@example.com"}',
        delay: const Duration(milliseconds: 100),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0},
        beforeTestFunc: (TestApp app, ServeEvent e) async {

				final Record authRecord = app.findFirstRecordByData('users', 'email', 'test@example.com');

				final String resendKey = '@limitVerificationEmail_${authRecord.collection().id}${authRecord.id}';
				setTemporary(app, resendKey, true, const Duration(minutes: 2));
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 0) {
					fail('Expected zero emails, got ${app.testMailer.totalSend()}');
				}
			},
      ),
      ApiScenario(
        name: 'OnRecordRequestVerificationRequest tx body write check',
        method: 'POST',
        url: '/api/collections/users/request-verification',
        body: '{"email":"test@example.com"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordRequestVerificationRequest().bindFunc((RecordRequestVerificationRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnRecordRequestVerificationRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'RateLimit rule - users:requestVerification',
        method: 'POST',
        url: '/api/collections/users/request-verification',
        body: '{"email":"test@example.com"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:requestVerification'), RateLimitRule(maxRequests: 0, label: 'users:requestVerification')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:requestVerification',
        method: 'POST',
        url: '/api/collections/users/request-verification',
        body: '{"email":"test@example.com"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:requestVerification')];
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
