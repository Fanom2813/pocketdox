// Ported from: apis/record_auth_verification_confirm_test.go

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
  group('RecordConfirmVerification', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'empty data',
        method: 'POST',
        url: '/api/collections/users/confirm-verification',
        body: '',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"token":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid data format',
        method: 'POST',
        url: '/api/collections/users/confirm-verification',
        body: '{"password',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'expired token',
        method: 'POST',
        url: '/api/collections/users/confirm-verification',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MTY0MDk5MTY2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.qqelNNL2Udl6K_TJ282sNHYCpASgA6SIuSVKGfBHMZU"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"token":{"code":"validation_invalid_token"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-verification token',
        method: 'POST',
        url: '/api/collections/users/confirm-verification',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"token":{"code":"validation_invalid_token"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non auth collection',
        method: 'POST',
        url: '/api/collections/demo1/confirm-verification?expand=rel,missing',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.SetHpu2H-x-q4TIUz-xiQjwi7MNwLCLvSs4O0hUSp0E"\n\t\t\t}',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'different auth collection',
        method: 'POST',
        url: '/api/collections/clients/confirm-verification?expand=rel,missing',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.SetHpu2H-x-q4TIUz-xiQjwi7MNwLCLvSs4O0hUSp0E"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{"token":{"code":"validation_token_collection_mismatch"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid token',
        method: 'POST',
        url: '/api/collections/users/confirm-verification',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.SetHpu2H-x-q4TIUz-xiQjwi7MNwLCLvSs4O0hUSp0E"\n\t\t\t}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordConfirmVerificationRequest': 1, 'OnModelUpdate': 1, 'OnModelValidate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordValidate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteSuccess': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteSuccess': 2},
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
				final user = app.findAuthRecordByEmail('users', 'test@example.com');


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
        name: 'valid token (disabled password auth)',
        method: 'POST',
        url: '/api/collections/users/confirm-verification',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.SetHpu2H-x-q4TIUz-xiQjwi7MNwLCLvSs4O0hUSp0E"\n\t\t\t}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordConfirmVerificationRequest': 1, 'OnModelUpdate': 1, 'OnModelValidate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordValidate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteSuccess': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteSuccess': 2},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final user = app.findAuthRecordByEmail('users', 'test@example.com');


				user.collection().passwordAuth.enabled = false;
				await app.save(user.collection());

				if (user.verified()) {
					fail('Expected the user to be unverified before the confirmation');
				}

				if (!await user.validatePassword('1234567890')) {
					fail('Expected password to be valid');
				}


				final externalAuths = app.findAllExternalAuthsByRecord(user);

				if (externalAuths.length == 0) {
					fail('Expected at least one external auths');
				}
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (!user.verified()) {
					fail('Expected the user to be verified after the confirmation');
				}

				if (await user.validatePassword('1234567890')) {
					fail('Expected the user password to be reset');
				}


				final externalAuths = app.findAllExternalAuthsByRecord(user);

				if (externalAuths.length > 0) {
					fail('Expected all external auths to be cleared, found ${externalAuths.length}');
				}
			},
      ),
      ApiScenario(
        name: 'valid token (already verified)',
        method: 'POST',
        url: '/api/collections/users/confirm-verification',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6Im9hcDY0MGNvdDR5cnUycyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsImVtYWlsIjoidGVzdDJAZXhhbXBsZS5jb20ifQ.QQmM3odNFVk6u4J4-5H8IBM3dfk9YCD7mPW-8PhBAI8"\n\t\t\t}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordConfirmVerificationRequest': 1},
      ),
      ApiScenario(
        name: 'valid verification token from a collection without allowed login',
        method: 'POST',
        url: '/api/collections/nologin/confirm-verification',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6ImRjNDlrNmpnZWpuNDBoMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6ImtwdjcwOXNrMmxxYnFrOCIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.5GmuZr4vmwk3Cb_3ZZWNxwbE75KZC-j71xxIPR9AsVw"\n\t\t\t}',
        expectedStatus: 204,
        expectedContent: <String>[],
        expectedEvents: <String, int>{'*': 0, 'OnRecordConfirmVerificationRequest': 1, 'OnModelUpdate': 1, 'OnModelValidate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordValidate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1},
      ),
      ApiScenario(
        name: 'OnRecordConfirmVerificationRequest tx body write check',
        method: 'POST',
        url: '/api/collections/users/confirm-verification',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.SetHpu2H-x-q4TIUz-xiQjwi7MNwLCLvSs4O0hUSp0E"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordConfirmVerificationRequest().bindFunc((RecordConfirmVerificationRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnRecordConfirmVerificationRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'RateLimit rule - nologin:confirmVerification',
        method: 'POST',
        url: '/api/collections/nologin/confirm-verification',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6ImRjNDlrNmpnZWpuNDBoMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6ImtwdjcwOXNrMmxxYnFrOCIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.5GmuZr4vmwk3Cb_3ZZWNxwbE75KZC-j71xxIPR9AsVw"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:confirmVerification'), RateLimitRule(maxRequests: 0, label: 'nologin:confirmVerification')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:confirmVerification',
        method: 'POST',
        url: '/api/collections/nologin/confirm-verification',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6ImRjNDlrNmpnZWpuNDBoMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6ImtwdjcwOXNrMmxxYnFrOCIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.5GmuZr4vmwk3Cb_3ZZWNxwbE75KZC-j71xxIPR9AsVw"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:confirmVerification')];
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
