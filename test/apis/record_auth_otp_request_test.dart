// Ported from: apis/record_auth_otp_request_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/otp_model.dart';
import 'package:pocketdox/src/core/record_model_auth.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/tools/types/datetime.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('RecordRequestOTP', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'not an auth collection',
        method: 'POST',
        url: '/api/collections/demo1/request-otp',
        body: '{"email":"test@example.com"}',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'auth collection with disabled otp',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '{"email":"test@example.com"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final usersCol = app.findCollectionByNameOrId('users');


				usersCol.otp.enabled = false;

				await app.save(usersCol);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'empty body',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '',
        expectedStatus: 400,
        expectedContent: <String>['"data":{"email":{"code":"validation_required","message":"Cannot be blank."}}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid body',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '{"email',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid request data',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '{"email":"invalid"}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"email":{"code":"validation_is_email'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'missing auth record',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '{"email":"missing@example.com"}',
        delay: const Duration(milliseconds: 100),
        expectedStatus: 200,
        expectedContent: <String>['"otpId":"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordRequestOTPRequest': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 0) {
					fail('Expected zero emails, got ${app.testMailer.totalSend()}');
				}
			},
      ),
      ApiScenario(
        name: 'existing auth record (with < 9 non-expired)',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '{"email":"test@example.com"}',
        delay: const Duration(milliseconds: 100),
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final user = app.findAuthRecordByEmail('users', 'test@example.com');



				for (int i = 0; i < 10; i++) {
					final otp = newOTP(app);
					otp.id = 'otp_' + i.toString();
					otp.setCollectionRef(user.collection().id);
					otp.setRecordRef(user.id);
					otp.record.setPassword('123456');
					if (i >= 8) {
						final expiredDate = nowDateTime().addDate(-3, 0, 0);
						otp.record.setRaw('created', expiredDate);
						otp.record.setRaw('updated', expiredDate);
					}
					await app.saveNoValidate(otp);
				}
			},
        expectedStatus: 200,
        expectedContent: <String>['"otpId":"'],
        notExpectedContent: <String>['"otpId":"otp_'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordRequestOTPRequest': 1, 'OnMailerSend': 1, 'OnMailerRecordOTPSend': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 2, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 2, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 1) {
					fail('Expected 1 email, got ${app.testMailer.totalSend()}');
				}


				Object? err;
				List<Record> otps = <Record>[];
				try {
					otps = app.findRecordsByFilter(collectionNameOTPs, 'sentTo=\'test@example.com\'', '', 0, 0);
				} on Object catch (e) {
					err = e;
				}
				if (err != null || otps.length != 1) {
					fail('Expected to find 1 OTP with sentTo ${'test@example.com'}, found ${otps.length}');
				}
			},
      ),
      ApiScenario(
        name: 'existing auth record with intercepted email (with < 9 non-expired)',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '{"email":"test@example.com"}',
        delay: const Duration(milliseconds: 100),
        beforeTestFunc: (TestApp app, ServeEvent e) async {

				app.onMailerRecordOTPSend(<String>['users']).bindFunc((MailerRecordEvent e) async {
					return;
				});
			},
        expectedStatus: 200,
        expectedContent: <String>['"otpId":"'],
        notExpectedContent: <String>['"otpId":"otp_'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordRequestOTPRequest': 1, 'OnMailerRecordOTPSend': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 0) {
					fail('Expected 0 emails, got ${app.testMailer.totalSend()}');
				}


								Object? err;
				List<Record> otps = <Record>[];
				try {
					otps = app.findRecordsByFilter(collectionNameOTPs, 'sentTo=\'test@example.com\'', '', 0, 0);
				} on Object catch (e) {
					err = e;
				}
				if (err != null || otps.length != 0) {
					fail('Expected to find 0 OTPs with sentTo ${'test@example.com'}, found ${otps.length}');
				}
			},
      ),
      ApiScenario(
        name: 'existing auth record (with > 9 non-expired)',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '{"email":"test@example.com"}',
        delay: const Duration(milliseconds: 100),
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final user = app.findAuthRecordByEmail('users', 'test@example.com');



				for (int i = 0; i < 10; i++) {
					final otp = newOTP(app);
					otp.id = 'otp_' + i.toString();
					otp.setCollectionRef(user.collection().id);
					otp.setRecordRef(user.id);
					otp.record.setPassword('123456');
					await app.saveNoValidate(otp);
				}
			},
        expectedStatus: 200,
        expectedContent: <String>['"otpId":"otp_9"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordRequestOTPRequest': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.testMailer.totalSend() != 0) {
					fail('Expected 0 sent emails, got ${app.testMailer.totalSend()}');
				}
			},
      ),
      ApiScenario(
        name: 'OnRecordRequestOTPRequest tx body write check',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '{"email":"test@example.com"}',
        delay: const Duration(milliseconds: 100),
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordRequestOTPRequest().bindFunc((RecordCreateOTPRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnRecordRequestOTPRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'RateLimit rule - users:requestOTP',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '{"email":"test@example.com"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:requestOTP'), RateLimitRule(maxRequests: 0, label: 'users:requestOTP')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:requestOTP',
        method: 'POST',
        url: '/api/collections/users/request-otp',
        body: '{"email":"test@example.com"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:requestOTP')];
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
