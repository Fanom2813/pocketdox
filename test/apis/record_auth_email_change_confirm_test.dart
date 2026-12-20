// Ported from: apis/record_auth_email_change_confirm_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/external_auth_model.dart';
import 'package:pocketdox/src/core/record_model_auth.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('RecordConfirmEmailChange', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'not an auth collection',
        method: 'POST',
        url: '/api/collections/demo1/confirm-email-change',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'empty data',
        method: 'POST',
        url: '/api/collections/users/confirm-email-change',
        body: '',
        expectedStatus: 400,
        expectedContent: <String>['"data":', '"token":{"code":"validation_required"', '"password":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid data',
        method: 'POST',
        url: '/api/collections/users/confirm-email-change',
        body: '{"token',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'expired token and correct password',
        method: 'POST',
        url: '/api/collections/users/confirm-email-change',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsInR5cGUiOiJlbWFpbENoYW5nZSIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSIsIm5ld0VtYWlsIjoiY2hhbmdlQGV4YW1wbGUuY29tIiwiZXhwIjoxNjQwOTkxNjYxfQ.dff842MO0mgRTHY8dktp0dqG9-7LGQOgRuiAbQpYBls",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"token":{', '"code":"validation_invalid_token"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-email change token',
        method: 'POST',
        url: '/api/collections/users/confirm-email-change',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"token":{', '"code":"validation_invalid_token_payload"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid token and incorrect password',
        method: 'POST',
        url: '/api/collections/users/confirm-email-change',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsInR5cGUiOiJlbWFpbENoYW5nZSIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSIsIm5ld0VtYWlsIjoiY2hhbmdlQGV4YW1wbGUuY29tIiwiZXhwIjoyNTI0NjA0NDYxfQ.Y7mVlaEPhJiNPoIvIqbIosZU4c4lEhwysOrRR8c95iU",\n\t\t\t\t"password":"1234567891"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"password":{', '"code":"validation_invalid_password"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid token and correct password',
        method: 'POST',
        url: '/api/collections/users/confirm-email-change',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsInR5cGUiOiJlbWFpbENoYW5nZSIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSIsIm5ld0VtYWlsIjoiY2hhbmdlQGV4YW1wbGUuY29tIiwiZXhwIjoyNTI0NjA0NDYxfQ.Y7mVlaEPhJiNPoIvIqbIosZU4c4lEhwysOrRR8c95iU",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordConfirmEmailChangeRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnRecordValidate': 1, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteSuccess': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteSuccess': 2},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (user.verified()) {
					fail('Expected the user to be unverified before the confirmation');
				}


				final externalAuths = app.findAllExternalAuthsByRecord(user);

				if (externalAuths.length == 0) {
					fail('Expected at least one external auths');
				}
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final user = app.findAuthRecordByEmail('users', 'change@example.com');


				if (!user.verified()) {
					fail('Expected the user to be verified after the confirmation');
				}


				final externalAuths = app.findAllExternalAuthsByRecord(user);

				if (externalAuths.length > 0) {
					fail('Expected all external auths to be cleared, found ${externalAuths.length}');
				}
			},
      ),
      ApiScenario(
        name: 'valid token in different auth collection',
        method: 'POST',
        url: '/api/collections/clients/confirm-email-change',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsInR5cGUiOiJlbWFpbENoYW5nZSIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSIsIm5ld0VtYWlsIjoiY2hhbmdlQGV4YW1wbGUuY29tIiwiZXhwIjoyNTI0NjA0NDYxfQ.Y7mVlaEPhJiNPoIvIqbIosZU4c4lEhwysOrRR8c95iU",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"token":{"code":"validation_token_collection_mismatch"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'OnRecordConfirmEmailChangeRequest tx body write check',
        method: 'POST',
        url: '/api/collections/users/confirm-email-change',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsInR5cGUiOiJlbWFpbENoYW5nZSIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSIsIm5ld0VtYWlsIjoiY2hhbmdlQGV4YW1wbGUuY29tIiwiZXhwIjoyNTI0NjA0NDYxfQ.Y7mVlaEPhJiNPoIvIqbIosZU4c4lEhwysOrRR8c95iU",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordConfirmEmailChangeRequest().bindFunc((RecordConfirmEmailChangeRequestEvent e) async {
					final original = e.app;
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
        expectedEvents: <String, int>{'OnRecordConfirmEmailChangeRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'RateLimit rule - users:confirmEmailChange',
        method: 'POST',
        url: '/api/collections/users/confirm-email-change',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsInR5cGUiOiJlbWFpbENoYW5nZSIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSIsIm5ld0VtYWlsIjoiY2hhbmdlQGV4YW1wbGUuY29tIiwiZXhwIjoyNTI0NjA0NDYxfQ.Y7mVlaEPhJiNPoIvIqbIosZU4c4lEhwysOrRR8c95iU",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:confirmEmailChange'), RateLimitRule(maxRequests: 0, label: 'users:confirmEmailChange')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:confirmEmailChange',
        method: 'POST',
        url: '/api/collections/users/confirm-email-change',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsInR5cGUiOiJlbWFpbENoYW5nZSIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSIsIm5ld0VtYWlsIjoiY2hhbmdlQGV4YW1wbGUuY29tIiwiZXhwIjoyNTI0NjA0NDYxfQ.Y7mVlaEPhJiNPoIvIqbIosZU4c4lEhwysOrRR8c95iU",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:confirmEmailChange')];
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
