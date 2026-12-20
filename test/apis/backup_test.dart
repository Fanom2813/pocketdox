// Ported from: apis/backup_test.go
import 'dart:convert';
import 'dart:typed_data';
import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/core/backup.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/tools/filesystem/blob/bucket.dart' show ListObject;
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/request.dart';
import '../support/test_app.dart';


Future<void> createTestBackups(App app) async {
  await app.createBackup('test1.zip');
  await app.createBackup('test2.zip');
  await app.createBackup('test3.zip');
  await app.createBackup('@test4.zip');
}

Future<List<ListObject>> getBackupFiles(App app) async {
  final filesystem.System fsys = app.newBackupsFilesystem();
  try {
    return await fsys.list('');
  } finally {
    await fsys.close();
  }
}

Future<void> ensureNoBackups(TestApp app) async {
  final List<ListObject> files = await getBackupFiles(app);

  final int total = files.length;
  if (total != 0) {
    fail('Expected 0 backup files, got $total');
  }
}

void main() {
  group('BackupsList', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'GET',
        url: '/api/backups',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'GET',
        url: '/api/backups',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (empty list)',
        method: 'GET',
        url: '/api/backups',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['[]'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser',
        method: 'GET',
        url: '/api/backups',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 200,
        expectedContent: <String>['"test1.zip"', '"test2.zip"', '"test3.zip"'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('BackupsCreate', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/backups',
        afterTestFunc: (TestApp app, TestResponse res) async {
				await ensureNoBackups(app);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'POST',
        url: '/api/backups',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await ensureNoBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (pending backup)',
        method: 'POST',
        url: '/api/backups',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.sharedStore().setRaw(storeKeyActiveBackup, '');
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await ensureNoBackups(app);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (autogenerated name)',
        method: 'POST',
        url: '/api/backups',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<ListObject> files = await getBackupFiles(app);


				{
final Object total = files.length;
if (total != 1) {
					fail('Expected 1 backup file, got $total');
				}}

				final String expected = 'pb_backup_';
				if (!files[0].key.startsWith(expected)) {
					fail('Expected backup file with prefix $expected, got ${files[0].key}');
				}
			},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnBackupCreate': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser (invalid name)',
        method: 'POST',
        url: '/api/backups',
        body: '{"name":"!test.zip"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await ensureNoBackups(app);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"name":{"code":"validation_match_invalid"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (valid name)',
        method: 'POST',
        url: '/api/backups',
        body: '{"name":"test.zip"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<ListObject> files = await getBackupFiles(app);


				{
final Object total = files.length;
if (total != 1) {
					fail('Expected 1 backup file, got $total');
				}}

				final String expected = 'test.zip';
				if (files[0].key != expected) {
					fail('Expected backup file $expected, got ${files[0].key}');
				}
			},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnBackupCreate': 1},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('BackupUpload', () {
    // create dummy form data bodies
    final List<(Uint8List, MultipartWriter)> bodies = <(Uint8List, MultipartWriter)>[
      for (int i = 0; i < 10; i++) mockZipUpload(),
    ];

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/backups/upload',
        body: bodies[0].$1,
        headers: <String, String>{'Content-Type': bodies[0].$2.formDataContentType()},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await ensureNoBackups(app);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'POST',
        url: '/api/backups/upload',
        body: bodies[1].$1,
        headers: <String, String>{'Content-Type': bodies[1].$2.formDataContentType(), 'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await ensureNoBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (missing file)',
        method: 'POST',
        url: '/api/backups/upload',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await ensureNoBackups(app);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (existing backup name)',
        method: 'POST',
        url: '/api/backups/upload',
        body: bodies[3].$1,
        headers: <String, String>{'Content-Type': bodies[3].$2.formDataContentType(), 'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final filesystem.System fsys = app.newBackupsFilesystem();

				try {
					await fsys.upload(Uint8List.fromList(utf8.encode('123')), 'test');
				} finally {
					await fsys.close();
				}
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<ListObject> files = await getBackupFiles(app);
				{
final Object total = files.length;
if (total != 1) {
					fail('Expected 1 backup file, got $total');
				}}
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{"file":{'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (valid file)',
        method: 'POST',
        url: '/api/backups/upload',
        body: bodies[4].$1,
        headers: <String, String>{'Content-Type': bodies[4].$2.formDataContentType(), 'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<ListObject> files = await getBackupFiles(app);
				{
final Object total = files.length;
if (total != 1) {
					fail('Expected 1 backup file, got $total');
				}}
			},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'ensure that the default body limit is skipped',
        method: 'POST',
        url: '/api/backups/upload',
        body: Uint8List(defaultMaxBodySize+100),
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{'],
        notExpectedContent: <String>['entity too large'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('BackupsDownload', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'GET',
        url: '/api/backups/test1.zip',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with record auth header',
        method: 'GET',
        url: '/api/backups/test1.zip',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with superuser auth header',
        method: 'GET',
        url: '/api/backups/test1.zip',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with empty or invalid token',
        method: 'GET',
        url: '/api/backups/test1.zip?token=',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with valid record auth token',
        method: 'GET',
        url: '/api/backups/test1.zip?token=eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with valid record file token',
        method: 'GET',
        url: '/api/backups/test1.zip?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJfcGJfdXNlcnNfYXV0aF8ifQ.nSTLuCPcGpWn2K2l-BFkC3Vlzc-ZTDPByYq8dN1oPSo',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with valid superuser auth token',
        method: 'GET',
        url: '/api/backups/test1.zip?token=eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with expired superuser file token',
        method: 'GET',
        url: '/api/backups/test1.zip?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MTY0MDk5MTY2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.nqqtqpPhxU0045F4XP_ruAkzAidYBc5oPy9ErN3XBq0',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with valid superuser file token but missing backup name',
        method: 'GET',
        url: '/api/backups/missing?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.Lupz541xRvrktwkrl55p5pPCF77T69ZRsohsIcb2dxc',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with valid superuser file token',
        method: 'GET',
        url: '/api/backups/test1.zip?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.Lupz541xRvrktwkrl55p5pPCF77T69ZRsohsIcb2dxc',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 200,
        expectedContent: <String>['storage/', 'data.db', 'auxiliary.db'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with valid superuser file token and backup name with escaped char',
        method: 'GET',
        url: '/api/backups/%40test4.zip?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.Lupz541xRvrktwkrl55p5pPCF77T69ZRsohsIcb2dxc',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 200,
        expectedContent: <String>['storage/', 'data.db', 'auxiliary.db'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with valid superuser file token AND whitelisted IP',
        method: 'GET',
        url: '/api/backups/test1.zip?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.Lupz541xRvrktwkrl55p5pPCF77T69ZRsohsIcb2dxc',
        headers: <String, String>{'x-test-ip': '127.0.0.1'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);

				app.settings().trustedProxy = TrustedProxyConfig()..headers = <String>['x-test-ip'];

				app.settings().superuserIPs = <String>['127.0.0.1'];

				await app.save(app.settings());
			},
        expectedStatus: 200,
        expectedContent: <String>['storage/', 'data.db', 'auxiliary.db'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with valid superuser file token BUT non-whitelisted IP',
        method: 'GET',
        url: '/api/backups/test1.zip?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.Lupz541xRvrktwkrl55p5pPCF77T69ZRsohsIcb2dxc',
        headers: <String, String>{'x-test-ip': '127.0.0.1'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);

				app.settings().trustedProxy = TrustedProxyConfig()..headers = <String>['x-test-ip'];

				app.settings().superuserIPs = <String>['0.0.0.0'];

				await app.save(app.settings());
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('BackupsDelete', () {
    Future<void> noTestBackupFilesChanges(TestApp app) async {
        final List<ListObject> files = await getBackupFiles(app);
    
    
        final int expected = 4;
        {
final Object total = files.length;
if (total != expected) {
          fail('Expected $expected backup(s), got $total');
        }}
      }

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'DELETE',
        url: '/api/backups/test1.zip',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await noTestBackupFilesChanges(app);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'DELETE',
        url: '/api/backups/test1.zip',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await noTestBackupFilesChanges(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (missing file)',
        method: 'DELETE',
        url: '/api/backups/missing.zip',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await noTestBackupFilesChanges(app);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (existing file with matching active backup)',
        method: 'DELETE',
        url: '/api/backups/test1.zip',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);


				app.sharedStore().setRaw(storeKeyActiveBackup, 'test1.zip');
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await noTestBackupFilesChanges(app);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (existing file and no matching active backup)',
        method: 'DELETE',
        url: '/api/backups/test1.zip',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);


				app.sharedStore().setRaw(storeKeyActiveBackup, 'new.zip');
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<ListObject> files = await getBackupFiles(app);


				{
final Object total = files.length;
if (total != 3) {
					fail('Expected 3 backup files, got $total');
				}}

				final String deletedFile = 'test1.zip';

				for (final ListObject f in files) {
					if (f.key == deletedFile) {
						fail('Expected backup $deletedFile to be deleted');
					}
				}
			},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (backup with escaped character)',
        method: 'DELETE',
        url: '/api/backups/%40test4.zip',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<ListObject> files = await getBackupFiles(app);


				{
final Object total = files.length;
if (total != 3) {
					fail('Expected 3 backup files, got $total');
				}}

				final String deletedFile = '@test4.zip';

				for (final ListObject f in files) {
					if (f.key == deletedFile) {
						fail('Expected backup $deletedFile to be deleted');
					}
				}
			},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('BackupsRestore', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/backups/test1.zip/restore',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'POST',
        url: '/api/backups/test1.zip/restore',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (missing file)',
        method: 'POST',
        url: '/api/backups/missing.zip/restore',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (active backup process)',
        method: 'POST',
        url: '/api/backups/test1.zip/restore',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await createTestBackups(app);

				app.sharedStore().setRaw(storeKeyActiveBackup, '');
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
