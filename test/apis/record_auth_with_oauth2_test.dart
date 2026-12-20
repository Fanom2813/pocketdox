// Ported from: apis/record_auth_with_oauth2_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/auth/auth.dart';
import 'package:pocketdox/src/tools/auth/base_provider.dart';
import 'package:pocketdox/src/tools/errors.dart';
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/src/tools/dbutils/index.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

// oauth2MockProvider is a test double of a OAuth2 provider (defined in the Go test file too).
class OAuth2MockProvider extends BaseProvider implements Provider {
  OAuth2MockProvider({this.authUser, this.token});

  AuthUser? authUser;
  Token? token;

  @override
  Future<Token> fetchToken(String code, [List<AuthCodeOption> opts = const <AuthCodeOption>[]]) async {
    if (token == null) {
      throw const MessageException('failed to fetch OAuth2 token');
    }
    return token!;
  }

  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    if (authUser == null) {
      throw const MessageException('failed to fetch OAuth2 user');
    }
    return authUser!;
  }
}

void main() {
  group('RecordAuthWithOAuth2', () {
    // start a test server (serves a tiny 1x1 png)
    late HttpServer localServer;
    late String localServerUrl;
    setUpAll(() async {
      localServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      localServerUrl = 'http://127.0.0.1:${localServer.port}';
      final Uint8List png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=');
      localServer.listen((HttpRequest req) {
        req.response.headers.contentType = ContentType('image', 'png');
        req.response.add(png);
        req.response.close();
      });
    });
    tearDownAll(() => localServer.close(force: true));

    final String externalImageURL = 'https://pocketbase.io/images/logo.svg';

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'disabled OAuth2 auth',
        method: 'POST',
        url: '/api/collections/nologin/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider":     "test",\n\t\t\t\t"code":         "123",\n\t\t\t\t"codeVerifier": "456",\n\t\t\t\t"redirectURL":  "https://example.com"\n\t\t\t}',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid body',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{"provider"',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'trigger form validations (missing provider)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "missing"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"provider":', '"code":'],
        notExpectedContent: <String>['"codeVerifier":', '"redirectURL":'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'trigger form validations (existing but disabled provider)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "apple"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"provider":', '"code":'],
        notExpectedContent: <String>['"codeVerifier":', '"redirectURL":'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'existing linked OAuth2 (unverified user)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com",\n\t\t\t\t"createData": {\n\t\t\t\t\t"name": "test_new"\n\t\t\t\t}\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6Im9hcDY0MGNvdDR5cnUycyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.GfJo6EHIobgas_AXt-M-tj5IoQendPnrkMSe9ExuSEY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (user.verified()) {
					fail('Expected user ${user.email()} to be unverified');
				}


				if (!await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be valid');
				}


				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id'), token: Token(accessToken: 'abc'));

				user.collection().mfa.enabled = false;
				user.collection().oauth2.enabled = true;
				user.collection().oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(user.collection());


				final ExternalAuth ea = newExternalAuth(app);
				ea.setCollectionRef(user.collection().id);
				ea.setRecordRef(user.id);
				ea.setProvider('test');
				ea.setProviderId('test_id');
				await app.save(ea);



				bool hasAtLeastOneOtherEA = false;
				final List<ExternalAuth> externalAuths = app.findAllExternalAuthsByRecord(user);
				for (final ExternalAuth rel in externalAuths) {
					if (rel.id != ea.id) {
						hasAtLeastOneOtherEA = true;
						break;
					}
				}
				if (!hasAtLeastOneOtherEA) {
					fail('Expected at least one non-test external auth linked');
				}


				app.onRecordAuthRequest().bindFunc((RecordAuthRequestEvent e) async {
					final RequestInfo info = e.requestInfo();


					if (info.context != requestInfoContextOAuth2) {
						fail('Expected request context $requestInfoContextOAuth2, got ${info.context}');
					}

					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>['"record":{', '"token":"', '"meta":{', '"email":"test@example.com"', '"id":"4q1xlclmfloku33"', '"id":"test_id"', '"verified":false'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 2, 'OnModelCreateExecute': 2, 'OnModelAfterCreateSuccess': 2, 'OnRecordCreate': 2, 'OnRecordCreateExecute': 2, 'OnRecordAfterCreateSuccess': 2, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelDelete': 3, 'OnModelDeleteExecute': 3, 'OnModelAfterDeleteSuccess': 3, 'OnRecordDelete': 3, 'OnRecordDeleteExecute': 3, 'OnRecordAfterDeleteSuccess': 3, 'OnModelValidate': 3, 'OnRecordValidate': 3},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				{
final Object name = user.getString('name');
if (name != 'test1') {
					fail('Expected name to not change, got $name');
				}}

				if (await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be changed');
				}

				final List<AuthOrigin> devices = app.findAllAuthOriginsByRecord(user);
				if (devices.length != 1) {
					fail('Expected only 1 auth origin to be created, got ${devices.length}');
				}


				final List<ExternalAuth> externalAuths = app.findAllExternalAuthsByRecord(user);
				if (externalAuths.length != 1) {
					fail('Expected only 1 external auth to remain, got ${externalAuths.length}');
				}
				{
final Object provider = externalAuths[0].provider();
if (provider != 'test') {
					fail('Expected ${'test'} external auth, got $provider');
				}}
				{
final Object providerId = externalAuths[0].providerId();
if (providerId != 'test_id') {
					fail('Expected ${'test_id'} providerId, got $providerId');
				}}
				{
final Object recordRef = externalAuths[0].recordRef();
if (recordRef != user.id) {
					fail('Expected ${user.id} recordRef, got $recordRef');
				}}
				{
final Object collectionRef = externalAuths[0].collectionRef();
if (collectionRef != user.collection().id) {
					fail('Expected ${user.collection().id} collectionRef, got $collectionRef');
				}}
			},
      ),
      ApiScenario(
        name: 'existing linked OAuth2 (verified user)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test2@example.com');


				if (!user.verified()) {
					fail('Expected user ${user.email()} to be verified');
				}


				if (!await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be valid');
				}


				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id'), token: Token(accessToken: 'abc'));

				user.collection().mfa.enabled = false;
				user.collection().oauth2.enabled = true;
				user.collection().oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(user.collection());


				final ExternalAuth ea = newExternalAuth(app);
				ea.setCollectionRef(user.collection().id);
				ea.setRecordRef(user.id);
				ea.setProvider('test');
				ea.setProviderId('test_id');
				await app.save(ea);
			},
        expectedStatus: 200,
        expectedContent: <String>['"record":{', '"token":"', '"meta":{', '"isNew":false', '"email":"test2@example.com"', '"id":"oap640cot4yru2s"', '"id":"test_id"', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test2@example.com');


				if (!await user.validatePassword('1234567890')) {
					fail('Expected old password ${'1234567890'} to remain valid');
				}

				final List<AuthOrigin> devices = app.findAllAuthOriginsByRecord(user);
				if (devices.length != 1) {
					fail('Expected only 1 auth origin to be created, got ${devices.length}');
				}
			},
      ),
      ApiScenario(
        name: 'link by email (unverified user)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (user.verified()) {
					fail('Expected user ${user.email()} to be unverified');
				}


				if (!await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be valid');
				}



				bool hasAtLeastOneOtherEA = false;
				final List<ExternalAuth> externalAuths = app.findAllExternalAuthsByRecord(user);
				for (final ExternalAuth rel in externalAuths) {
					if (rel.provider() != 'test') {
						hasAtLeastOneOtherEA = true;
						break;
					}
				}
				if (!hasAtLeastOneOtherEA) {
					fail('Expected at least one non-test external auth linked');
				}


				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id', email: 'test@example.com'), token: Token(accessToken: 'abc'));

				user.collection().mfa.enabled = false;
				user.collection().oauth2.enabled = true;
				user.collection().oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(user.collection());
			},
        expectedStatus: 200,
        expectedContent: <String>['"record":{', '"token":"', '"meta":{', '"isNew":false', '"email":"test@example.com"', '"id":"4q1xlclmfloku33"', '"id":"test_id"', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 2, 'OnModelCreateExecute': 2, 'OnModelAfterCreateSuccess': 2, 'OnRecordCreate': 2, 'OnRecordCreateExecute': 2, 'OnRecordAfterCreateSuccess': 2, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteSuccess': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteSuccess': 2, 'OnModelValidate': 3, 'OnRecordValidate': 3},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be changed');
				}

				final List<AuthOrigin> devices = app.findAllAuthOriginsByRecord(user);
				if (devices.length != 1) {
					fail('Expected only 1 auth origin to be created, got ${devices.length}');
				}


				final List<ExternalAuth> externalAuths = app.findAllExternalAuthsByRecord(user);
				if (externalAuths.length != 1) {
					fail('Expected only 1 external auth to remain, got ${externalAuths.length}');
				}
				{
final Object provider = externalAuths[0].provider();
if (provider != 'test') {
					fail('Expected ${'test'} external auth, got $provider');
				}}
				{
final Object providerId = externalAuths[0].providerId();
if (providerId != 'test_id') {
					fail('Expected ${'test_id'} providerId, got $providerId');
				}}
				{
final Object recordRef = externalAuths[0].recordRef();
if (recordRef != user.id) {
					fail('Expected ${user.id} recordRef, got $recordRef');
				}}
				{
final Object collectionRef = externalAuths[0].collectionRef();
if (collectionRef != user.collection().id) {
					fail('Expected ${user.collection().id} collectionRef, got $collectionRef');
				}}
			},
      ),
      ApiScenario(
        name: 'link by email (verified user)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test3@example.com');


				if (!user.verified()) {
					fail('Expected user ${user.email()} to be verified');
				}


				if (!await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be valid');
				}


				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id', email: 'test3@example.com'), token: Token(accessToken: 'abc'));

				bool hasAtLeastOneOtherEA = false;
				final List<ExternalAuth> externalAuths = app.findAllExternalAuthsByRecord(user);
				for (final ExternalAuth rel in externalAuths) {
					if (rel.provider() != 'test') {
						hasAtLeastOneOtherEA = true;
						break;
					}
				}
				if (!hasAtLeastOneOtherEA) {
					fail('Expected at least one non-test external auth linked');
				}


				user.collection().mfa.enabled = false;
				user.collection().oauth2.enabled = true;
				user.collection().oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(user.collection());
			},
        expectedStatus: 200,
        expectedContent: <String>['"record":{', '"token":"', '"meta":{', '"isNew":false', '"email":"test3@example.com"', '"id":"bgs820n361vj1qd"', '"id":"test_id"', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 2, 'OnModelCreateExecute': 2, 'OnModelAfterCreateSuccess': 2, 'OnRecordCreate': 2, 'OnRecordCreateExecute': 2, 'OnRecordAfterCreateSuccess': 2, 'OnModelValidate': 2, 'OnRecordValidate': 2},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test3@example.com');


				if (!await user.validatePassword('1234567890')) {
					fail('Expected old password ${'1234567890'} to remain valid');
				}

				final List<AuthOrigin> devices = app.findAllAuthOriginsByRecord(user);
				if (devices.length != 1) {
					fail('Expected only 1 auth origin to be created, got ${devices.length}');
				}

				bool hasTestEA = false;
				final List<ExternalAuth> externalAuths = app.findAllExternalAuthsByRecord(user);
				if (externalAuths.length <= 1) {
					fail('Expected to have 2+ ExternalAuth records, got ${externalAuths.length}');
				}
				for (final ExternalAuth rel in externalAuths) {
					if (rel.provider() == 'test') {
						hasTestEA = true;
						break;
					}
				}
				if (!hasTestEA) {
					fail('Expected test external auth to be linked');
				}
			},
      ),
      ApiScenario(
        name: 'link by fallback user (OAuth2 user with different email)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (user.verified()) {
					fail('Expected user ${user.email()} to be unverified');
				}


				if (!await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be valid');
				}


				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id', email: 'test2@example.com'), token: Token(accessToken: 'abc'));

				user.collection().mfa.enabled = false;
				user.collection().oauth2.enabled = true;
				user.collection().oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(user.collection());
			},
        expectedStatus: 200,
        expectedContent: <String>['"record":{', '"token":"', '"meta":{', '"isNew":false', '"email":"test@example.com"', '"id":"4q1xlclmfloku33"', '"id":"test_id"', '"verified":false'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 2, 'OnModelCreateExecute': 2, 'OnModelAfterCreateSuccess': 2, 'OnRecordCreate': 2, 'OnRecordCreateExecute': 2, 'OnRecordAfterCreateSuccess': 2, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteSuccess': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteSuccess': 2, 'OnModelValidate': 2, 'OnRecordValidate': 2},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (!await user.validatePassword('1234567890')) {
					fail('Expected old password ${'1234567890'} to remain valid');
				}

				final List<AuthOrigin> devices = app.findAllAuthOriginsByRecord(user);
				if (devices.length != 1) {
					fail('Expected only 1 auth origin to be created, got ${devices.length}');
				}
			},
      ),
      ApiScenario(
        name: 'link by fallback user (user without email)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (user.verified()) {
					fail('Expected user ${user.email()} to be unverified');
				}


				if (!await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be valid');
				}

				final String oldTokenKey = user.tokenKey();


				user.setEmail('');
				await app.save(user);



				user.setTokenKey(oldTokenKey);
				await app.save(user);


				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id', email: 'test_oauth2@example.com'), token: Token(accessToken: 'abc'));

				user.collection().mfa.enabled = false;
				user.collection().oauth2.enabled = true;
				user.collection().oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(user.collection());
			},
        expectedStatus: 200,
        expectedContent: <String>['"record":{', '"token":"', '"meta":{', '"isNew":false', '"email":"test_oauth2@example.com"', '"id":"4q1xlclmfloku33"', '"id":"test_id"', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 2, 'OnModelCreateExecute': 2, 'OnModelAfterCreateSuccess': 2, 'OnRecordCreate': 2, 'OnRecordCreateExecute': 2, 'OnRecordAfterCreateSuccess': 2, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteSuccess': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteSuccess': 2, 'OnModelValidate': 3, 'OnRecordValidate': 3},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test_oauth2@example.com');


				if (!await user.validatePassword('1234567890')) {
					fail('Expected old password ${'1234567890'} to remain valid');
				}

				final List<AuthOrigin> devices = app.findAllAuthOriginsByRecord(user);
				if (devices.length != 1) {
					fail('Expected only 1 auth origin to be created, got ${devices.length}');
				}
			},
      ),
      ApiScenario(
        name: 'link by fallback user (unverified user with matching email)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (user.verified()) {
					fail('Expected user ${user.email()} to be unverified');
				}


				if (!await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be valid');
				}


				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id', email: 'test@example.com'), token: Token(accessToken: 'abc'));

				user.collection().mfa.enabled = false;
				user.collection().oauth2.enabled = true;
				user.collection().oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(user.collection());
			},
        expectedStatus: 200,
        expectedContent: <String>['"record":{', '"token":"', '"meta":{', '"isNew":false', '"email":"test@example.com"', '"id":"4q1xlclmfloku33"', '"id":"test_id"', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1, 'OnModelCreate': 2, 'OnModelCreateExecute': 2, 'OnModelAfterCreateSuccess': 2, 'OnRecordCreate': 2, 'OnRecordCreateExecute': 2, 'OnRecordAfterCreateSuccess': 2, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteSuccess': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteSuccess': 2, 'OnModelValidate': 3, 'OnRecordValidate': 3},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');


				if (!await user.validatePassword('1234567890')) {
					fail('Expected old password ${'1234567890'} to remain valid');
				}

				final List<AuthOrigin> devices = app.findAllAuthOriginsByRecord(user);
				if (devices.length != 1) {
					fail('Expected only 1 auth origin to be created, got ${devices.length}');
				}
			},
      ),
      ApiScenario(
        name: 'creating user (no extra create data or custom fields mapping)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id'), token: Token(accessToken: 'abc'));

				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(usersCol);
			},
        expectedStatus: 200,
        expectedContent: <String>['"record":{', '"token":"', '"meta":{', '"isNew":true', '"email":""', '"id":"test_id"', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordCreateRequest': 1, 'OnRecordEnrich': 2, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 4, 'OnRecordValidate': 4},
      ),
      ApiScenario(
        name: 'creating user (submit failure - form auth fields validator)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com",\n\t\t\t\t"createData": {\n\t\t\t\t\t"verified": true,\n\t\t\t\t\t"email": "invalid",\n\t\t\t\t\t"rel": "invalid",\n\t\t\t\t\t"file": "invalid"\n\t\t\t\t}\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id'), token: Token(accessToken: 'abc'));

				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(usersCol);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"verified":{"code":"validation_values_mismatch"'],
        notExpectedContent: <String>['"email":', '"rel":', '"file":'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordCreateRequest': 1},
      ),
      ApiScenario(
        name: 'creating user (submit failure - record fields validator)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com",\n\t\t\t\t"createData": {\n\t\t\t\t\t"email": "invalid",\n\t\t\t\t\t"rel": "invalid",\n\t\t\t\t\t"file": "invalid"\n\t\t\t\t}\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id'), token: Token(accessToken: 'abc'));

				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(usersCol);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"email":{"code":"validation_is_email"', '"rel":{"code":"validation_missing_rel_records"', '"file":{"code":"validation_invalid_file"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordCreateRequest': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnModelCreate': 1, 'OnModelAfterCreateError': 1, 'OnRecordCreate': 1, 'OnRecordAfterCreateError': 1},
      ),
      ApiScenario(
        name: 'creating user (valid create data with empty submitted email)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com",\n\t\t\t\t"createData": {\n\t\t\t\t\t"email": "",\n\t\t\t\t\t"emailVisibility": true,\n\t\t\t\t\t"password": "1234567890",\n\t\t\t\t\t"passwordConfirm": "1234567890",\n\t\t\t\t\t"name": "test_name",\n\t\t\t\t\t"username": "test_username",\n\t\t\t\t\t"rel": "0yxhwia2amd8gec"\n\t\t\t\t}\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id'), token: Token(accessToken: 'abc'));

				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(usersCol);
			},
        expectedStatus: 200,
        expectedContent: <String>['"isNew":true', '"email":""', '"emailVisibility":true', '"name":"test_name"', '"username":"test_username"', '"verified":true', '"rel":"0yxhwia2amd8gec"'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordCreateRequest': 1, 'OnRecordEnrich': 2, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 4, 'OnRecordValidate': 4},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findFirstRecordByData('users', 'username', 'test_username');


				if (!await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be valid');
				}
			},
      ),
      ApiScenario(
        name: 'creating user (valid create data with non-empty valid submitted email)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com",\n\t\t\t\t"createData": {\n\t\t\t\t\t"email": "test_create@example.com",\n\t\t\t\t\t"emailVisibility": true,\n\t\t\t\t\t"password": "1234567890",\n\t\t\t\t\t"passwordConfirm": "1234567890",\n\t\t\t\t\t"name": "test_name",\n\t\t\t\t\t"username": "test_username",\n\t\t\t\t\t"rel": "0yxhwia2amd8gec"\n\t\t\t\t}\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id', email: 'oauth2@example.com'), token: Token(accessToken: 'abc'));

				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(usersCol);
			},
        expectedStatus: 200,
        expectedContent: <String>['"email":"test_create@example.com"', '"emailVisibility":true', '"name":"test_name"', '"username":"test_username"', '"verified":false', '"rel":"0yxhwia2amd8gec"'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordCreateRequest': 1, 'OnRecordEnrich': 2, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnModelValidate': 3, 'OnRecordValidate': 3},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record user = app.findFirstRecordByData('users', 'username', 'test_username');


				if (!await user.validatePassword('1234567890')) {
					fail('Expected password ${'1234567890'} to be valid');
				}
			},
      ),
      ApiScenario(
        name: 'creating user (with mapped OAuth2 fields and avatarURL->file field)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com",\n\t\t\t\t"createData": {\n\t\t\t\t\t"name": "test_name",\n\t\t\t\t\t"emailVisibility": true,\n\t\t\t\t\t"rel": "0yxhwia2amd8gec"\n\t\t\t\t}\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'oauth2_id', email: 'oauth2@example.com', username: 'oauth2_username', avatarURL: externalImageURL), token: Token(accessToken: 'abc'));

				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				usersCol.oauth2.mappedFields = OAuth2KnownFields()..username = 'name'..id = 'username'..avatarURL = 'avatar';
				await app.save(usersCol);
			},
        expectedStatus: 200,
        expectedContent: <String>['"isNew":true', '"email":"oauth2@example.com"', '"emailVisibility":true', '"name":"test_name"', '"username":"oauth2_username"', '"verified":true', '"rel":"0yxhwia2amd8gec"', '"avatar":"logo_'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordCreateRequest': 1, 'OnRecordEnrich': 2, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 4, 'OnRecordValidate': 4},
      ),
      ApiScenario(
        name: 'creating user (with mapped OAuth2 fields and local avatarURL->file field; ensures that safeHTTPClient is being used)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com",\n\t\t\t\t"createData": {\n\t\t\t\t\t"name": "test_name",\n\t\t\t\t\t"emailVisibility": true,\n\t\t\t\t\t"rel": "0yxhwia2amd8gec"\n\t\t\t\t}\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'oauth2_id', email: 'oauth2@example.com', username: 'oauth2_username', avatarURL: '$localServerUrl/oauth2_avatar.png'), token: Token(accessToken: 'abc'));

				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				usersCol.oauth2.mappedFields = OAuth2KnownFields()..username = 'name'..id = 'username'..avatarURL = 'avatar';
				await app.save(usersCol);
			},
        expectedStatus: 200,
        expectedContent: <String>['"isNew":true', '"email":"oauth2@example.com"', '"emailVisibility":true', '"name":"test_name"', '"username":"oauth2_username"', '"verified":true', '"rel":"0yxhwia2amd8gec"', '"avatar":"'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordCreateRequest': 1, 'OnRecordEnrich': 2, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 4, 'OnRecordValidate': 4},
      ),
      ApiScenario(
        name: 'creating user (with mapped OAuth2 avatarURL field but empty OAuth2User.avatarURL value)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'oauth2_id', email: 'oauth2@example.com', avatarURL: ''), token: Token(accessToken: 'abc'));

				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				usersCol.oauth2.mappedFields = OAuth2KnownFields()..avatarURL = 'avatar';
				await app.save(usersCol);
			},
        expectedStatus: 200,
        expectedContent: <String>['"isNew":true', '"email":"oauth2@example.com"', '"emailVisibility":false', '"verified":true', '"avatar":""'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordCreateRequest': 1, 'OnRecordEnrich': 2, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 4, 'OnRecordValidate': 4},
      ),
      ApiScenario(
        name: 'creating user (with mapped OAuth2 fields, case-sensitive username and avatarURL->non-file field)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'oauth2_id', email: 'oauth2@example.com', username: 'tESt2_username', name: 'oauth2_name', avatarURL: '$localServerUrl/oauth2_avatar.png'), token: Token(accessToken: 'abc'));

				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				usersCol.oauth2.mappedFields = OAuth2KnownFields()..username = 'username'..avatarURL = 'name';
				await app.save(usersCol);
			},
        expectedStatus: 200,
        expectedContent: <String>['"isNew":true', '"email":"oauth2@example.com"', '"emailVisibility":false', '"username":"tESt2_username"', '"name":"http://127.', '"verified":true', '"avatar":""'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordCreateRequest': 1, 'OnRecordEnrich': 2, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 4, 'OnRecordValidate': 4},
      ),
      ApiScenario(
        name: 'creating user (with mapped OAuth2 fields and duplicated case-insensitive username)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'oauth2_id', email: 'oauth2@example.com', username: 'tESt2_username', name: 'oauth2_name'), token: Token(accessToken: 'abc'));

				final Index? index = findSingleColumnUniqueIndex(usersCol.indexes, 'username');
				if (index != null) {
					index.columns[0].collate = 'nocase';
					usersCol.removeIndex(index.indexName);
					usersCol.indexes = <String>[...usersCol.indexes, index.build()];
				}


				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				usersCol.oauth2.mappedFields = OAuth2KnownFields()..username = 'username';
				await app.save(usersCol);
			},
        expectedStatus: 200,
        expectedContent: <String>['"isNew":true', '"email":"oauth2@example.com"', '"emailVisibility":false', '"verified":true', '"avatar":""', '"username":"users'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordCreateRequest': 1, 'OnRecordEnrich': 2, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 4, 'OnRecordValidate': 4},
      ),
      ApiScenario(
        name: 'creating user (with mapped OAuth2 fields and username that doesn\'t match the field validations)',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection usersCol = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'oauth2_id', email: 'oauth2@example.com', username: '!@invalid', name: 'oauth2_name'), token: Token(accessToken: 'abc'));

				usersCol.mfa.enabled = false;
				usersCol.oauth2.enabled = true;
				usersCol.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				usersCol.oauth2.mappedFields = OAuth2KnownFields()..username = 'username';
				await app.save(usersCol);
			},
        expectedStatus: 200,
        expectedContent: <String>['"isNew":true', '"email":"oauth2@example.com"', '"emailVisibility":false', '"verified":true', '"avatar":""', '"username":"users'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthWithOAuth2Request': 1, 'OnRecordAuthRequest': 1, 'OnRecordCreateRequest': 1, 'OnRecordEnrich': 2, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 4, 'OnRecordValidate': 4},
      ),
      ApiScenario(
        name: 'OnRecordAuthWithOAuth2Request tx body write check',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"123",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Record user = app.findAuthRecordByEmail('users', 'test@example.com');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id'), token: Token(accessToken: 'abc'));

				user.collection().mfa.enabled = false;
				user.collection().oauth2.enabled = true;
				user.collection().oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(user.collection());


				final ExternalAuth ea = newExternalAuth(app);
				ea.setCollectionRef(user.collection().id);
				ea.setRecordRef(user.id);
				ea.setProvider('test');
				ea.setProviderId('test_id');
				await app.save(ea);

				app.onRecordAuthWithOAuth2Request().bindFunc((RecordAuthWithOAuth2RequestEvent e) async {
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
        expectedEvents: <String, int>{'OnRecordAuthWithOAuth2Request': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'store name with Apple provider',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "apple",\n\t\t\t\t"code":"test_code",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection users = app.findCollectionByNameOrId('users');



				providers[nameApple] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id'), token: Token(accessToken: 'abc'));

				setTemporary(app, '@redirect_name_test_code', 'test_store_name', const Duration(minutes: 1));


				users.mfa.enabled = false;
				users.oauth2.enabled = true;
				users.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = nameApple..clientId = '123'..clientSecret = '456'];
				await app.save(users);
			},
        expectedStatus: 200,
        expectedContent: <String>['"meta":{', '"name":"test_store_name"'],
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (getTemporary(app, '@redirect_name_test_code') != null) {
					fail('Expected @redirect_name_test_code store key to be removed');
				}
			},
      ),
      ApiScenario(
        name: 'store name with non-Apple provider',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        body: '{\n\t\t\t\t"provider": "test",\n\t\t\t\t"code":"test_code",\n\t\t\t\t"redirectURL": "https://example.com"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection users = app.findCollectionByNameOrId('users');



				providers['test'] = () => OAuth2MockProvider(authUser: AuthUser(id: 'test_id'), token: Token(accessToken: 'abc'));

				setTemporary(app, '@redirect_name_test_code', 'test_store_name', const Duration(minutes: 1));


				users.mfa.enabled = false;
				users.oauth2.enabled = true;
				users.oauth2.providers = <OAuth2ProviderConfig>[OAuth2ProviderConfig()..name = 'test'..clientId = '123'..clientSecret = '456'];
				await app.save(users);
			},
        expectedStatus: 200,
        notExpectedContent: <String>['"name":"test_store_name"'],
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (getTemporary(app, '@redirect_name_test_code') == null) {
					fail('Expected @redirect_name_test_code store key to NOT be deleted');
				}
			},
      ),
      ApiScenario(
        name: 'RateLimit rule - users:authWithOAuth2',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:authWithOAuth2'), RateLimitRule(maxRequests: 100, label: 'users:auth'), RateLimitRule(maxRequests: 0, label: 'users:authWithOAuth2')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:authWithOAuth2',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:auth'), RateLimitRule(maxRequests: 0, label: '*:authWithOAuth2')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit tag - users:auth',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:authWithOAuth2'), RateLimitRule(maxRequests: 0, label: 'users:auth')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit tag - *:auth',
        method: 'POST',
        url: '/api/collections/users/auth-with-oauth2',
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
