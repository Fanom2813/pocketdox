// Ported from: apis/collection_import_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/tools/dbx/executor.dart';
import 'package:pocketdox/src/tools/errors.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('CollectionsImport', () {
    final int totalCollections = 16;

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'PUT',
        url: '/api/collections/import',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'PUT',
        url: '/api/collections/import',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser + empty collections',
        method: 'PUT',
        url: '/api/collections/import',
        body: '{"collections":[]}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"collections":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<Collection> collections = <Collection>[for (final DbRow row in app.collectionQuery().all()) Collection.fromRow(row)];
				final int expected = totalCollections;
				if (collections.length != expected) {
					fail('Expected $expected collections, got ${collections.length}');
				}
			},
      ),
      ApiScenario(
        name: 'authorized as superuser + collections validator failure',
        method: 'PUT',
        url: '/api/collections/import',
        body: '{\n\t\t\t\t"collections":[\n\t\t\t\t\t{"name": "import1"},\n\t\t\t\t\t{\n\t\t\t\t\t\t"name": "import2",\n\t\t\t\t\t\t"fields": [\n\t\t\t\t\t\t\t{\n\t\t\t\t\t\t\t  "id": "koih1lqx",\n\t\t\t\t\t\t\t  "name": "expand",\n\t\t\t\t\t\t\t  "type": "text"\n\t\t\t\t\t\t\t}\n\t\t\t\t\t\t]\n\t\t\t\t\t}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"collections":{"code":"validation_collections_import_failure"', 'import2', 'fields'],
        notExpectedContent: <String>['Raw error:'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionsImportRequest': 1, 'OnCollectionCreate': 2, 'OnCollectionCreateExecute': 2, 'OnCollectionAfterCreateError': 2, 'OnModelCreate': 2, 'OnModelCreateExecute': 2, 'OnModelAfterCreateError': 2},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<Collection> collections = <Collection>[for (final DbRow row in app.collectionQuery().all()) Collection.fromRow(row)];
				final int expected = totalCollections;
				if (collections.length != expected) {
					fail('Expected $expected collections, got ${collections.length}');
				}
			},
      ),
      ApiScenario(
        name: 'authorized as superuser + non-validator failure',
        method: 'PUT',
        url: '/api/collections/import',
        body: '{\n\t\t\t\t"collections":[\n\t\t\t\t\t{\n\t\t\t\t\t\t"name": "import1",\n\t\t\t\t\t\t"fields": [\n\t\t\t\t\t\t\t{\n\t\t\t\t\t\t\t  "id": "koih1lqx",\n\t\t\t\t\t\t\t  "name": "test",\n\t\t\t\t\t\t\t  "type": "text"\n\t\t\t\t\t\t\t}\n\t\t\t\t\t\t]\n\t\t\t\t\t},\n\t\t\t\t\t{\n\t\t\t\t\t\t"name": "import2",\n\t\t\t\t\t\t"fields": [\n\t\t\t\t\t\t\t{\n\t\t\t\t\t\t\t  "id": "koih1lqx",\n\t\t\t\t\t\t\t  "name": "test",\n\t\t\t\t\t\t\t  "type": "text"\n\t\t\t\t\t\t\t}\n\t\t\t\t\t\t],\n\t\t\t\t\t\t"indexes": [\n\t\t\t\t\t\t\t"create index idx_test on import2 (test)"\n\t\t\t\t\t\t]\n\t\t\t\t\t}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"collections":{"code":"validation_collections_import_failure"', 'Raw error:', 'custom_error'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionsImportRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionAfterCreateError': 1, 'OnModelCreate': 1, 'OnModelAfterCreateError': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onCollectionCreate().bindFunc((CollectionEvent e) async {
					throw const MessageException('custom_error');
				});
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<Collection> collections = <Collection>[for (final DbRow row in app.collectionQuery().all()) Collection.fromRow(row)];
				final int expected = totalCollections;
				if (collections.length != expected) {
					fail('Expected $expected collections, got ${collections.length}');
				}
			},
      ),
      ApiScenario(
        name: 'authorized as superuser + successful collections create',
        method: 'PUT',
        url: '/api/collections/import',
        body: '{\n\t\t\t\t"collections":[\n\t\t\t\t\t{\n\t\t\t\t\t\t"name": "import1",\n\t\t\t\t\t\t"fields": [\n\t\t\t\t\t\t\t{\n\t\t\t\t\t\t\t  "id": "koih1lqx",\n\t\t\t\t\t\t\t  "name": "test",\n\t\t\t\t\t\t\t  "type": "text"\n\t\t\t\t\t\t\t}\n\t\t\t\t\t\t]\n\t\t\t\t\t},\n\t\t\t\t\t{\n\t\t\t\t\t\t"name": "import2",\n\t\t\t\t\t\t"fields": [\n\t\t\t\t\t\t\t{\n\t\t\t\t\t\t\t  "id": "koih1lqx",\n\t\t\t\t\t\t\t  "name": "test",\n\t\t\t\t\t\t\t  "type": "text"\n\t\t\t\t\t\t\t}\n\t\t\t\t\t\t],\n\t\t\t\t\t\t"indexes": [\n\t\t\t\t\t\t\t"create index idx_test on import2 (test)"\n\t\t\t\t\t\t]\n\t\t\t\t\t},\n\t\t\t\t\t{\n\t\t\t\t\t\t"name": "auth_without_fields",\n\t\t\t\t\t\t"type": "auth"\n\t\t\t\t\t}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnCollectionsImportRequest': 1, 'OnCollectionCreate': 3, 'OnCollectionCreateExecute': 3, 'OnCollectionAfterCreateSuccess': 3, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<Collection> collections = <Collection>[for (final DbRow row in app.collectionQuery().all()) Collection.fromRow(row)];

				final int expected = totalCollections + 3;
				if (collections.length != expected) {
					fail('Expected $expected collections, got ${collections.length}');
				}

				Object? err;
				Map<String, String> indexes = <String, String>{};
				try {
					indexes = app.tableIndexes('import2');
				} on Object catch (e) {
					err = e;
				}
				if (err != null || indexes['idx_test'] == '') {
					fail('Missing index idx_test ($err)');
				}
			},
      ),
      ApiScenario(
        name: 'authorized as superuser + create/update/delete',
        method: 'PUT',
        url: '/api/collections/import',
        body: '{\n\t\t\t\t"deleteMissing": true,\n\t\t\t\t"collections":[\n\t\t\t\t\t{"name": "test123"},\n\t\t\t\t\t{\n\t\t\t\t\t\t"id":"wsmn24bux7wo113",\n\t\t\t\t\t\t"name":"demo1",\n\t\t\t\t\t\t"fields":[\n\t\t\t\t\t\t\t{\n\t\t\t\t\t\t\t\t"id":"_2hlxbmp",\n\t\t\t\t\t\t\t\t"name":"title",\n\t\t\t\t\t\t\t\t"type":"text",\n\t\t\t\t\t\t\t\t"required":true\n\t\t\t\t\t\t\t}\n\t\t\t\t\t\t],\n\t\t\t\t\t\t"indexes": []\n\t\t\t\t\t}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnCollectionsImportRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnCollectionCreate': 1, 'OnCollectionCreateExecute': 1, 'OnCollectionAfterCreateSuccess': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnCollectionUpdate': 1, 'OnCollectionUpdateExecute': 1, 'OnCollectionAfterUpdateSuccess': 1, 'OnModelDelete': 14, 'OnModelAfterDeleteSuccess': 14, 'OnModelDeleteExecute': 14, 'OnCollectionDelete': 9, 'OnCollectionDeleteExecute': 9, 'OnCollectionAfterDeleteSuccess': 9, 'OnRecordAfterDeleteSuccess': 5, 'OnRecordDelete': 5, 'OnRecordDeleteExecute': 5},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<Collection> collections = <Collection>[for (final DbRow row in app.collectionQuery().all()) Collection.fromRow(row)];

				int systemCollections = 0;
				for (final Collection c in collections) {
					if (c.system) {
						systemCollections++;
					}
				}

				final int expected = systemCollections + 2;
				if (collections.length != expected) {
					fail('Expected $expected collections, got ${collections.length}');
				}
			},
      ),
      ApiScenario(
        name: 'OnCollectionsImportRequest tx body write check',
        method: 'PUT',
        url: '/api/collections/import',
        body: '{\n\t\t\t\t"deleteMissing": true,\n\t\t\t\t"collections":[\n\t\t\t\t\t{"name": "test123"},\n\t\t\t\t\t{\n\t\t\t\t\t\t"id":"wsmn24bux7wo113",\n\t\t\t\t\t\t"name":"demo1",\n\t\t\t\t\t\t"fields":[\n\t\t\t\t\t\t\t{\n\t\t\t\t\t\t\t\t"id":"_2hlxbmp",\n\t\t\t\t\t\t\t\t"name":"title",\n\t\t\t\t\t\t\t\t"type":"text",\n\t\t\t\t\t\t\t\t"required":true\n\t\t\t\t\t\t\t}\n\t\t\t\t\t\t],\n\t\t\t\t\t\t"indexes": []\n\t\t\t\t\t}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onCollectionsImportRequest().bindFunc((CollectionsImportRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnCollectionsImportRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
