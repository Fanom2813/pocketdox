// Ported from: apis/file_test.go

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/field_file.dart';
import 'package:dox_core/testing.dart' show TestResponse;
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('FileToken', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/files/token',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'regular user',
        method: 'POST',
        url: '/api/files/token',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"token":"'],
        expectedEvents: <String, int>{'*': 0, 'OnFileTokenRequest': 1},
      ),
      ApiScenario(
        name: 'superuser',
        method: 'POST',
        url: '/api/files/token',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"token":"'],
        expectedEvents: <String, int>{'*': 0, 'OnFileTokenRequest': 1},
      ),
      ApiScenario(
        name: 'hook token overwrite',
        method: 'POST',
        url: '/api/files/token',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onFileTokenRequest().bindFunc((FileTokenRequestEvent e) async {
					e.token = 'test';
					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>['"token":"test"'],
        expectedEvents: <String, int>{'*': 0, 'OnFileTokenRequest': 1},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('FileDownload', () {
    // Go resolves the data dir relative to the test file; `dart test` runs from the package root.
    const String dataDirRelPath = 'test/data/';

    final Uint8List testFile = File(p.join(dataDirRelPath, 'storage/_pb_users_auth_/oap640cot4yru2s/test_kfd2wYLxkz.txt')).readAsBytesSync();
    final Uint8List testImg = File(p.join(dataDirRelPath, 'storage/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png')).readAsBytesSync();
    final Uint8List testThumbCropCenter = File(p.join(dataDirRelPath, 'storage/_pb_users_auth_/4q1xlclmfloku33/thumbs_300_1SEi6Q6U72.png/70x50_300_1SEi6Q6U72.png')).readAsBytesSync();
    final Uint8List testThumbCropTop = File(p.join(dataDirRelPath, 'storage/_pb_users_auth_/4q1xlclmfloku33/thumbs_300_1SEi6Q6U72.png/70x50t_300_1SEi6Q6U72.png')).readAsBytesSync();
    final Uint8List testThumbCropBottom = File(p.join(dataDirRelPath, 'storage/_pb_users_auth_/4q1xlclmfloku33/thumbs_300_1SEi6Q6U72.png/70x50b_300_1SEi6Q6U72.png')).readAsBytesSync();
    final Uint8List testThumbFit = File(p.join(dataDirRelPath, 'storage/_pb_users_auth_/4q1xlclmfloku33/thumbs_300_1SEi6Q6U72.png/70x50f_300_1SEi6Q6U72.png')).readAsBytesSync();
    final Uint8List testThumbZeroWidth = File(p.join(dataDirRelPath, 'storage/_pb_users_auth_/4q1xlclmfloku33/thumbs_300_1SEi6Q6U72.png/0x50_300_1SEi6Q6U72.png')).readAsBytesSync();
    final Uint8List testThumbZeroHeight = File(p.join(dataDirRelPath, 'storage/_pb_users_auth_/4q1xlclmfloku33/thumbs_300_1SEi6Q6U72.png/70x0_300_1SEi6Q6U72.png')).readAsBytesSync();
    String string(Uint8List b) => utf8.decode(b, allowMalformed: true);

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'missing collection',
        method: 'GET',
        url: '/api/files/missing/4q1xlclmfloku33/300_1SEi6Q6U72.png',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'missing record',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/missing/300_1SEi6Q6U72.png',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'missing file',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/missing.png',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'existing image',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png',
        expectedStatus: 200,
        expectedContent: <String>[string(testImg)],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'existing image - missing thumb (should fallback to the original)',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png?thumb=999x999',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onFileDownloadRequest().bindFunc((FileDownloadRequestEvent e) async {
					if (e.thumbError == null) {
						fail('Expected thumb error, got nil');
					}
					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>[string(testImg)],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'existing image - existing thumb (crop center)',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png?thumb=70x50',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onFileDownloadRequest().bindFunc((FileDownloadRequestEvent e) async {
					if (e.thumbError != null) {
						fail('Expected no thumb error, got ${e.thumbError}');
					}
					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>[string(testThumbCropCenter)],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'existing image - existing thumb (crop top)',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png?thumb=70x50t',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onFileDownloadRequest().bindFunc((FileDownloadRequestEvent e) async {
					if (e.thumbError != null) {
						fail('Expected no thumb error, got ${e.thumbError}');
					}
					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>[string(testThumbCropTop)],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'existing image - existing thumb (crop bottom)',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png?thumb=70x50b',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onFileDownloadRequest().bindFunc((FileDownloadRequestEvent e) async {
					if (e.thumbError != null) {
						fail('Expected no thumb error, got ${e.thumbError}');
					}
					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>[string(testThumbCropBottom)],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'existing image - existing thumb (fit)',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png?thumb=70x50f',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onFileDownloadRequest().bindFunc((FileDownloadRequestEvent e) async {
					if (e.thumbError != null) {
						fail('Expected no thumb error, got ${e.thumbError}');
					}
					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>[string(testThumbFit)],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'existing image - existing thumb (zero width)',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png?thumb=0x50',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onFileDownloadRequest().bindFunc((FileDownloadRequestEvent e) async {
					if (e.thumbError != null) {
						fail('Expected no thumb error, got ${e.thumbError}');
					}
					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>[string(testThumbZeroWidth)],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'existing image - existing thumb (zero height)',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png?thumb=70x0',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onFileDownloadRequest().bindFunc((FileDownloadRequestEvent e) async {
					if (e.thumbError != null) {
						fail('Expected no thumb error, got ${e.thumbError}');
					}
					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>[string(testThumbZeroHeight)],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'existing non image file - thumb parameter should be ignored',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/oap640cot4yru2s/test_kfd2wYLxkz.txt?thumb=100x100',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onFileDownloadRequest().bindFunc((FileDownloadRequestEvent e) async {
					if (e.thumbError == null) {
						fail('Expected thumb error, got nil');
					}
					return e.next();
				});
			},
        expectedStatus: 200,
        expectedContent: <String>[string(testFile)],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'protected file - superuser with expired file token',
        method: 'GET',
        url: '/api/files/demo1/al1h9ijdeojtsjy/300_Jsjq7RdBgA.png?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MTY0MDk5MTY2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.nqqtqpPhxU0045F4XP_ruAkzAidYBc5oPy9ErN3XBq0',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'protected file - superuser with valid file token',
        method: 'GET',
        url: '/api/files/demo1/al1h9ijdeojtsjy/300_Jsjq7RdBgA.png?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.Lupz541xRvrktwkrl55p5pPCF77T69ZRsohsIcb2dxc',
        expectedStatus: 200,
        expectedContent: <String>['PNG'],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'protected file - superuser with non-whitelisted IP',
        method: 'GET',
        url: '/api/files/demo1/al1h9ijdeojtsjy/300_Jsjq7RdBgA.png?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.Lupz541xRvrktwkrl55p5pPCF77T69ZRsohsIcb2dxc',
        headers: <String, String>{'x-test-ip': '127.0.0.1'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().trustedProxy = TrustedProxyConfig()..headers = <String>['x-test-ip'];

				app.settings().superuserIPs = <String>['0.0.0.0'];

				await app.save(app.settings());

			},
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'protected file - superuser with whitelisted IP',
        method: 'GET',
        url: '/api/files/demo1/al1h9ijdeojtsjy/300_Jsjq7RdBgA.png?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.Lupz541xRvrktwkrl55p5pPCF77T69ZRsohsIcb2dxc',
        headers: <String, String>{'x-test-ip': '127.0.0.1'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().trustedProxy = TrustedProxyConfig()..headers = <String>['x-test-ip'];

				app.settings().superuserIPs = <String>['127.0.0.1'];

				await app.save(app.settings());
			},
        expectedStatus: 200,
        expectedContent: <String>['PNG'],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'protected file - guest without view access',
        method: 'GET',
        url: '/api/files/demo1/al1h9ijdeojtsjy/300_Jsjq7RdBgA.png',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'protected file - guest with view access',
        method: 'GET',
        url: '/api/files/demo1/al1h9ijdeojtsjy/300_Jsjq7RdBgA.png',
        beforeTestFunc: (TestApp app, ServeEvent e) async {

				final c = app.findCachedCollectionByNameOrId('demo1');

				c.viewRule = ('');
				await app.unsafeWithoutHooks().save(c);
			},
        expectedStatus: 200,
        expectedContent: <String>['PNG'],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'protected file - auth record without view access',
        method: 'GET',
        url: '/api/files/demo1/al1h9ijdeojtsjy/300_Jsjq7RdBgA.png?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8ifQ.nSTLuCPcGpWn2K2l-BFkC3Vlzc-ZTDPByYq8dN1oPSo',
        beforeTestFunc: (TestApp app, ServeEvent e) async {

				final c = app.findCachedCollectionByNameOrId('demo1');

				c.viewRule = ('@request.auth.verified = true');
				await app.unsafeWithoutHooks().save(c);
			},
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'protected file - auth record with view access',
        method: 'GET',
        url: '/api/files/demo1/al1h9ijdeojtsjy/300_Jsjq7RdBgA.png?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8ifQ.nSTLuCPcGpWn2K2l-BFkC3Vlzc-ZTDPByYq8dN1oPSo',
        beforeTestFunc: (TestApp app, ServeEvent e) async {

				final c = app.findCachedCollectionByNameOrId('demo1');

				c.viewRule = ('@request.auth.verified = false');
				await app.unsafeWithoutHooks().save(c);
			},
        expectedStatus: 200,
        expectedContent: <String>['PNG'],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'protected file in view (view\'s View API rule failure)',
        method: 'GET',
        url: '/api/files/view1/al1h9ijdeojtsjy/300_Jsjq7RdBgA.png?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8ifQ.nSTLuCPcGpWn2K2l-BFkC3Vlzc-ZTDPByYq8dN1oPSo',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'protected file in view (view\'s View API rule success)',
        method: 'GET',
        url: '/api/files/view1/84nmscqy84lsi1t/test_d61b33QdDU.txt?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8ifQ.nSTLuCPcGpWn2K2l-BFkC3Vlzc-ZTDPByYq8dN1oPSo',
        expectedStatus: 200,
        expectedContent: <String>['test'],
        expectedEvents: <String, int>{'*': 0, 'OnFileDownloadRequest': 1},
      ),
      ApiScenario(
        name: 'RateLimit rule - users:file',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:file'), RateLimitRule(maxRequests: 0, label: 'users:file')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:file',
        method: 'GET',
        url: '/api/files/_pb_users_auth_/4q1xlclmfloku33/300_1SEi6Q6U72.png',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:file')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      // clone for the HEAD test (the same as the original scenario but without body)
      final ApiScenario head = s.clone()
        ..method = 'HEAD'
        ..name = '(HEAD) ${s.name}'
        ..expectedContent = <String>[];
      head.test();

      // regular request test
      s.test();
    }
  });

  group('ConcurrentThumbsGeneration', () {
    ApiScenario(
      name: 'concurrent thumbs generation',
      // Go builds the router itself and calls mux.ServeHTTP from 4 goroutines; here the 4 requests
      // are sent at once through ApiScenario.sequenceFunc (PocketDox-only hook of the test harness).
      sequenceFunc: (TestApp app, Future<TestResponse> Function(String, String, {Object? body, Map<String, String> headers}) send) async {
        final filesystem.System fsys = app.newFilesystem();
        try {
          // create a dummy file field collection
          final Collection demo1 = app.findCollectionByNameOrId('demo1');
          final FileField fileField = demo1.fields.getByName('file_one') as FileField;
          fileField.protected = false;
          fileField.maxSelect = 1;
          fileField.maxSize = 999999;
          // new thumbs
          fileField.thumbs = <String>['111x111', '111x222', '111x333'];
          demo1.fields.add(fileField);
          await app.save(demo1);

          const String fileKey = 'wsmn24bux7wo113/al1h9ijdeojtsjy/300_Jsjq7RdBgA.png';

          final List<String> urls = <String>[
            '/api/files/$fileKey?thumb=111x111',
            '/api/files/$fileKey?thumb=111x111', // should still result in single thumb
            '/api/files/$fileKey?thumb=111x222',
            '/api/files/$fileKey?thumb=111x333',
          ];

          await Future.wait(<Future<TestResponse>>[for (final String url in urls) send('GET', url)]);

          // ensure that all new requested thumbs were created
          final String base = p.basename(fileKey);
          final List<String> thumbKeys = <String>[
            'wsmn24bux7wo113/al1h9ijdeojtsjy/thumbs_300_Jsjq7RdBgA.png/111x111_$base',
            'wsmn24bux7wo113/al1h9ijdeojtsjy/thumbs_300_Jsjq7RdBgA.png/111x222_$base',
            'wsmn24bux7wo113/al1h9ijdeojtsjy/thumbs_300_Jsjq7RdBgA.png/111x333_$base',
          ];
          for (final String k in thumbKeys) {
            if (!await fsys.exists(k)) {
              fail('Missing thumb $k');
            }
          }
        } finally {
          await fsys.close();
        }
      },
    ).test();
  });
}

