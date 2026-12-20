// Ported from: apis/settings_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'dart:convert';

import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('SettingsList', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'GET',
        url: '/api/settings',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'GET',
        url: '/api/settings',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser',
        method: 'GET',
        url: '/api/settings',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"meta":{', '"logs":{', '"smtp":{', '"s3":{', '"backups":{', '"batch":{'],
        expectedEvents: <String, int>{'*': 0, 'OnSettingsListRequest': 1},
      ),
      ApiScenario(
        name: 'OnSettingsListRequest tx body write check',
        method: 'GET',
        url: '/api/settings',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onSettingsListRequest().bindFunc((SettingsListRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnSettingsListRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('SettingsSet', () {
    final validData = '{\n\t\t"meta":{"appName":"update_test"},\n\t\t"smtp":{"password": "new_smtp_password"},\n\t\t"s3":{"secret": "new_s3_secret"},\n\t\t"backups":{"s3":{"secret":"new_backups_s3_secret"}}\n\t}';

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'PATCH',
        url: '/api/settings',
        body: validData,
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'PATCH',
        url: '/api/settings',
        body: validData,
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser submitting empty data',
        method: 'PATCH',
        url: '/api/settings',
        body: '',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"meta":{', '"logs":{', '"smtp":{', '"s3":{', '"backups":{', '"batch":{'],
        expectedEvents: <String, int>{'*': 0, 'OnSettingsUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnSettingsReload': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser submitting invalid data',
        method: 'PATCH',
        url: '/api/settings',
        body: '{"meta":{"appName":""}}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"meta":{"appName":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0, 'OnModelUpdate': 1, 'OnModelAfterUpdateError': 1, 'OnModelValidate': 1, 'OnSettingsUpdateRequest': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser submitting valid data',
        method: 'PATCH',
        url: '/api/settings',
        body: validData,
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final settings = app.settings();


				final Map<String, (String, String)> secrets = <String, (String, String)>{
					'smtp.password': (settings.smtp.password, 'new_smtp_password'),
					's3.secret': (settings.s3.secret, 'new_s3_secret'),
					'backups.s3.secret': (settings.backups.s3.secret, 'new_backups_s3_secret'),
				};

				secrets.forEach((String name, (String, String) secret) {
					if (secret.$1 != secret.$2) {
						fail('[$name] expected secret ${secret.$2}, got ${secret.$1}');
					}
				});
			},
        expectedStatus: 200,
        expectedContent: <String>['"meta":{', '"logs":{', '"smtp":{', '"s3":{', '"backups":{', '"batch":{', '"appName":"update_test"'],
        notExpectedContent: <String>['secret', 'password'],
        expectedEvents: <String, int>{'*': 0, 'OnSettingsUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnSettingsReload': 1},
      ),
      ApiScenario(
        name: 'OnSettingsUpdateRequest tx body write check',
        method: 'PATCH',
        url: '/api/settings',
        body: validData,
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onSettingsUpdateRequest().bindFunc((SettingsUpdateRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnSettingsUpdateRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('SettingsTestS3', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/settings/test/s3',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'POST',
        url: '/api/settings/test/s3',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (missing body + no s3)',
        method: 'POST',
        url: '/api/settings/test/s3',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"filesystem":{'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (invalid filesystem)',
        method: 'POST',
        url: '/api/settings/test/s3',
        body: '{"filesystem":"invalid"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"filesystem":{'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (valid filesystem and no s3)',
        method: 'POST',
        url: '/api/settings/test/s3',
        body: '{"filesystem":"storage"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('SettingsTestEmail', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/settings/test/email',
        body: '{\n\t\t\t\t"template": "verification",\n\t\t\t\t"email": "test@example.com"\n\t\t\t}',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'POST',
        url: '/api/settings/test/email',
        body: '{\n\t\t\t\t"template": "verification",\n\t\t\t\t"email": "test@example.com"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (invalid body)',
        method: 'POST',
        url: '/api/settings/test/email',
        body: '{',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (empty json)',
        method: 'POST',
        url: '/api/settings/test/email',
        body: '{}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"email":{"code":"validation_required"', '"template":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (verifiation template)',
        method: 'POST',
        url: '/api/settings/test/email',
        body: '{\n\t\t\t\t"template": "verification",\n\t\t\t\t"email": "test@example.com"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 1) {
					fail('[verification] Expected 1 sent email, got ${app.testMailer.totalSend()}');
				}

				if (app.testMailer.lastMessage().to.length != 1) {
					fail('[verification] Expected 1 recipient, got ${app.testMailer.lastMessage().to}');
				}

				if (app.testMailer.lastMessage().to[0].address != 'test@example.com') {
					fail('[verification] Expected the email to be sent to ${'test@example.com'}, got ${app.testMailer.lastMessage().to[0].address}');
				}

				if (!app.testMailer.lastMessage().html.contains('Verify')) {
					fail('[verification] Expected to sent a verification email, got \n${app.testMailer.lastMessage().subject}\n${app.testMailer.lastMessage().html}');
				}
			},
        expectedStatus: 204,
        expectedContent: <String>[],
        expectedEvents: <String, int>{'*': 0, 'OnMailerSend': 1, 'OnMailerRecordVerificationSend': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser (password reset template)',
        method: 'POST',
        url: '/api/settings/test/email',
        body: '{\n\t\t\t\t"template": "password-reset",\n\t\t\t\t"email": "test@example.com"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 1) {
					fail('[password-reset] Expected 1 sent email, got ${app.testMailer.totalSend()}');
				}

				if (app.testMailer.lastMessage().to.length != 1) {
					fail('[password-reset] Expected 1 recipient, got ${app.testMailer.lastMessage().to}');
				}

				if (app.testMailer.lastMessage().to[0].address != 'test@example.com') {
					fail('[password-reset] Expected the email to be sent to ${'test@example.com'}, got ${app.testMailer.lastMessage().to[0].address}');
				}

				if (!app.testMailer.lastMessage().html.contains('Reset password')) {
					fail('[password-reset] Expected to sent a password-reset email, got \n${app.testMailer.lastMessage().subject}\n${app.testMailer.lastMessage().html}');
				}
			},
        expectedStatus: 204,
        expectedContent: <String>[],
        expectedEvents: <String, int>{'*': 0, 'OnMailerSend': 1, 'OnMailerRecordPasswordResetSend': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser (email change)',
        method: 'POST',
        url: '/api/settings/test/email',
        body: '{\n\t\t\t\t"template": "email-change",\n\t\t\t\t"email": "test@example.com"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 1) {
					fail('[email-change] Expected 1 sent email, got ${app.testMailer.totalSend()}');
				}

				if (app.testMailer.lastMessage().to.length != 1) {
					fail('[email-change] Expected 1 recipient, got ${app.testMailer.lastMessage().to}');
				}

				if (app.testMailer.lastMessage().to[0].address != 'test@example.com') {
					fail('[email-change] Expected the email to be sent to ${'test@example.com'}, got ${app.testMailer.lastMessage().to[0].address}');
				}

				if (!app.testMailer.lastMessage().html.contains('Confirm new email')) {
					fail('[email-change] Expected to sent a confirm new email email, got \n${app.testMailer.lastMessage().subject}\n${app.testMailer.lastMessage().html}');
				}
			},
        expectedStatus: 204,
        expectedContent: <String>[],
        expectedEvents: <String, int>{'*': 0, 'OnMailerSend': 1, 'OnMailerRecordEmailChangeSend': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser (otp)',
        method: 'POST',
        url: '/api/settings/test/email',
        body: '{\n\t\t\t\t"template": "otp",\n\t\t\t\t"email": "test@example.com"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 1) {
					fail('[otp] Expected 1 sent email, got ${app.testMailer.totalSend()}');
				}

				if (app.testMailer.lastMessage().to.length != 1) {
					fail('[otp] Expected 1 recipient, got ${app.testMailer.lastMessage().to}');
				}

				if (app.testMailer.lastMessage().to[0].address != 'test@example.com') {
					fail('[otp] Expected the email to be sent to ${'test@example.com'}, got ${app.testMailer.lastMessage().to[0].address}');
				}

				if (!app.testMailer.lastMessage().html.contains('one-time password')) {
					fail('[otp] Expected to sent OTP email, got \n${app.testMailer.lastMessage().subject}\n${app.testMailer.lastMessage().html}');
				}
			},
        expectedStatus: 204,
        expectedContent: <String>[],
        expectedEvents: <String, int>{'*': 0, 'OnMailerSend': 1, 'OnMailerRecordOTPSend': 1},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('GenerateAppleClientSecret', () {
    // Go generates a P-256 key at runtime; a generated PKCS8 P-256 key is used here.
    const String privatePem = '''-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgup/XOo2TA3i1IAIZ
fIiashfYEosS+LKSazStfDpSPnOhRANCAAQzBA0daDKrs/EUPQOHBZ8Uy0xH+qqM
iKNA/HAsF4b8zrNS2mKfd6ePAKBtj2A89n4THq/GeVmd/QdWni2GaI/U
-----END PRIVATE KEY-----
''';

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/settings/apple/generate-client-secret',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'POST',
        url: '/api/settings/apple/generate-client-secret',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (invalid body)',
        method: 'POST',
        url: '/api/settings/apple/generate-client-secret',
        body: '{',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (empty json)',
        method: 'POST',
        url: '/api/settings/apple/generate-client-secret',
        body: '{}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"clientId":{"code":"validation_required"', '"teamId":{"code":"validation_required"', '"keyId":{"code":"validation_required"', '"privateKey":{"code":"validation_required"', '"duration":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (invalid data)',
        method: 'POST',
        url: '/api/settings/apple/generate-client-secret',
        body: '{\n\t\t\t\t"clientId": "",\n\t\t\t\t"teamId": "123456789",\n\t\t\t\t"keyId": "123456789",\n\t\t\t\t"privateKey": "invalid",\n\t\t\t\t"duration": -1\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"clientId":{"code":"validation_required"', '"teamId":{"code":"validation_length_invalid"', '"keyId":{"code":"validation_length_invalid"', '"privateKey":{"code":"validation_match_invalid"', '"duration":{"code":"validation_min_greater_equal_than_required"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (valid data)',
        method: 'POST',
        url: '/api/settings/apple/generate-client-secret',
        body: '{\n\t\t\t\t"clientId": "123",\n\t\t\t\t"teamId": "1234567890",\n\t\t\t\t"keyId": "1234567891",\n\t\t\t\t"privateKey": ${jsonEncode(privatePem)},\n\t\t\t\t"duration": 1\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"secret":"'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
