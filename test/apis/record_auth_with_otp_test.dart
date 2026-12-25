// Ported from: apis/record_auth_with_otp_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/tools/types/datetime.dart';
import 'package:pocketdox/src/native/shared.dart' show SharedStore;
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('RecordAuthWithOTP', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'not an auth collection',
        method: 'POST',
        url: '/api/collections/demo1/auth-with-otp',
        body: '{"otpId":"test","password":"123456"}',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'auth collection with disabled otp',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{"otpId":"test","password":"123456"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');


				usersCol.otp.enabled = false;

				await app.save(usersCol);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid body',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{"email',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'empty body',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"otpId":{"code":"validation_required"', '"password":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid request data',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{\n\t\t\t\t"otpId":"${'a' * (256)}",\n\t\t\t\t"password":"${'a' * (72)}"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"otpId":{"code":"validation_length_out_of_range"', '"password":{"code":"validation_length_out_of_range"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'missing otp',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{\n\t\t\t\t"otpId":"missing",\n\t\t\t\t"password":"123456"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

				final OTP otp = newOTP(app);
				otp.id = ('a' * (15));
				otp.setCollectionRef(user.collection().id);
				otp.setRecordRef(user.id);
				otp.record.setPassword('123456');
				await app.save(otp);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'otp for different collection',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{\n\t\t\t\t"otpId":"${'a' * (15)}",\n\t\t\t\t"password":"123456"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record client = app.findAuthRecordByEmail('clients', 'test@example.com');

				final OTP otp = newOTP(app);
				otp.id = ('a' * (15));
				otp.setCollectionRef(client.collection().id);
				otp.setRecordRef(client.id);
				otp.record.setPassword('123456');
				await app.save(otp);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'otp with wrong password',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{\n\t\t\t\t"otpId":"${'a' * (15)}",\n\t\t\t\t"password":"123456"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

				final OTP otp = newOTP(app);
				otp.id = ('a' * (15));
				otp.setCollectionRef(user.collection().id);
				otp.setRecordRef(user.id);
				otp.record.setPassword('1234567890');
				await app.save(otp);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'expired otp with valid password',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{\n\t\t\t\t"otpId":"${'a' * (15)}",\n\t\t\t\t"password":"123456"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

				final OTP otp = newOTP(app);
				otp.id = ('a' * (15));
				otp.setCollectionRef(user.collection().id);
				otp.setRecordRef(user.id);
				otp.record.setPassword('123456');
				final DateTimeValue expiredDate = nowDateTime().addDate(-3, 0, 0);
				otp.record.setRaw('created', expiredDate);
				otp.record.setRaw('updated', expiredDate);
				await app.save(otp);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid otp with valid password (enabled MFA)',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{\n\t\t\t\t"otpId":"${'a' * (15)}",\n\t\t\t\t"password":"123456"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

				final OTP otp = newOTP(app);
				otp.id = ('a' * (15));
				otp.setCollectionRef(user.collection().id);
				otp.setRecordRef(user.id);
				otp.record.setPassword('123456');
				await app.save(otp);
			},
        expectedStatus: 401,
        expectedContent: <String>['"mfaId":"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOTPRequest': 1, 'OnRecordAuthRequest': 1, 'OnModelValidate': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1, 'OnRecordValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteSuccess': 1},
      ),
      ApiScenario(
        name: 'valid otp with valid password and empty sentTo (disabled MFA)',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{\n\t\t\t\t"otpId":"${'a' * (15)}",\n\t\t\t\t"password":"123456"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');



				user.setVerified(false);
				await app.save(user);


				user.collection().mfa.enabled = false;
				await app.save(user.collection());

				final OTP otp = newOTP(app);
				otp.id = ('a' * (15));
				otp.setCollectionRef(user.collection().id);
				otp.setRecordRef(user.id);
				otp.record.setPassword('123456');
				await app.save(otp);


				app.onRecordAuthRequest().bindFunc((RecordAuthRequestEvent e) async {
					final RequestInfo info = e.requestInfo();


					if (info.context != requestInfoContextOTP) {
						fail('Expected request context $requestInfoContextOTP, got ${info.context}');
					}

					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>['"token":"', '"record":{', '"email":"test@example.com"'],
        notExpectedContent: <String>['"meta":', '"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOTPRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelValidate': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1, 'OnRecordValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteSuccess': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (user.verified()) {
					fail('Expected the user to remain unverified because sentTo != email');
				}


				final List<ExternalAuth> externalAuths = app.findAllExternalAuthsByRecord(user);

				if (externalAuths.length != 2) {
					fail('Expected 2 external auths, found ${externalAuths.length}');
				}
			},
      ),
      ApiScenario(
        name: 'valid otp with valid password and nonempty sentTo=email (disabled MFA)',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{\n\t\t\t\t"otpId":"${'a' * (15)}",\n\t\t\t\t"password":"123456"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');



				user.setVerified(false);
				await app.save(user);


				user.collection().mfa.enabled = false;
				await app.save(user.collection());

				final OTP otp = newOTP(app);
				otp.id = ('a' * (15));
				otp.setCollectionRef(user.collection().id);
				otp.setRecordRef(user.id);
				otp.record.setPassword('123456');
				otp.setSentTo(user.email());
				await app.save(otp);


				final List<ExternalAuth> externalAuths = app.findAllExternalAuthsByRecord(user);

				if (externalAuths.isEmpty) {
					fail('Expected at least one external auth');
				}
			},
        expectedStatus: 200,
        expectedContent: <String>['"token":"', '"record":{', '"email":"test@example.com"'],
        notExpectedContent: <String>['"meta":', '"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOTPRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelValidate': 2, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelDelete': 3, 'OnModelDeleteExecute': 3, 'OnModelAfterDeleteSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordValidate': 2, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordDelete': 3, 'OnRecordDeleteExecute': 3, 'OnRecordAfterDeleteSuccess': 3, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (!user.verified()) {
					fail('Expected the user to be marked as verified');
				}


				final List<OTP> otps = app.findAllOTPsByRecord(user);

				if (otps.isNotEmpty) {
					fail('Expected all OTPs to be cleared, found ${otps.length}');
				}


				final List<ExternalAuth> externalAuths = app.findAllExternalAuthsByRecord(user);

				if (externalAuths.isNotEmpty) {
					fail('Expected all external auths to be cleared, found ${externalAuths.length}');
				}
			},
      ),
      ApiScenario(
        name: 'OnRecordAuthWithOTPRequest tx body write check',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{\n\t\t\t\t"otpId":"${'a' * (15)}",\n\t\t\t\t"password":"123456"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');



				user.collection().mfa.enabled = false;
				await app.save(user.collection());

				final OTP otp = newOTP(app);
				otp.id = ('a' * (15));
				otp.setCollectionRef(user.collection().id);
				otp.setRecordRef(user.id);
				otp.record.setPassword('123456');
				await app.save(otp);

				app.onRecordAuthWithOTPRequest().bindFunc((RecordAuthWithOTPRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnRecordAuthWithOTPRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'RateLimit rule - users:authWithOTP',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:authWithOTP'), RateLimitRule(maxRequests: 100, label: 'users:auth'), RateLimitRule(maxRequests: 0, label: 'users:authWithOTP')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:authWithOTP',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:auth'), RateLimitRule(maxRequests: 0, label: '*:authWithOTP')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - users:auth',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:authWithOTP'), RateLimitRule(maxRequests: 0, label: 'users:auth')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:auth',
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:auth')];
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

  group('RecordAuthWithOTPManualRateLimiterCheck', () {
    // Go copies the app Store between the scenarios; the counters of this port are in the sharedStore
    // (keyed by the data dir of the app), so its raw entries are copied instead.
    Map<String, String> storeCache = <String, String>{};
    // (a counter has the version of the settings in its key, which is another one when an app gets the slot of an old one)
    int version = 0;

    final String otpAId = 'a' * 15;
    final String otpBId = 'b' * 15;

    final List<({String otpId, String password, int expectedStatus})> scenarios =
        <({String otpId, String password, int expectedStatus})>[
      (otpId: otpAId, password: '12345', expectedStatus: 400),
      (otpId: otpAId, password: '12345', expectedStatus: 400),
      (otpId: otpBId, password: '12345', expectedStatus: 400),
      (otpId: otpBId, password: '12345', expectedStatus: 400),
      (otpId: otpBId, password: '12345', expectedStatus: 400),
      (otpId: otpAId, password: '12345', expectedStatus: 429),
      (otpId: otpAId, password: '123456', expectedStatus: 429), // reject even if it is correct
      (otpId: otpAId, password: '123456', expectedStatus: 429),
      (otpId: otpBId, password: '123456', expectedStatus: 429),
    ];

    for (final ({String otpId, String password, int expectedStatus}) s in scenarios) {
      ApiScenario(
        method: 'POST',
        url: '/api/collections/users/auth-with-otp',
        body: '{"otpId":"${s.otpId}","password":"${s.password}"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
          storeCache.forEach(
            (String k, String v) =>
                app.sharedStore().setRaw(k.replaceFirst('$version:180:', '${app.settingsVersion.current}:180:'), v),
          );

          final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

          user.collection().mfa.enabled = false;
          await app.save(user.collection());

          for (final String id in <String>[otpAId, otpBId]) {
            final OTP otp = newOTP(app);
            otp.id = id;
            otp.setCollectionRef(user.collection().id);
            otp.setRecordRef(user.id);
            otp.record.setPassword('123456');
            await app.save(otp);
          }
        },
        expectedStatus: s.expectedStatus,
        expectedContent: <String>['"'], // it doesn't matter anything non-empty
        afterTestFunc: (TestApp app, TestResponse res) async {
          final SharedStore store = app.sharedStore();
          version = app.settingsVersion.current;
          storeCache = <String, String>{
            for (final String k in store.keys()) k: store.getRaw(k) ?? '',
          };
        },
      ).test();
    }
  });
}

