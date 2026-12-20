// Ported from: plugins/jsvm/binds_test.go
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_autodate.dart';
import 'package:pocketdox/src/core/field_bool.dart';
import 'package:pocketdox/src/core/field_date.dart';
import 'package:pocketdox/src/core/field_editor.dart';
import 'package:pocketdox/src/core/field_email.dart';
import 'package:pocketdox/src/core/field_file.dart';
import 'package:pocketdox/src/core/field_geo_point.dart';
import 'package:pocketdox/src/core/field_json.dart';
import 'package:pocketdox/src/core/field_number.dart';
import 'package:pocketdox/src/core/field_password.dart';
import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/core/field_select.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/field_url.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/plugins/jsvm/binds_os.dart';
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:pocketdox/src/tools/mailer/mailer.dart' as mailer;
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;
import 'package:test/test.dart';

import '../../support/api_scenario.dart';
import '../../support/deterministic_json.dart';
import '../../support/test_app.dart';
import 'support.dart';

ReaderOf _reader(String text) => ReaderOf(() => Stream<List<int>>.value(utf8.encode(text)));

/// The structs of the tests.
class _Struct {
  Map<String, Object?> toJson() => <String, Object?>{'Name': '123'};
}

void main() {
  // note: this test is useful as a reminder to update the tests in case
  // a new base binding is added.
  // (the names are the ones of BindCore, BindForms, BindApis, BindHTTP, cronBinds, hooksBinds and routerBinds)
  group('binds count', () {
    late final Future<JsApp> js = newJsApp();
    tearDownAll(() async => (await js).close());

    const Map<String, int> counts = <String, int>{
      r'$dbx': 15,
      r'$mails': 6, // (and transport)
      r'$security': 16,
      r'$filesystem': 6,
      r'$apis': 11,
      r'$http': 1,
      r'$filepath': 15,
      r'$os': 20,
    };
    counts.forEach((String name, int count) {
      test(name, () async => expect(await (await js).run('Object.keys($name).length'), count));
    });

    const Map<String, (int, String)> globals = <String, (int, String)>{
      'BindCore': (
        42,
          r'readerToString toBytes toString sleep arrayOf unmarshal Context TimeoutContext DynamicModel '
          r'nullString nullFloat nullInt nullBool nullArray nullObject Record Collection FieldsList Field '
          r'NumberField BoolField TextField URLField EmailField EditorField PasswordField DateField '
          r'AutodateField JSONField RelationField SelectField FileField GeoPointField MailerMessage Command '
          r'RequestInfo Middleware Timezone DateTime ValidationError Cookie SubscriptionMessage',
      ),
      'BindForms': (
        4,
          r'AppleClientSecretCreateForm RecordUpsertForm TestEmailSendForm TestS3FilesystemForm',
      ),
      'BindApis': (
        8,
          r'$apis ApiError NotFoundError BadRequestError ForbiddenError UnauthorizedError '
          r'TooManyRequestsError InternalServerError',
      ),
      'BindHTTP': (
        2,
          r'$http FormData',
      ),
      'cronBinds': (
        2,
          r'cronAdd cronRemove',
      ),
      'routerBinds': (
        2,
          r'routerAdd routerUse',
      ),
      'hooksBinds': (
        83,
          r'onBackupCreate onBackupRestore onBatchRequest onBootstrap onBootstrapClear '
          r'onCollectionAfterCreateError onCollectionAfterCreateSuccess onCollectionAfterDeleteError '
          r'onCollectionAfterDeleteSuccess onCollectionAfterUpdateError onCollectionAfterUpdateSuccess '
          r'onCollectionCreate onCollectionCreateExecute onCollectionCreateRequest onCollectionDelete '
          r'onCollectionDeleteExecute onCollectionDeleteRequest onCollectionUpdate onCollectionUpdateExecute '
          r'onCollectionUpdateRequest onCollectionValidate onCollectionViewRequest '
          r'onCollectionsImportRequest onCollectionsListRequest onFileDownloadRequest onFileTokenRequest '
          r'onMailerRecordAuthAlertSend onMailerRecordEmailChangeSend onMailerRecordOTPSend '
          r'onMailerRecordPasswordResetSend onMailerRecordVerificationSend onMailerSend '
          r'onModelAfterCreateError onModelAfterCreateSuccess onModelAfterDeleteError '
          r'onModelAfterDeleteSuccess onModelAfterUpdateError onModelAfterUpdateSuccess onModelCreate '
          r'onModelCreateExecute onModelDelete onModelDeleteExecute onModelUpdate onModelUpdateExecute '
          r'onModelValidate onRealtimeConnectRequest onRealtimeMessageSend onRealtimeSubscribeRequest '
          r'onRecordAfterCreateError onRecordAfterCreateSuccess onRecordAfterDeleteError '
          r'onRecordAfterDeleteSuccess onRecordAfterUpdateError onRecordAfterUpdateSuccess '
          r'onRecordAuthRefreshRequest onRecordAuthRequest onRecordAuthWithOAuth2Request '
          r'onRecordAuthWithOTPRequest onRecordAuthWithPasswordRequest onRecordConfirmEmailChangeRequest '
          r'onRecordConfirmPasswordResetRequest onRecordConfirmVerificationRequest onRecordCreate '
          r'onRecordCreateExecute onRecordCreateRequest onRecordDelete onRecordDeleteExecute '
          r'onRecordDeleteRequest onRecordEnrich onRecordRequestEmailChangeRequest onRecordRequestOTPRequest '
          r'onRecordRequestPasswordResetRequest onRecordRequestVerificationRequest onRecordUpdate '
          r'onRecordUpdateExecute onRecordUpdateRequest onRecordValidate onRecordViewRequest '
          r'onRecordsListRequest onSettingsListRequest onSettingsReload onSettingsUpdateRequest onTerminate',
      ),
    };
    globals.forEach((String name, (int, String) v) {
      test(name, () async {
        final List<String> names = v.$2.split(' ');
        expect(names, hasLength(v.$1));
        expect(
          await (await js).run('${jsonEncode(names)}.filter((k) => !Object.keys(globalThis).includes(k))'),
          isEmpty,
        );
      });
    });
  });

  test('BindCoreSleep', () async {
    final JsApp js = await testJsApp();
    final Stopwatch w = Stopwatch()..start();
    await js.run('sleep(100);');
    // (Go: at most 150, this computer can be slower)
    expect(w.elapsedMilliseconds, allOf(greaterThanOrEqualTo(100), lessThan(400)));
  });

  test('BindCoreReaderToString', () async {
    final JsApp js = await testJsApp(globals: <String, Object?>{'reader': _reader('test')});
    await js.run(r'''		let result = readerToString(reader)

		if (result != "test") {
			throw new Error('Expected "test", got ' + result);
		}''');
  });

  test('BindCoreToString', () async {
    final JsApp js = await testJsApp(
      globals: <String, Object?>{
        'scenarios': <Object?>[
          for (final (String, Object?, String) s in <(String, Object?, String)>[
            ('null', null, ''),
            ('string', 'test', 'test'),
            ('number', -12.4, '-12.4'),
            ('bool', true, 'true'),
            ('arr', <int>[1, 2, 3], '[1,2,3]'),
            ('obj', <String, Object?>{'test': 123}, '{"test":123}'),
            ('reader', _reader('test'), 'test'),
            ('struct', _Struct(), '{"Name":"123"}'),
          ])
            <String, Object?>{'name': s.$1, 'value': s.$2, 'expected': s.$3},
        ],
      },
    );
    await js.run(r'''		for (let s of scenarios) {
			let str = toString(s.value)
			if (str != s.expected) {
				throw new Error('[' + s.name + '] Expected string ' + s.expected + ', got ' + str);
			}
		}''');
  });

  test('BindCoreToBytes', () async {
    final JsApp js = await testJsApp(
      globals: <String, Object?>{
        'scenarios': <Object?>[
          for (final (String, Object?, List<int>) s in <(String, Object?, List<int>)>[
            ('null', null, <int>[]),
            ('string', 'test', utf8.encode('test')),
            ('number', -12.4, utf8.encode('-12.4')),
            ('bool', true, utf8.encode('true')),
            ('arr', <int>[1, 2, 3], <int>[1, 2, 3]),
            ('jsonraw', JsonRaw('\u0001\u0002\u0003'), <int>[1, 2, 3]),
            ('reader', _reader('test'), utf8.encode('test')),
            ('obj', <String, Object?>{'test': 123}, utf8.encode('{"test":123}')),
            ('struct', _Struct(), utf8.encode('{"Name":"123"}')),
          ])
            <String, Object?>{'name': s.$1, 'value': s.$2, 'expected': s.$3},
        ],
      },
    );
    await js.run('const bytesEqual = (a, b) => a.length == b.length && a.every((v, i) => v === b[i]);\n${r'''		for (let s of scenarios) {
			let b = toBytes(s.value)
			if (!Array.isArray(b)) {
				throw new Error('[' + s.name + '] Expected toBytes to return an array');
			}

			if (!bytesEqual(b, s.expected)) {
				throw new Error('[' + s.name + '] Expected bytes ' + s.expected + ', got ' + b);
			}
		}'''}');
  });

  test('BindCoreUnmarshal', () async {
    final JsApp js = await testJsApp(
      globals: <String, Object?>{
        'data': <String, Object?>{'a': 123},
      },
    );
    await js.run(r'''		unmarshal({"b": 456}, data)

		if (data.a != 123) {
			throw new Error('Expected data.a 123, got ' + data.a);
		}

		if (data.b != 456) {
			throw new Error('Expected data.b 456, got ' + data.b);
		}''');
  });

  for (final (String name, String source) in <(String, String)>[
    ('BindCoreContext', r'''		const base = new Context(null, "a", 123);
		const sub = new Context(base, "b", 456);

		const scenarios = [
			{key: "a", expected: 123},
			{key: "b", expected: 456},
		];

		for (let s of scenarios) {
			if (sub.value(s.key) != s.expected) {
				throw new("Expected " +s.key + " value " + s.expected + ", got " + sub.value(s.key));
			}
		}'''),
    ('BindCoreTimeoutContext', r'''		const base = new TimeoutContext(10);

		if (typeof base.cancel != "function") {
			throw new("Expected the context to have cancel function")
		}

		const [deadline, ok] = base.deadline()
		if (!ok) {
			throw new("Expected the context to be still valid")
		}

		const nanosec = 1000000000

		const lowThreshold = -2 * nanosec
		const lowTime = (new DateTime()).add(lowThreshold)
		if (deadline.before(lowTime.time())) {
			throw new("Expected deadline to be after " + lowTime.string() + ", got " + deadline.utc().string())
		}

		const highThreshold = 12 * nanosec
		const highTime = (new DateTime()).add(highThreshold)
		if (deadline.after(highTime.time())) {
			throw new("Expected deadline to be before " + highTime.string() + ", got " + deadline.utc().string())
		}

		const sub = new TimeoutContext(10, new Context(null, "test", "123"));
		if (sub.value("test") != 123) {
			throw new("Expected 'test' value 123, got " + sub.value("test"))
		}'''),
    ('BindCoreCookie', r'''		const cookie = new Cookie({
			name:     "example_name",
			value:    "example_value",
			path:     "/example_path",
			domain:   "example.com",
			maxAge:   10,
			secure:   true,
			httpOnly: true,
			sameSite: 3,
		});

		const result = cookie.string();

		const expected = "example_name=example_value; Path=/example_path; Domain=example.com; Max-Age=10; HttpOnly; Secure; SameSite=Strict";

		if (expected != result) {
			throw new("Expected \n" + expected + "\ngot\n" + result);
		}'''),
    ('BindCoreCommand', r'''		let runCalls = 0;

		let cmd = new Command({
			use: "test",
			run: (c, args) => {
				runCalls++;
			}
		});

		cmd.run(null, []);

		if (cmd.use != "test") {
			throw new Error('Expected cmd.use "test", got: ' + cmd.use);
		}

		if (runCalls != 1) {
			throw new Error('Expected runCalls 1, got: ' + runCalls);
		}'''),
    ('BindCoreRequestInfo', r'''		const info = new RequestInfo({
			body: {"name": "test2"}
		});

		if (info.body?.name != "test2") {
			throw new Error('Expected info.body.name to be test2, got: ' + info.body?.name);
		}'''),
    ('BindCoreMiddleware', r'''		const m = new Middleware(
			(e) => {},
			10,
			"test"
		);

		if (!m) {
			throw new Error('Expected non-empty Middleware instance');
		}'''),
    ('BindCoreTimezone', r'''		const v0 = (new Timezone()).string();
		if (v0 != "UTC") {
			throw new Error("(v0) Expected UTC got " + v0)
		}

		const v1 = (new Timezone("invalid")).string();
		if (v1 != "UTC") {
			throw new Error("(v1) Expected UTC got " + v1)
		}

		const v2 = (new Timezone("EET")).string();
		if (v2 != "EET") {
			throw new Error("(v2) Expected EET got " + v2)
		}'''),
    ('BindCoreDateTime', r'''		const now = new DateTime();
		if (now.isZero()) {
			throw new Error('(now) Expected to fallback to now, got zero value');
		}

		const nowPart = now.string().substring(0, 19)

		const scenarios = [
			// empty datetime string and no custom location
			{date: new DateTime(''), expected: nowPart},
			// empty datetime string and custom default location (should be ignored)
			{date: new DateTime('', 'Asia/Tokyo'), expected: nowPart},
			// full datetime string and no custom default location
			{date: new DateTime('2023-01-01 00:00:00.000Z'), expected: "2023-01-01 00:00:00.000Z"},
			// invalid location (fallback to UTC)
			{date: new DateTime('2025-10-26 03:00:00', 'invalid'), expected: "2025-10-26 03:00:00.000Z"},
			// CET
			{date: new DateTime('2025-10-26 03:00:00', 'Europe/Amsterdam'), expected: "2025-10-26 02:00:00.000Z"},
			// CEST
			{date: new DateTime('2025-10-26 01:00:00', 'Europe/Amsterdam'), expected: "2025-10-25 23:00:00.000Z"},
			// with timezone/offset in the date string (aka. should ignore the custom default location)
			{date: new DateTime('2025-10-26 01:00:00 +0200', 'Asia/Tokyo'), expected: "2025-10-25 23:00:00.000Z"},
		];

		for (let i = 0; i < scenarios.length; i++) {
			const s = scenarios[i];
			if (!s.date.string().includes(s.expected)) {
				throw new Error('(' + i + ') ' + s.date.string() + ' does not contain expected ' + s.expected);
			}
		}'''),
    (r'SecurityJWTBinds $security.parseUnverifiedJWT', r'''				const result = $security.parseUnverifiedJWT("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIn0.aXzC7q7z1lX_hxk5P0R368xEU7H1xRwnBQQcLAmG0EY")
				if (result.name != "John Doe") {
					throw new Error("Expected result.name 'John Doe', got " + result.name)
				}
				if (result.sub != "1234567890") {
					throw new Error("Expected result.sub '1234567890', got " + result.sub)
				}'''),
    (r'SecurityJWTBinds $security.parseJWT', r'''				const result = $security.parseJWT("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIn0.aXzC7q7z1lX_hxk5P0R368xEU7H1xRwnBQQcLAmG0EY", "test")
				if (result.name != "John Doe") {
					throw new Error("Expected result.name 'John Doe', got " + result.name)
				}
				if (result.sub != "1234567890") {
					throw new Error("Expected result.sub '1234567890', got " + result.sub)
				}'''),
    (r'SecurityJWTBinds $security.createJWT', r'''				// overwrite the exp claim for static token
				const result = $security.createJWT({"exp": 123}, "test", 0)

				const expected = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJleHAiOjEyM30.7gbv7w672gApdBRASI6OniCtKwkKjhieSxsr6vxSrtw";
				if (result != expected) {
					throw new Error("Expected token \n" + expected + ", got \n" + result)
				}'''),
    ('SecurityEncryptAndDecryptBinds', r'''		const key = "abcdabcdabcdabcdabcdabcdabcdabcd"

		const encrypted = $security.encrypt("123", key)

		const decrypted = $security.decrypt(encrypted, key)

		if (decrypted != "123") {
			throw new Error("Expected decrypted '123', got " + decrypted)
		}'''),
    ('LoadingDynamicModel', r'''		let result = new DynamicModel({
			string:          "",
			nullString:      nullString(),
			nullStringEmpty: nullString(),

			bool:            false,
			nullBool:        nullBool(),
			nullBoolEmpty:   nullBool(),

			int:             0,
			nullInt:         nullInt(),
			nullIntEmpty:    nullInt(),

			float:           -0,
			nullFloat:       nullFloat(),
			nullFloatEmpty:  nullFloat(),

			array:           [],
			nullArray:       nullArray(),
			nullArrayEmpty:  nullArray(),

			object:          {},
			nullObject:      nullObject(),
			nullObjectEmpty: nullObject(),
		})

		const expectations = {
			"string":          "a",
			"nullString":      "b",
			"nullStringEmpty": null,

			"bool":          false,
			"nullBool":      true,
			"nullBoolEmpty": null,

			"int":          1,
			"nullInt":      2,
			"nullIntEmpty": null,

			"float":          1.1,
			"nullFloat":      1.2,
			"nullFloatEmpty": null,

			"array":          [1,2],
			"nullArray":      [3,4],
			"nullArrayEmpty": null,

			"object":          {a:1},
			"nullObject":      {a:2},
			"nullObjectEmpty": null,
		};

		// construct dummy SELECT column value literals based on the expectations
		const selectColumns = [];
		for (const col in expectations) {
			const val = expectations[col]

			if (val === null) {
				selectColumns.push("null as [[" + col + "]]")
			} else if (typeof val === "string") {
				selectColumns.push("'" + val + "' as [[" + col + "]]")
			} else if (typeof val === "object") {
				selectColumns.push("'" + JSON.stringify(val) + "' as [[" + col + "]]")
			} else {
				selectColumns.push(val + " as [[" + col + "]]")
			}
		}

		$app.db()
			.newQuery("SELECT " + selectColumns.join(", "))
			.one(result)

		for (const col in expectations) {
			let expVal = expectations[col];
			let resVal = result[col];

			if (expVal !== null && typeof expVal === "object") {
				expVal = JSON.stringify(expVal)
				resVal = JSON.stringify(resVal)
			}

			if (expVal != resVal) {
				throw new Error("Expected '" + col + "' value " + expVal + ", got " + resVal);
			}
		}'''),
    ('DynamicModelMapFieldCaching', r'''		let m1 = new DynamicModel({
			int: 0,
			float: -0,
			text: "",
			bool: false,
			obj: {},
			arr: [],
		})

		let m2 = new DynamicModel({
			int: 0,
			float: -0,
			text: "",
			bool: false,
			obj: {},
			arr: [],
		})

		m1.int = 1
		m1.float = 1.5
		m1.text = "a"
		m1.bool = true
		m1.obj.set("a", 1)
		m1.arr.push(1)

		m2.int = 2
		m2.float = 2.5
		m2.text = "b"
		m2.bool = false
		m2.obj.set("b", 1)
		m2.arr.push(2)

		let m1Expected = '{"arr":[1],"bool":true,"float":1.5,"int":1,"obj":{"a":1},"text":"a"}';
		let m1Serialized = JSON.stringify(m1);
		if (m1Serialized != m1Expected) {
			throw new Error("Expected m1 \n" + m1Expected + "\ngot\n" + m1Serialized);
		}

		let m2Expected = '{"arr":[2],"bool":false,"float":2.5,"int":2,"obj":{"b":1},"text":"b"}';
		let m2Serialized = JSON.stringify(m2);
		if (m2Serialized != m2Expected) {
			throw new Error("Expected m2 \n" + m2Expected + "\ngot\n" + m2Serialized);
		}'''),
    ('LoadingArrayOf', r'''		let result = arrayOf(new DynamicModel({
			id:   "",
			text: "",
		}))

		$app.db()
			.select("id", "text")
			.from("demo1")
			.where($dbx.exp("id='84nmscqy84lsi1t' OR id='al1h9ijdeojtsjy'"))
			.limit(2)
			.orderBy("text ASC")
			.all(result)

		if (result.length != 2) {
			throw new Error('Expected 2 list items, got ' + result.length);
		}

		if (result[0].id != "84nmscqy84lsi1t") {
			throw new Error('Expected 0.id "84nmscqy84lsi1t", got ' + result[0].id);
		}
		if (result[0].text != "test") {
			throw new Error('Expected 0.text "test", got ' + result[0].text);
		}

		if (result[1].id != "al1h9ijdeojtsjy") {
			throw new Error('Expected 1.id "al1h9ijdeojtsjy", got ' + result[1].id);
		}
		if (result[1].text != "test2") {
			throw new Error('Expected 1.text "test2", got ' + result[1].text);
		}'''),
  ]) {
    test(name, () async {
      final JsApp js = await testJsApp();
      // (a few checks of the Go tests say `throw new("...")`, which is another error in both engines)
      await js.run(source.replaceAll('throw new(', 'throw new Error('));
    });
  }

  test('BindCoreSubscriptionMessage', () async {
    final JsApp js = await testJsApp();
    await js.run('const bytesToString = (b) => String.fromCharCode(...b);\n${r'''		const payload = {
			name: "test",
			data: '{"test":123}'
		}

		const result = new SubscriptionMessage(payload);

		if (result.name != payload.name) {
			throw new("Expected name " + payload.name + ", got " + result.name);
		}

		if (bytesToString(result.data) != payload.data) {
			throw new("Expected data '" + payload.data + "', got '" + bytesToString(result.data) + "'");
		}'''}');
  });

  test('BindCoreRecord', () async {
    final JsApp js = await testJsApp(
      globalsOf: (TestApp app) => <String, Object?>{'collection': app.findCachedCollectionByNameOrId('users')},
    );

    // without record data
    expect(await js.run('new Record(collection)'), isA<Record>());

    // with record data
    final Record m2 = (await js.run('new Record(collection, { email: "test@example.com" })'))! as Record;
    expect(m2.collection().name, 'users');
    expect(m2.email(), 'test@example.com');
  });

  // Dart only: a getter that calls the host while its object is sent to Dart is refused, so it can not break
  // the message that is being written.
  test('a host call while a value is sent', () async {
    final JsApp js = await testJsApp();
    await expectLater(
      () async => js.run(r'({ get x() { return $app.settings().meta.appName } })'),
      throwsA(predicate((Object e) => '$e'.contains('while a value is being sent'))),
    );
    expect(await js.run('1 + 1'), 2);
  });

  // Dart only: after a set, a script reads the value that Dart has (normalized), and the other fields still match.
  test('a record after set', () async {
    final JsApp js = await testJsApp();
    expect(await js.run(r'''
      const r = $app.findRecordById("demo1", "84nmscqy84lsi1t");
      const before = [r.get("text"), r.get("number"), r.id];
      r.set("number", "7");
      r.set("select_many+", "optionA");
      r.set("text", "changed");
      r.set("id", "abc");
      [before, r.get("number"), r.get("select_many"), r.getString("text"), r.get("email"), r.id]
    '''), <Object?>[
      <Object?>['test', 123456, '84nmscqy84lsi1t'],
      7,
      <Object?>['optionB', 'optionC', 'optionA'],
      'changed',
      'test@example.com',
      'abc',
    ]);
  });

  test('BindCoreCollection', () async {
    final JsApp js = await testJsApp();
    final Collection m = (await js.run(r'''new Collection({ name: "test", createRule: "@request.auth.id != ''", fields: [{name: "title", "type": "text"}] })'''))! as Collection;
    expect(m.name, 'test');
    expect(m.createRule, "@request.auth.id != ''");
    expect(m.fields.getByName('title'), isNotNull);
  });

  test('BindCoreFieldsList', () async {
    final JsApp js = await testJsApp();
    final FieldsList m = (await js.run(r'''new FieldsList([{name: "title", "type": "text"}])'''))! as FieldsList;
    expect(m.getByName('title'), isNotNull);
  });

  test('BindCoreField', () async {
    final JsApp js = await testJsApp();
    final Object? f = await js.run(r'''new Field({name: "test", "type": "bool"})''');
    expect(f, isA<BoolField>().having((BoolField f) => f.name, 'name', 'test'));
  });

  test('BindCoreNamedFields', () async {
    final JsApp js = await testJsApp();
    for (final (String name, TypeMatcher<Field> type) in <(String, TypeMatcher<Field>)>[
      ('NumberField', isA<NumberField>()),
      ('BoolField', isA<BoolField>()),
      ('TextField', isA<TextField>()),
      ('URLField', isA<URLField>()),
      ('EmailField', isA<EmailField>()),
      ('EditorField', isA<EditorField>()),
      ('PasswordField', isA<PasswordField>()),
      ('DateField', isA<DateField>()),
      ('AutodateField', isA<AutodateField>()),
      ('JSONField', isA<JSONField>()),
      ('RelationField', isA<RelationField>()),
      ('SelectField', isA<SelectField>()),
      ('FileField', isA<FileField>()),
      ('GeoPointField', isA<GeoPointField>()),
    ]) {
      final Object? f = await js.run("new $name({name: 'test'})");
      expect(f, type.having((Field f) => f.name, 'name', 'test'), reason: name);
    }
  });

  test('BindCoreMailerMessage', () async {
    final JsApp js = await testJsApp();
    final Object? m = await js.run(r'''new MailerMessage({
		from: {name: "test_from", address: "test_from@example.com"},
		to: [
			{name: "test_to1", address: "test_to1@example.com"},
			{name: "test_to2", address: "test_to2@example.com"},
		],
		bcc: [
			{name: "test_bcc1", address: "test_bcc1@example.com"},
			{name: "test_bcc2", address: "test_bcc2@example.com"},
		],
		cc: [
			{name: "test_cc1", address: "test_cc1@example.com"},
			{name: "test_cc2", address: "test_cc2@example.com"},
		],
		subject: "test_subject",
		html: "test_html",
		text: "test_text",
		headers: {
			header1: "a",
			header2: "b",
		}
	})''');
    expect(m, isA<mailer.Message>());
    expect(
      deterministicJson((m! as mailer.Message).toJson()),
      deterministicJson(jsonDecode(r'''{"from":{"Name":"test_from","Address":"test_from@example.com"},"to":[{"Name":"test_to1","Address":"test_to1@example.com"},{"Name":"test_to2","Address":"test_to2@example.com"}],"bcc":[{"Name":"test_bcc1","Address":"test_bcc1@example.com"},{"Name":"test_bcc2","Address":"test_bcc2@example.com"}],"cc":[{"Name":"test_cc1","Address":"test_cc1@example.com"},{"Name":"test_cc2","Address":"test_cc2@example.com"}],"subject":"test_subject","html":"test_html","text":"test_text","headers":{"header1":"a","header2":"b"},"attachments":{},"inlineAttachments":{}}''')),
    );
  });

  // Dart only
  test(r'$mails.transport', () async {
    final HttpServer server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    final List<(String?, Object?)> got = <(String?, Object?)>[];
    server.listen((HttpRequest r) async {
      got.add((r.headers.value('authorization'), jsonDecode(await utf8.decodeStream(r))));
      r.response.write('{"id":"1"}');
      await r.response.close();
    });
    final JsApp js = await testJsApp();
    await js.run('''
      const m = \$mails.transport("resend", { apiKey: "key", endpoint: "http://127.0.0.1:${server.port}/" });
      const mail = new MailerMessage({
        from: { address: "from@example.com" }, to: [{ address: "a@example.com" }], replyTo: [{ address: "r@example.com" }],
        subject: "Hi", html: "<p>x</p>", tags: ["t"],
      });
      m.send(mail);
      m.send(mail);
    ''');
    expect(got, hasLength(2));
    expect(got.last.$1, 'Bearer key');
    expect(got.last.$2, allOf(containsPair('subject', 'Hi'), containsPair('text', 'x'), containsPair('reply_to', <String>['r@example.com'])));
    for (final (String call, String message) in <(String, String)>[
      ('"nope", {}', 'unknown mail transport "nope"'),
      ('"resend", {}', 'the "resend" mail transport needs the option "apiKey"'),
    ]) {
      expect(await js.run('(() => { try { \$mails.transport($call) } catch (e) { return e.message } })()'), message);
    }
  });

  // Dart only
  test(r'$mails.transport with every service', () async {
    final HttpServer server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    final List<(String, String)> got = <(String, String)>[];
    server.listen((HttpRequest r) async {
      got.add((r.uri.path, await utf8.decodeStream(r)));
      r.response.write('{"id":"1","success":true}');
      await r.response.close();
    });
    final JsApp js = await testJsApp();
    final String url = 'http://127.0.0.1:${server.port}';
    final Map<String, String> services = <String, String>{
      'resend': '{ apiKey: "k", endpoint: "$url/resend" }',
      'ses': '{ key: "k", secret: "s", region: "eu-west-1", endpoint: "$url/ses" }',
      'mailgun': '{ apiKey: "k", domain: "example.com", region: "eu", endpoint: "$url" }',
      'postmark': '{ serverToken: "t", endpoint: "$url/postmark" }',
      'azure': '{ endpoint: "$url", accessKey: "${base64.encode(utf8.encode('key'))}" }',
      'cloudflare': '{ accountId: "a", apiToken: "t", endpoint: "$url/cloudflare" }',
    };
    for (final MapEntry<String, String> e in services.entries) {
      got.clear();
      await js.run('''
        \$mails.transport("${e.key}", ${e.value}).send(new MailerMessage({
          from: { address: "from@example.com" }, to: [{ address: "ann@example.com" }], subject: "Hi", text: "x",
        }));
      ''');
      expect(got, hasLength(1), reason: e.key);
      expect(got.single.$2, contains('ann'), reason: '${e.key}: ${got.single.$1}');
    }
  });

  test('BindCoreValidationError', () async {
    final JsApp js = await testJsApp();
    for (final (String source, String code, String message) in <(String, String, String)>[
      ('new ValidationError()', '', ''),
      ('new ValidationError("test_code")', 'test_code', ''),
      ('new ValidationError("test_code", "test_message")', 'test_code', 'test_message'),
    ]) {
      final validation.ValidationError e = (await js.run(source))! as validation.ValidationError;
      expect(e.code, code, reason: source);
      expect(e.message, message, reason: source);
    }
  });

  test('BindDbx', () async {
    final JsApp js = await testJsApp();
    for (final (String source, String expected) in <(String, String)>[
      (r'''$dbx.exp("a = 1").build(db, {})''', 'a = 1'),
      (r'''$dbx.hashExp({ "a": 1, b: null, c: [1, 2, 3], }).build(db, {})''', '`a`={:p0} AND `b` IS NULL AND `c` IN ({:p1}, {:p2}, {:p3})'),
      (r'''$dbx.not($dbx.exp("a = 1")).build(db, {})''', 'NOT (a = 1)'),
      (r'''$dbx.and($dbx.exp("a = 1"), $dbx.exp("b = 2")).build(db, {})''', '(a = 1) AND (b = 2)'),
      (r'''$dbx.or($dbx.exp("a = 1"), $dbx.exp("b = 2")).build(db, {})''', '(a = 1) OR (b = 2)'),
      (r'''$dbx.in("a", 1, 2, 3).build(db, {})''', '`a` IN ({:p0}, {:p1}, {:p2})'),
      (r'''$dbx.notIn("a", 1, 2, 3).build(db, {})''', '`a` NOT IN ({:p0}, {:p1}, {:p2})'),
      (r'''$dbx.like("a", "test1", "test2").match(true, false).build(db, {})''', '`a` LIKE {:p0} AND `a` LIKE {:p1}'),
      (r'''$dbx.orLike("a", "test1", "test2").match(false, true).build(db, {})''', '`a` LIKE {:p0} OR `a` LIKE {:p1}'),
      (r'''$dbx.notLike("a", "test1", "test2").match(true, false).build(db, {})''', '`a` NOT LIKE {:p0} AND `a` NOT LIKE {:p1}'),
      (r'''$dbx.orNotLike("a", "test1", "test2").match(false, false).build(db, {})''', '`a` NOT LIKE {:p0} OR `a` NOT LIKE {:p1}'),
      (r'''$dbx.exists($dbx.exp("a = 1")).build(db, {})''', 'EXISTS (a = 1)'),
      (r'''$dbx.notExists($dbx.exp("a = 1")).build(db, {})''', 'NOT EXISTS (a = 1)'),
      (r'''$dbx.between("a", 1, 2).build(db, {})''', '`a` BETWEEN {:p0} AND {:p1}'),
      (r'''$dbx.notBetween("a", 1, 2).build(db, {})''', '`a` NOT BETWEEN {:p0} AND {:p1}'),
    ]) {
      expect(await js.run(source.replaceAll('db,', r'$app.db(),')), expected, reason: source);
    }
  });

  test('BindMails', () async {
    final JsApp js = await testJsApp();
    const String find = r'const record = $app.findAuthRecordByEmail("users", "test@example.com");';
    for (final (String call, String text) in <(String, String)>[
      (r'$mails.sendRecordPasswordReset($app, record)', '/_/#/auth/confirm-password-reset/'),
      (r'$mails.sendRecordVerification($app, record)', '/_/#/auth/confirm-verification/'),
      (r'$mails.sendRecordChangeEmail($app, record, "new@example.com")', '/_/#/auth/confirm-email-change/'),
      (r'$mails.sendRecordOTP($app, record, "test_otp_id", "test_otp_pass")', 'test_otp_pass'),
      (r'$mails.sendRecordAuthAlert($app, record, "test_alert_info")', 'test_alert_info'),
    ]) {
      await js.run('$find $call');
      expect(js.app.testMailer.lastMessage().html, contains(text));
    }
    expect(js.app.testMailer.totalSend(), 5);
  });

  test('SecurityCryptoBinds', () async {
    final JsApp js = await testJsApp();
    for (final (String source, Object expected) in <(String, Object)>[
      (
        r'$security.md5("123")',
        '202cb962ac59075b964b07152d234b70',
      ),
      (
        r'$security.sha256("123")',
        'a665a45920422f9d417e4867efdc4fb8a04a1f3fff1fa07e998e86f7f7a27ae3',
      ),
      (
        r'$security.sha512("123")',
        '3c9909afec25354d551dae21590bb26e38d53f2173b8d3dc3eee4c047e7ab1c1eb8b85103e3be7ba613b31bb5c9c36214dc9f14a42fd7a2fdb84856bca5c44c2',
      ),
      (
        r'$security.hs256("hello", "test")',
        'f151ea24bda91a18e89b8bb5793ef324b2a02133cce15a28a719acbd2e58a986',
      ),
      (
        r'$security.hs512("hello", "test")',
        '44f280e11103e295c26cd61dd1cdd8178b531b860466867c13b1c37a26b6389f8af110efbe0bb0717b9d9c87f6fe1c97b3b1690936578890e5669abf279fe7fd',
      ),
      (
        r'$security.equal("abc", "abc")',
        true,
      ),
      (
        r'$security.equal("abc", "abcd")',
        false,
      ),
    ]) {
      expect(await js.run(source), expected, reason: source);
    }
  });

  test('SecurityRandomStringBinds', () async {
    final JsApp js = await testJsApp();
    for (final (String source, int length) in <(String, int)>[
      (r'$security.randomString(6)', 6),
      (r'$security.randomStringWithAlphabet(7, "abc")', 7),
      (r'$security.pseudorandomString(8)', 8),
      (r'$security.pseudorandomStringWithAlphabet(9, "abc")', 9),
      (r'$security.randomStringByRegex("abc")', 3),
    ]) {
      expect(await js.run(source), hasLength(length), reason: source);
    }
  });

  test('BindFilesystem', () async {
    final HttpServer srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    srv.listen((HttpRequest r) {
      if (r.uri.path == '/error') r.response.statusCode = 500;
      r.response.write('test');
      unawaited(r.response.close());
    });
    final JsApp js = await testJsApp(
      globalsOf: (TestApp app) => <String, Object?>{
        'testFile': '${app.dataDir()}/data.db',
        'baseURL': 'http://127.0.0.1:${srv.port}',
      },
    );
    js.host.set('tmpDir', js.dir.path);

    expect(
      await js.run(r'$filesystem.s3("bucketName", "region", "endpoint", "accessKey", "secretKey", true)'),
      isA<filesystem.System>(),
    );
    expect(await js.run(r'$filesystem.local(tmpDir)'), isA<filesystem.System>());

    Matcher file(String name) =>
        isA<filesystem.File>().having((filesystem.File f) => f.originalName, 'originalName', name);
    expect(await js.run(r'$filesystem.fileFromPath(testFile)'), file('data.db'));
    expect(await js.run(r'$filesystem.fileFromBytes([1, 2, 3], "test")'), file('test'));
    expect(await js.run(r'$filesystem.fileFromURL(baseURL + "/test")'), file('test'));
    await expectLater(js.run(r'$filesystem.fileFromURL(baseURL + "/error")'), throwsException);
    // (fileFromMultipart: see the upload in events_test.dart, it needs a request)
  });

  test('BindApisErrors', () async {
    final JsApp js = await testJsApp();
    for (final (String source, int status, String message, String data) in <(String, int, String, String)>[
      ("new ApiError()", 0, "", 'null'),
      ("new ApiError(100, 'test', {'test': 1})", 100, "Test.", '{"test":1}'),
      ("new NotFoundError()", 404, "The requested resource wasn't found.", 'null'),
      ("new NotFoundError('test', {'test': 1})", 404, "Test.", '{"test":1}'),
      ("new BadRequestError()", 400, "Something went wrong while processing your request.", 'null'),
      ("new BadRequestError('test', {'test': 1})", 400, "Test.", '{"test":1}'),
      ("new ForbiddenError()", 403, "You are not allowed to perform this request.", 'null'),
      ("new ForbiddenError('test', {'test': 1})", 403, "Test.", '{"test":1}'),
      ("new UnauthorizedError()", 401, "Missing or invalid authentication.", 'null'),
      ("new UnauthorizedError('test', {'test': 1})", 401, "Test.", '{"test":1}'),
      ("new TooManyRequestsError()", 429, "Too Many Requests.", 'null'),
      ("new TooManyRequestsError('test', {'test': 1})", 429, "Test.", '{"test":1}'),
      ("new InternalServerError()", 500, "Something went wrong while processing your request.", 'null'),
      ("new InternalServerError('test', {'test': 1})", 500, "Test.", '{"test":1}'),
    ]) {
      final ApiError e = (await js.run(source))! as ApiError;
      expect(e.status, status, reason: source);
      expect(e.message, message, reason: source);
      expect(deterministicJson(e.rawData), data, reason: source);
    }
  });

  test('BindHTTPSend', () async {
    // start a test server
    final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((HttpRequest req) async {
      if ((req.uri.queryParameters['testError'] ?? '') != '') {
        req.response.statusCode = 400;
        return req.response.close();
      }
      final int timeout = int.parse(req.uri.queryParameters['testTimeout'] ?? '0');
      if (timeout > 0) await Future<void>.delayed(Duration(seconds: timeout));
      final String body = await utf8.decodeStream(req);

      // normalize headers (Go has no Host in them)
      final Map<String, Object?> headers = <String, Object?>{};
      req.headers.forEach((String k, List<String> v) {
        if (k != 'host') headers[k.replaceAll('-', '_')] = v.first;
      });

      // add custom headers and cookies
      req.response.headers
        ..add('X-Custom', 'custom_header')
        ..add('Set-Cookie', 'sessionId=123456');
      // write back the submitted request
      req.response.write(
        deterministicJson(<String, Object?>{'method': req.method, 'headers': headers, 'body': body}),
      );
      return req.response.close();
    });
    final JsApp js = await testJsApp(globals: <String, Object?>{'testURL': 'http://127.0.0.1:${server.port}'});
    await js.run(r'''		function getNestedVal(data, path) {
			let result = data || {};
			let parts  = path.split(".");

			for (const part of parts) {
				if (
					result == null ||
					typeof result !== "object" ||
					typeof result[part] === "undefined"
				) {
					return null;
				}

				result = result[part];
			}

			return result;
		}

		let testTimeout;
		try {
			$http.send({
				url:     testURL + "?testTimeout=3",
				timeout: 1
			})
		} catch (err) {
			testTimeout = err
		}
		if (!testTimeout) {
			throw new Error("Expected timeout error")
		}

		// error response check
		const test0 = $http.send({
			url: testURL + "?testError=1",
		})

		// basic fields check
		const test1 = $http.send({
			method:  "post",
			url:     testURL,
			headers: {"header1": "123", "header2": "456"},
			body:    '789',
		})

		// with custom content-type header
		const test2 = $http.send({
			url: testURL,
			headers: {"content-type": "text/plain"},
		})

		// with FormData
		const formData = new FormData()
		formData.append("title", "123")
		const test3 = $http.send({
			url: testURL,
			body: formData,
			headers: {"content-type": "text/plain"}, // should be ignored
		})

		// raw body response field check
		const test4 = $http.send({
			method: "post",
			url:    testURL,
			body:   'test',
		})

		const scenarios = [
			[test0, {
				"statusCode": "400",
			}],
			[test1, {
				"statusCode":                "200",
				"headers.X-Custom.0":        "custom_header",
				"cookies.sessionId.value":   "123456",
				"json.method":               "POST",
				"json.headers.header1":      "123",
				"json.headers.header2":      "456",
				"json.body":                 "789",
			}],
			[test2, {
				"statusCode":                "200",
				"headers.X-Custom.0":        "custom_header",
				"cookies.sessionId.value":   "123456",
				"json.method":               "GET",
				"json.headers.content_type": "text/plain",
			}],
			[test3, {
				"statusCode":                "200",
				"headers.X-Custom.0":        "custom_header",
				"cookies.sessionId.value":   "123456",
				"json.method":               "GET",
				"json.body": [
					"\r\nContent-Disposition: form-data; name=\"title\"\r\n\r\n123\r\n--",
				],
				"json.headers.content_type": [
					"multipart/form-data; boundary="
				],
			}],
			[test4, {
				"statusCode":              "200",
				"headers.X-Custom.0":      "custom_header",
				"cookies.sessionId.value": "123456",
				// {"body":"test","headers":{"accept_encoding":"gzip","content_length":"4","user_agent":"Go-http-client/1.1"},"method":"POST"}
				"body": [123,34,98,111,100,121,34,58,34,116,101,115,116,34,44,34,104,101,97,100,101,114,115,34,58,123,34,97,99,99,101,112,116,95,101,110,99,111,100,105,110,103,34,58,34,103,122,105,112,34,44,34,99,111,110,116,101,110,116,95,108,101,110,103,116,104,34,58,34,52,34,44,34,117,115,101,114,95,97,103,101,110,116,34,58,34,71,111,45,104,116,116,112,45,99,108,105,101,110,116,47,49,46,49,34,125,44,34,109,101,116,104,111,100,34,58,34,80,79,83,84,34,125],
			}],
		]

		for (let scenario of scenarios) {
			const result = scenario[0];
			const expectations = scenario[1];

			for (let key in expectations) {
				const value = getNestedVal(result, key);
				const expectation = expectations[key]
				if (Array.isArray(expectation)) {
					// check for partial match(es)
					for (let exp of expectation) {
						if (!value.includes(exp)) {
							throw new Error('Expected ' + key + ' to contain ' + exp + ', got: ' + toString(result.body));
						}
					}
				} else {
					// check for direct match
					if (value != expectation) {
						throw new Error('Expected ' + key + ' ' + expectation + ', got: ' + toString(result.body));
					}
				}
			}
		}''');
  });

  test('HooksBinds', () async {
    final JsApp js = await testJsApp(
      globals: <String, Object?>{
        'result': <String, Object?>{'called': 0},
      },
      files: <String, String>{
        'pb_hooks/main.pb.js': r'''		onModelUpdate((e) => {
			result.called++;
			e.next()
		}, "demo1")

		onModelUpdate((e) => {
			throw new Error("example");
		}, "demo1")

		onModelUpdate((e) => {
			result.called++;
			e.next();
		}, "demo2")

		onModelUpdate((e) => {
			result.called++;
			e.next()
		}, "demo2")

		onModelUpdate((e) => {
			// stop propagation
		}, "demo2")

		onModelUpdate((e) => {
			result.called++;
			e.next();
		}, "demo2")

		onBootstrap((e) => {
			e.next()

			// check hooks propagation and tags filtering
			const recordA = $app.findFirstRecordByFilter("demo2", "1=1")
			recordA.set("title", "update")
			$app.save(recordA)
			if (result.called != 2) {
				throw new Error("Expected result.called to be 2, got " + result.called)
			}

			// reset
			result.called = 0;

			// check error handling
			let hasErr = false
			try {
				const recordB = $app.findFirstRecordByFilter("demo1", "1=1")
				recordB.set("text", "update")
				$app.save(recordB)
			} catch (err) {
				hasErr = true
			}
			if (!hasErr) {
				throw new Error("Expected an error to be thrown")
			}
			if (result.called != 1) {
				throw new Error("Expected result.called to be 1, got " + result.called)
			}
		})

		$app.bootstrap();'''.replaceAll(r'$app.bootstrap();', ''),
      },
    );
    await js.app.bootstrap();
    expect(await js.run('result.called'), 1);
  });

  test('HooksExceptionUnwrapping', () async {
    const AppError goErr = AppError('test');
    final JsApp js = await testJsApp(
      globals: <String, Object?>{'goErr': goErr},
      files: <String, String>{'pb_hooks/main.pb.js': r'''		onModelUpdate((e) => {
			throw goErr
		}, "demo1")'''},
    );
    final Record record = js.app.findFirstRecordByFilter('demo1', '1=1')..set('text', 'update');
    await expectLater(js.app.save(record), throwsA(same(goErr)));
  });

  group('RouterBinds', () {
    for (final (String path, int route, int global, int code, List<String> body)
        in <(String, int, int, int, List<String>)>[
          ('/test', 2, 1, 200, <String>[]),
          ('/error', 0, 1, 456, <String>['"message":"Test."']),
        ]) {
      late JsApp js;
      ApiScenario(
        name: 'GET $path',
        method: 'GET',
        url: path,
        testAppFactory: () async {
          js = await testJsApp(
            globals: <String, Object?>{
              'result': <String, Object?>{'routeMiddlewareCalls': 0, 'globalMiddlewareCalls': 0},
            },
            files: <String, String>{'pb_hooks/main.pb.js': r'''		routerAdd("GET", "/test", (e) => {
			result.routeMiddlewareCalls++;
		}, (e) => {
			result.routeMiddlewareCalls++;
			return e.next();
		})

		// Promise is not technically supported as return result
		// but we try to resolve it at least for thrown errors
		routerAdd("GET", "/error", async (e) => {
			throw new ApiError(456, 'test', null)
		})

		routerUse((e) => {
			result.globalMiddlewareCalls++;

			return e.next();
		})'''},
          );
          return js.app;
        },
        disableTestAppCleanup: true,
        expectedStatus: code,
        expectedContent: body,
        afterTestFunc: (TestApp app, _) async {
          expect(await js.run('[result.routeMiddlewareCalls, result.globalMiddlewareCalls]'), <int>[route, global]);
        },
      ).test();
    }
  });
}
