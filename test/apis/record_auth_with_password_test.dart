// Ported from: apis/record_auth_with_password_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/mfa_model.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'dart:async';

import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/tools/dbutils/index.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('RecordAuthWithPassword', () {
    FutureOr<void> Function(TestApp, ServeEvent) updateIdentityIndex(String collectionIdOrName, Map<String, String> fieldCollateMap) {
      return (TestApp app, ServeEvent e) async {
        // Go uses the hardcoded "clients" name instead of the collectionIdOrName arg
        final Collection collection = app.findCollectionByNameOrId('clients');

        fieldCollateMap.forEach((String column, String collate) {
          final Index? index = findSingleColumnUniqueIndex(collection.indexes, column);
          if (index == null) {
            fail('Missing unique identityField index for column $column');
          }

          index.columns[0].collate = collate;

          collection.removeIndex(index.indexName);
          collection.indexes = <String>[...collection.indexes, index.build()];
        });

        try {
          await app.save(collection);
        } on Object catch (err) {
          fail('Failed to update identityField index: $err');
        }
      };
    }

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'disabled password auth',
        method: 'POST',
        url: '/api/collections/nologin/auth-with-password',
        body: '{"identity":"test@example.com","password":"1234567890"}',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-auth collection',
        method: 'POST',
        url: '/api/collections/demo1/auth-with-password',
        body: '{"identity":"test@example.com","password":"1234567890"}',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid body format',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{"identity',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'empty body params',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{"identity":"","password":""}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"identity":{', '"password":{'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'OnRecordAuthWithPasswordRequest tx body write check',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identity":"test@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordAuthWithPasswordRequest().bindFunc((RecordAuthWithPasswordRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnRecordAuthWithPasswordRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'valid identity field and invalid password',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identity":"test@example.com",\n\t\t\t\t"password":"invalid"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1},
      ),
      ApiScenario(
        name: 'valid identity field (email) and valid password',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identity":"test@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {

				app.onRecordAuthRequest().bindFunc((RecordAuthRequestEvent e) async {
					final info = e.requestInfo();


					if (info.context != requestInfoContextPasswordAuth) {
						fail('Expected request context $requestInfoContextPasswordAuth, got ${info.context}');
					}

					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>['"email":"test@example.com"', '"token":'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1, 'OnMailerSend': 1, 'OnMailerRecordAuthAlertSend': 1},
      ),
      ApiScenario(
        name: 'valid identity field (username) and valid password',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identity":"clients57772",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        expectedStatus: 200,
        expectedContent: <String>['"email":"test@example.com"', '"username":"clients57772"', '"token":'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1, 'OnMailerSend': 1, 'OnMailerRecordAuthAlertSend': 1},
      ),
      ApiScenario(
        name: 'valid non-email identity field with a value that is a properly formatted email',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identity":"username_as_email@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final record = app.findAuthRecordByEmail('clients', 'test@example.com');


				record.set('username', 'username_as_email@example.com');

				await app.saveNoValidate(record);

			},
        expectedStatus: 200,
        expectedContent: <String>['"email":"test@example.com"', '"username":"username_as_email@example.com"', '"token":'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1, 'OnMailerSend': 1, 'OnMailerRecordAuthAlertSend': 1},
      ),
      ApiScenario(
        name: 'unknown explicit identityField',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identityField": "created",\n\t\t\t\t"identity":"test@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"identityField":{"code":"validation_in_invalid"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid identity field and valid password with mismatched explicit identityField',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identityField": "username",\n\t\t\t\t"identity":"test@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1},
      ),
      ApiScenario(
        name: 'valid identity field and valid password with matched explicit identityField',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identityField": "username",\n\t\t\t\t"identity":"clients57772",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        expectedStatus: 200,
        expectedContent: <String>['"email":"test@example.com"', '"username":"clients57772"', '"token":'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1, 'OnMailerSend': 1, 'OnMailerRecordAuthAlertSend': 1},
      ),
      ApiScenario(
        name: 'valid identity (unverified) and valid password in onlyVerified collection',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identity":"test2@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1},
      ),
      ApiScenario(
        name: 'already authenticated record',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identity":"test@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"gk390qegs4y47wn"', '"email":"test@example.com"', '"token":'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1, 'OnMailerSend': 1, 'OnMailerRecordAuthAlertSend': 1},
      ),
      ApiScenario(
        name: 'with mfa first auth check',
        method: 'POST',
        url: '/api/collections/users/auth-with-password',
        body: '{\n\t\t\t\t"identity":"test@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        expectedStatus: 401,
        expectedContent: <String>['"mfaId":"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

				final mfas = app.findAllMFAsByRecord(user);


				{
final Object? v = mfas.length;
if (v != 1) {
					fail('Expected 1 mfa record to be created, got $v');
				}}
			},
      ),
      ApiScenario(
        name: 'with mfa second auth check',
        method: 'POST',
        url: '/api/collections/users/auth-with-password',
        body: '{\n\t\t\t\t"mfaId": "' + ('a' * (15)) + '",\n\t\t\t\t"identity":"test@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final user = app.findAuthRecordByEmail('users', 'test@example.com');



				final mfa = newMFA(app);
				mfa.id = ('a' * (15));
				mfa.setCollectionRef(user.collection().id);
				mfa.setRecordRef(user.id);
				mfa.setMethod('test');
				await app.save(mfa);
			},
        expectedStatus: 200,
        expectedContent: <String>['"email":"test@example.com"', '"token":'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1, 'OnMailerSend': 0, 'OnMailerRecordAuthAlertSend': 0, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteSuccess': 1},
      ),
      ApiScenario(
        name: 'with enabled mfa but unsatisfied mfa rule (aka. skip the mfa check)',
        method: 'POST',
        url: '/api/collections/users/auth-with-password',
        body: '{\n\t\t\t\t"identity":"test@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final users = app.findCollectionByNameOrId('users');


				users.mfa.enabled = true;
				users.mfa.rule = '1=2';

				await app.save(users);
			},
        expectedStatus: 200,
        expectedContent: <String>['"email":"test@example.com"', '"token":'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1, 'OnMailerSend': 0, 'OnMailerRecordAuthAlertSend': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

				final mfas = app.findAllMFAsByRecord(user);


				{
final Object? v = mfas.length;
if (v != 0) {
					fail('Expected no mfa records to be created, got $v');
				}}
			},
      ),
      ApiScenario(
        name: 'with explicit identityField (case-sensitive)',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identityField": "username",\n\t\t\t\t"identity":"Clients57772",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: updateIdentityIndex('clients', <String, String>{'username': ''}),
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1},
      ),
      ApiScenario(
        name: 'with explicit identityField (case-insensitive)',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identityField": "username",\n\t\t\t\t"identity":"Clients57772",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: updateIdentityIndex('clients', <String, String>{'username': 'nocase'}),
        expectedStatus: 200,
        expectedContent: <String>['"email":"test@example.com"', '"username":"clients57772"', '"token":'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1, 'OnMailerSend': 1, 'OnMailerRecordAuthAlertSend': 1},
      ),
      ApiScenario(
        name: 'without explicit identityField and non-email field (case-insensitive)',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identity":"Clients57772",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: updateIdentityIndex('clients', <String, String>{'username': 'nocase'}),
        expectedStatus: 200,
        expectedContent: <String>['"email":"test@example.com"', '"username":"clients57772"', '"token":'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1, 'OnMailerSend': 1, 'OnMailerRecordAuthAlertSend': 1},
      ),
      ApiScenario(
        name: 'without explicit identityField and email field (case-insensitive)',
        method: 'POST',
        url: '/api/collections/clients/auth-with-password',
        body: '{\n\t\t\t\t"identity":"tESt@example.com",\n\t\t\t\t"password":"1234567890"\n\t\t\t}',
        beforeTestFunc: updateIdentityIndex('clients', <String, String>{'email': 'nocase'}),
        expectedStatus: 200,
        expectedContent: <String>['"email":"test@example.com"', '"username":"clients57772"', '"token":'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithPasswordRequest': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordValidate': 1, 'OnMailerSend': 1, 'OnMailerRecordAuthAlertSend': 1},
      ),
      ApiScenario(
        name: 'RateLimit rule - users:authWithPassword',
        method: 'POST',
        url: '/api/collections/users/auth-with-password',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:authWithPassword'), RateLimitRule(maxRequests: 100, label: 'users:auth'), RateLimitRule(maxRequests: 0, label: 'users:authWithPassword')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:authWithPassword',
        method: 'POST',
        url: '/api/collections/users/auth-with-password',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:auth'), RateLimitRule(maxRequests: 0, label: '*:authWithPassword')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - users:auth',
        method: 'POST',
        url: '/api/collections/users/auth-with-password',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:authWithPassword'), RateLimitRule(maxRequests: 0, label: 'users:auth')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:auth',
        method: 'POST',
        url: '/api/collections/users/auth-with-password',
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
}
