// Ported from: apis/record_auth_password_reset_confirm_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/external_auth_model.dart';
import 'package:pocketdox/src/core/record_model_auth.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import '../support/request.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('RecordConfirmPasswordReset', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'empty data',
        method: 'POST',
        url: '/api/collections/users/confirm-password-reset',
        body: '',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"password":{"code":"validation_required"', '"passwordConfirm":{"code":"validation_required"', '"token":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid data format',
        method: 'POST',
        url: '/api/collections/users/confirm-password-reset',
        body: '{"password',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'expired token and invalid password',
        method: 'POST',
        url: '/api/collections/users/confirm-password-reset',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MTY0MDk5MTY2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.5Tm6_6amQqOlX3urAnXlEdmxwG5qQJfiTg6U0hHR1hk",\n\t\t\t\t"password":"1234567",\n\t\t\t\t"passwordConfirm":"7654321"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"token":{"code":"validation_invalid_token"', '"password":{"code":"validation_length_out_of_range"', '"passwordConfirm":{"code":"validation_values_mismatch"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-password reset token',
        method: 'POST',
        url: '/api/collections/users/confirm-password-reset',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6Il9wYl91c2Vyc19hdXRoXyIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.SetHpu2H-x-q4TIUz-xiQjwi7MNwLCLvSs4O0hUSp0E",\n\t\t\t\t"password":"1234567!",\n\t\t\t\t"passwordConfirm":"1234567!"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"token":{"code":"validation_invalid_token"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non auth collection',
        method: 'POST',
        url: '/api/collections/demo1/confirm-password-reset?expand=rel,missing',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY",\n\t\t\t\t"password":"1234567!",\n\t\t\t\t"passwordConfirm":"1234567!"\n\t\t\t}',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'different auth collection',
        method: 'POST',
        url: '/api/collections/clients/confirm-password-reset?expand=rel,missing',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY",\n\t\t\t\t"password":"1234567!",\n\t\t\t\t"passwordConfirm":"1234567!"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{"token":{"code":"validation_token_collection_mismatch"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid token and data (unverified user)',
        method: 'POST',
        url: '/api/collections/users/confirm-password-reset',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY",\n\t\t\t\t"password":"1234567!",\n\t\t\t\t"passwordConfirm":"1234567!"\n\t\t\t}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordConfirmPasswordResetRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteSuccess': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteSuccess': 2},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (user.verified()) {
					fail('Expected the user to be unverified');
				}
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Object? err = await errOf(() => app.findAuthRecordByToken(
					'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY',
					<String>[tokenTypePasswordReset],
				));
				if (err == null) {
					fail('Expected the password reset token to be invalidated');
				}

				final user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (!user.verified()) {
					fail('Expected the user to be marked as verified');
				}

				if (!await user.validatePassword('1234567!')) {
					fail('Password wasn\'t changed');
				}


				final externalAuths = app.findAllExternalAuthsByRecord(user);

				if (externalAuths.length > 0) {
					fail('Expected all external auths to be cleared, found ${externalAuths.length}');
				}
			},
      ),
      ApiScenario(
        name: 'valid token and data (unverified user with different email from the one in the token)',
        method: 'POST',
        url: '/api/collections/users/confirm-password-reset',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY",\n\t\t\t\t"password":"1234567!",\n\t\t\t\t"passwordConfirm":"1234567!"\n\t\t\t}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordConfirmPasswordResetRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnRecordValidate': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (user.verified()) {
					fail('Expected the user to be unverified');
				}

				final oldTokenKey = user.tokenKey();


				user.setEmail('test_update@example.com');
				await app.save(user);



				user.setTokenKey(oldTokenKey);
				await app.save(user);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Object? err = await errOf(() => app.findAuthRecordByToken(
					'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY',
					<String>[tokenTypePasswordReset],
				));
				if (err == null) {
					fail('Expected the password reset token to be invalidated');
				}

				final user = app.findAuthRecordByEmail('users', 'test_update@example.com');


				if (user.verified()) {
					fail('Expected the user to remain unverified');
				}

				if (!await user.validatePassword('1234567!')) {
					fail('Password wasn\'t changed');
				}


				final externalAuths = app.findAllExternalAuthsByRecord(user);

				if (externalAuths.length != 2) {
					fail('Expected 2 external auths, found ${externalAuths.length}');
				}
			},
      ),
      ApiScenario(
        name: 'valid token and data (verified user)',
        method: 'POST',
        url: '/api/collections/users/confirm-password-reset',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY",\n\t\t\t\t"password":"1234567!",\n\t\t\t\t"passwordConfirm":"1234567!"\n\t\t\t}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordConfirmPasswordResetRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnRecordValidate': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final user = app.findAuthRecordByEmail('users', 'test@example.com');


				final oldTokenKey = user.tokenKey();


				user.setVerified(true);
				await app.save(user);



				user.setTokenKey(oldTokenKey);
				await app.save(user);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Object? err = await errOf(() => app.findAuthRecordByToken(
					'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY',
					<String>[tokenTypePasswordReset],
				));
				if (err == null) {
					fail('Expected the password reset token to be invalidated');
				}

				final user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (!user.verified()) {
					fail('Expected the user to remain verified');
				}

				if (!await user.validatePassword('1234567!')) {
					fail('Password wasn\'t changed');
				}
			},
      ),
      ApiScenario(
        name: 'OnRecordConfirmPasswordResetRequest tx body write check',
        method: 'POST',
        url: '/api/collections/users/confirm-password-reset',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY",\n\t\t\t\t"password":"1234567!",\n\t\t\t\t"passwordConfirm":"1234567!"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordConfirmPasswordResetRequest().bindFunc((RecordConfirmPasswordResetRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnRecordConfirmPasswordResetRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'RateLimit rule - users:confirmPasswordReset',
        method: 'POST',
        url: '/api/collections/users/confirm-password-reset',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY",\n\t\t\t\t"password":"1234567!",\n\t\t\t\t"passwordConfirm":"1234567!"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:confirmPasswordReset'), RateLimitRule(maxRequests: 0, label: 'users:confirmPasswordReset')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:confirmPasswordReset',
        method: 'POST',
        url: '/api/collections/users/confirm-password-reset',
        body: '{\n\t\t\t\t"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InBhc3N3b3JkUmVzZXQiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8iLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20ifQ.xR-xq1oHDy0D8Q4NDOAEyYKGHWd_swzoiSoL8FLFBHY",\n\t\t\t\t"password":"1234567!",\n\t\t\t\t"passwordConfirm":"1234567!"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:confirmPasswordReset')];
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
