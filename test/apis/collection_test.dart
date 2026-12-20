// Ported from: apis/collection_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'dart:io';

import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('CollectionsList', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'GET',
        url: '/api/collections',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'GET',
        url: '/api/collections',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser',
        method: 'GET',
        url: '/api/collections',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalItems":16', '"items":[{', '"name":"' + collectionNameSuperusers + '"', '"name":"' + collectionNameAuthOrigins + '"', '"name":"' + collectionNameExternalAuths + '"', '"name":"' + collectionNameMFAs + '"', '"name":"' + collectionNameOTPs + '"', '"name":"users"', '"name":"nologin"', '"name":"clients"', '"name":"demo1"', '"name":"demo2"', '"name":"demo3"', '"name":"demo4"', '"name":"demo5"', '"name":"numeric_id_view"', '"name":"view1"', '"name":"view2"', '"type":"auth"', '"type":"base"', '"type":"view"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionsListRequest': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser + paging and sorting',
        method: 'GET',
        url: '/api/collections?page=2&perPage=2&sort=-created',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"page":2', '"perPage":2', '"totalItems":16', '"items":[{', '"name":"' + collectionNameMFAs + '"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionsListRequest': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser + invalid filter',
        method: 'GET',
        url: '/api/collections?filter=invalidfield~\'demo2\'',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser + valid filter',
        method: 'GET',
        url: '/api/collections?filter=name~\'demo\'',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalItems":5', '"items":[{', '"name":"demo1"', '"name":"demo2"', '"name":"demo3"', '"name":"demo4"', '"name":"demo5"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionsListRequest': 1},
      ),
      ApiScenario(
        name: 'OnCollectionsListRequest tx body write check',
        method: 'GET',
        url: '/api/collections',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onCollectionsListRequest().bindFunc((CollectionsListRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnCollectionsListRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('CollectionView', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'GET',
        url: '/api/collections/demo1',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'GET',
        url: '/api/collections/demo1',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser + nonexisting collection identifier',
        method: 'GET',
        url: '/api/collections/missing',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser + using the collection name',
        method: 'GET',
        url: '/api/collections/demo1',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"wsmn24bux7wo113"', '"name":"demo1"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionViewRequest': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser + using the collection id',
        method: 'GET',
        url: '/api/collections/wsmn24bux7wo113',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"wsmn24bux7wo113"', '"name":"demo1"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionViewRequest': 1},
      ),
      ApiScenario(
        name: 'OnCollectionViewRequest tx body write check',
        method: 'GET',
        url: '/api/collections/wsmn24bux7wo113',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onCollectionViewRequest().bindFunc((CollectionRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnCollectionViewRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('CollectionDelete', () {
    void ensureDeletedFiles(TestApp app, String collectionId) {
      final Directory storageDir = Directory(p.join(app.dataDir(), 'storage', collectionId));

      // Go: os.ReadDir ignores the missing dir error
      final List<FileSystemEntity> entries = storageDir.existsSync() ? storageDir.listSync() : <FileSystemEntity>[];
      if (entries.isNotEmpty) {
        fail('Expected empty/deleted dir, found ${entries.length}');
      }
    }

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'DELETE',
        url: '/api/collections/demo1',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'DELETE',
        url: '/api/collections/demo1',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser + nonexisting collection identifier',
        method: 'DELETE',
        url: '/api/collections/missing',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser + using the collection name',
        method: 'DELETE',
        url: '/api/collections/demo5',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        delay: const Duration(milliseconds: 100),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnCollectionDeleteRequest': 1, 'OnCollectionDelete': 1, 'OnCollectionDeleteExecute': 1, 'OnCollectionAfterDeleteSuccess': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				ensureDeletedFiles(app, '9n89pl5vkct6330');
			},
      ),
      ApiScenario(
        name: 'authorized as superuser + using the collection id',
        method: 'DELETE',
        url: '/api/collections/9n89pl5vkct6330',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        delay: const Duration(milliseconds: 100),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnCollectionDeleteRequest': 1, 'OnCollectionDelete': 1, 'OnCollectionDeleteExecute': 1, 'OnCollectionAfterDeleteSuccess': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				ensureDeletedFiles(app, '9n89pl5vkct6330');
			},
      ),
      ApiScenario(
        name: 'authorized as superuser + trying to delete a system collection',
        method: 'DELETE',
        url: '/api/collections/' + collectionNameMFAs,
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionDeleteRequest': 1, 'OnCollectionDelete': 1, 'OnCollectionDeleteExecute': 1, 'OnCollectionAfterDeleteError': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteError': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser + trying to delete a referenced collection',
        method: 'DELETE',
        url: '/api/collections/demo2',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionDeleteRequest': 1, 'OnCollectionDelete': 1, 'OnCollectionDeleteExecute': 1, 'OnCollectionAfterDeleteError': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteError': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser + deleting a view',
        method: 'DELETE',
        url: '/api/collections/view2',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnCollectionDeleteRequest': 1, 'OnCollectionDelete': 1, 'OnCollectionDeleteExecute': 1, 'OnCollectionAfterDeleteSuccess': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1},
      ),
      ApiScenario(
        name: 'OnCollectionDeleteRequest tx body write check',
        method: 'DELETE',
        url: '/api/collections/view2',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onCollectionDeleteRequest().bindFunc((CollectionRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnCollectionDeleteRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('CollectionCreate', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/collections',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'POST',
        url: '/api/collections',
        body: '{"name":"new","type":"base","fields":[{"type":"text","name":"test"}]}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser + empty data',
        method: 'POST',
        url: '/api/collections',
        body: '',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"name":{"code":"validation_required"'],
        notExpectedContent: <String>['"fields":{'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionAfterCreateError': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelAfterCreateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser + invalid data (eg. existing name)',
        method: 'POST',
        url: '/api/collections',
        body: '{"name":"demo1","type":"base","fields":[{"type":"text","name":""}]}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"fields":{', '"name":{"code":"validation_collection_name_exists"', '"name":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionAfterCreateError': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelAfterCreateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser + valid data',
        method: 'POST',
        url: '/api/collections',
        body: '{"name":"new","type":"base","fields":[{"type":"text","id":"12345789","name":"test"}]}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":', '"name":"new"', '"type":"base"', '"system":false', '"fields":[{"autogeneratePattern":"[a-z0-9]{15}","help":"","hidden":false,"id":"text3208210256","max":15,"min":15,"name":"id","pattern":"^[a-z0-9]+\$","presentable":false,"primaryKey":true,"required":true,"system":true,"type":"text"},{"autogeneratePattern":"","help":"","hidden":false,"id":"12345789","max":0,"min":0,"name":"test","pattern":"","presentable":false,"primaryKey":false,"required":false,"system":false,"type":"text"}]'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionCreateExecute': 1, 'OnCollectionAfterCreateSuccess': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'creating auth collection (default settings merge test)',
        method: 'POST',
        url: '/api/collections',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"type":"auth",\n\t\t\t\t"emailChangeToken":{"duration":123},\n\t\t\t\t"fields":[\n\t\t\t\t\t{"type":"text","id":"12345789","name":"test"},\n\t\t\t\t\t{"type":"text","name":"tokenKey","system":true,"required":false,"min":10}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":', '"name":"new"', '"type":"auth"', '"system":false', '"passwordAuth":{"enabled":true,"identityFields":["email"]}', '"authRule":""', '"manageRule":null', '"name":"test"', '"name":"id"', '"name":"tokenKey"', '"name":"password"', '"name":"email"', '"name":"emailVisibility"', '"name":"verified"', '"duration":123', '{"autogeneratePattern":"","help":"","hidden":true,"id":"text2504183744","max":0,"min":10,"name":"tokenKey","pattern":"","presentable":false,"primaryKey":false,"required":true,"system":true,"type":"text"}'],
        notExpectedContent: <String>['"secret":"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionCreateExecute': 1, 'OnCollectionAfterCreateSuccess': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'creating base collection with reserved auth fields',
        method: 'POST',
        url: '/api/collections',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"type":"base",\n\t\t\t\t"fields":[\n\t\t\t\t\t{"type":"text","name":"email"},\n\t\t\t\t\t{"type":"text","name":"username"},\n\t\t\t\t\t{"type":"text","name":"verified"},\n\t\t\t\t\t{"type":"text","name":"emailVisibility"},\n\t\t\t\t\t{"type":"text","name":"lastResetSentAt"},\n\t\t\t\t\t{"type":"text","name":"lastVerificationSentAt"},\n\t\t\t\t\t{"type":"text","name":"tokenKey"},\n\t\t\t\t\t{"type":"text","name":"passwordHash"},\n\t\t\t\t\t{"type":"text","name":"password"},\n\t\t\t\t\t{"type":"text","name":"passwordConfirm"},\n\t\t\t\t\t{"type":"text","name":"oldPassword"}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"name":"new"', '"type":"base"', '"fields":[{'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionCreateExecute': 1, 'OnCollectionAfterCreateSuccess': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'trying to create base collection with reserved system fields',
        method: 'POST',
        url: '/api/collections',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"type":"base",\n\t\t\t\t"fields":[\n\t\t\t\t\t{"type":"text","name":"id"},\n\t\t\t\t\t{"type":"text","name":"expand"},\n\t\t\t\t\t{"type":"text","name":"collectionId"},\n\t\t\t\t\t{"type":"text","name":"collectionName"}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{"fields":{', '"1":{"name":{"code":"validation_not_in_invalid', '"2":{"name":{"code":"validation_not_in_invalid', '"3":{"name":{"code":"validation_not_in_invalid'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionAfterCreateError': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelAfterCreateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'trying to create auth collection with reserved auth fields',
        method: 'POST',
        url: '/api/collections',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"type":"auth",\n\t\t\t\t"fields":[\n\t\t\t\t\t{"type":"text","name":"oldPassword"},\n\t\t\t\t\t{"type":"text","name":"passwordConfirm"}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{"fields":{', '"1":{"name":{"code":"validation_reserved_field_name', '"2":{"name":{"code":"validation_reserved_field_name'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionAfterCreateError': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelAfterCreateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'OnCollectionCreateRequest tx body write check',
        method: 'POST',
        url: '/api/collections',
        body: '{"name":"new","type":"base"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onCollectionCreateRequest().bindFunc((CollectionRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnCollectionCreateRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'trying to create view collection with invalid options',
        method: 'POST',
        url: '/api/collections',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"type":"view",\n\t\t\t\t"fields":[{"type":"text","id":"12345789","name":"ignored!@#\$"}],\n\t\t\t\t"viewQuery":"select \'123\' as abc"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"viewQuery":{"code":"validation_invalid_view_query'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionAfterCreateError': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelAfterCreateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'creating view collection',
        method: 'POST',
        url: '/api/collections',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"type":"view",\n\t\t\t\t"fields":[{"type":"text","id":"12345789","name":"ignored!@#\$"}],\n\t\t\t\t"viewQuery": "select 1 as id from ' + collectionNameSuperusers + ' limit 1"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"name":"new"', '"type":"view"', '"fields":[{"autogeneratePattern":"","help":"","hidden":false,"id":"text3208210256","max":0,"min":0,"name":"id","pattern":"^[a-z0-9]+\$","presentable":false,"primaryKey":true,"required":true,"system":true,"type":"text"}]'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionCreateExecute': 1, 'OnCollectionAfterCreateSuccess': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'creating base collection with invalid indexes',
        method: 'POST',
        url: '/api/collections',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"type":"base",\n\t\t\t\t"fields":[\n\t\t\t\t\t{"type":"text","name":"test"}\n\t\t\t\t],\n\t\t\t\t"indexes": [\n\t\t\t\t\t"create index idx_test1 on new (test)",\n\t\t\t\t\t"create index idx_test2 on new (missing)"\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"indexes":{"1":{"code":"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionCreateExecute': 1, 'OnCollectionAfterCreateError': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'creating base collection with index name from another collection',
        method: 'POST',
        url: '/api/collections',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"type":"base",\n\t\t\t\t"fields":[\n\t\t\t\t\t{"type":"text","name":"test"}\n\t\t\t\t],\n\t\t\t\t"indexes": [\n\t\t\t\t\t"create index exist_test on new (test)"\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final demo1 = app.findCollectionByNameOrId('demo1');

				demo1.addIndex('exist_test', false, 'updated', '');
				await app.save(demo1);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"indexes":{', '"0":{"code":"validation_existing_index_name"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionAfterCreateError': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelAfterCreateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'creating base collection with 2 indexes using the same name',
        method: 'POST',
        url: '/api/collections',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"type":"base",\n\t\t\t\t"indexes": [\n\t\t\t\t\t"create index duplicate_idx on new (created)",\n\t\t\t\t\t"create index duplicate_idx on new (updated)"\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"indexes":{', '"1":{"code":"validation_duplicated_index_name"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionAfterCreateError': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelAfterCreateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'creating base collection with valid indexes (+ random table name)',
        method: 'POST',
        url: '/api/collections',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"type":"base",\n\t\t\t\t"fields":[\n\t\t\t\t\t{"type":"text","name":"test"}\n\t\t\t\t],\n\t\t\t\t"indexes": [\n\t\t\t\t\t"create index idx_test1 on new (test)",\n\t\t\t\t\t"create index idx_test2 on anything (id, test)"\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"name":"new"', '"type":"base"', '"indexes":[', 'idx_test1', 'idx_test2'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionCreateRequest': 1, 'OnCollectionCreate': 1, 'OnCollectionCreateExecute': 1, 'OnCollectionAfterCreateSuccess': 1, 'OnCollectionValidate': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelValidate': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final indexes = app.tableIndexes('new');


				final expected = <String>['idx_test1', 'idx_test2'];
				if (indexes.length != expected.length) {
					fail('Expected ${expected.length} indexes, got ${indexes.length}\n$indexes');
				}
				for (final String name in indexes.keys) {
					if (!expected.contains(name)) {
						fail('Missing index $name');
					}
				}
			},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('CollectionUpdate', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'PATCH',
        url: '/api/collections/demo1',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'PATCH',
        url: '/api/collections/demo1',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser + missing collection',
        method: 'PATCH',
        url: '/api/collections/missing',
        body: '{}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser + empty body',
        method: 'PATCH',
        url: '/api/collections/demo1',
        body: '{}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"wsmn24bux7wo113"', '"name":"demo1"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionUpdateExecute': 1, 'OnCollectionAfterUpdateSuccess': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'OnCollectionUpdateRequest tx body write check',
        method: 'PATCH',
        url: '/api/collections/demo1',
        body: '{}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onCollectionUpdateRequest().bindFunc((CollectionRequestEvent e) async {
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
        expectedEvents: <String, int>{'OnCollectionUpdateRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'authorized as superuser + invalid data (eg. existing name)',
        method: 'PATCH',
        url: '/api/collections/demo1',
        body: '{\n\t\t\t\t"name":"demo2",\n\t\t\t\t"type":"auth"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"name":{"code":"validation_collection_name_exists"', '"type":{"code":"validation_collection_type_change"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionAfterUpdateError': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelAfterUpdateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser + valid data',
        method: 'PATCH',
        url: '/api/collections/demo1',
        body: '{"name":"new"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":', '"name":"new"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionUpdateExecute': 1, 'OnCollectionAfterUpdateSuccess': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {

				if (!app.hasTable('new')) {
					fail('Couldn\'t find record table \'new\'.');
				}
			},
      ),
      ApiScenario(
        name: 'trying to update collection with reserved fields',
        method: 'PATCH',
        url: '/api/collections/demo1',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"fields":[\n\t\t\t\t\t{"type":"text","name":"id","id":"_pbf_text_id_"},\n\t\t\t\t\t{"type":"text","name":"created"},\n\t\t\t\t\t{"type":"text","name":"updated"},\n\t\t\t\t\t{"type":"text","name":"expand"},\n\t\t\t\t\t{"type":"text","name":"collectionId"},\n\t\t\t\t\t{"type":"text","name":"collectionName"}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{"fields":{', '"3":{"name":{"code":"validation_not_in_invalid', '"4":{"name":{"code":"validation_not_in_invalid', '"5":{"name":{"code":"validation_not_in_invalid'],
        notExpectedContent: <String>['"0":', '"1":', '"2":'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionAfterUpdateError': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelAfterUpdateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'trying to update collection with changed/removed system fields',
        method: 'PATCH',
        url: '/api/collections/demo1',
        body: '{\n\t\t\t\t"name":"new",\n\t\t\t\t"fields":[\n\t\t\t\t\t{"type":"text","name":"created"}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{"fields":{', '"code":"validation_system_field_change"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionAfterUpdateError': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelAfterUpdateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'trying to update auth collection with invalid options',
        method: 'PATCH',
        url: '/api/collections/users',
        body: '{\n\t\t\t\t"passwordAuth":{"identityFields": ["missing"]}\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"passwordAuth":{"identityFields":{"code":"validation_missing_field"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionAfterUpdateError': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelAfterUpdateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'add another OAuth2 provider to an auth collection',
        method: 'PATCH',
        url: '/api/collections/users',
        body: '{\n\t\t\t\t"oauth2": {\n\t\t\t\t\t"providers": [\n\t\t\t\t\t\t{"name": "apple", "clientId": "a", "clientSecret": "b"},\n\t\t\t\t\t\t{\n\t\t\t\t\t\t\t"pkce": null,\n\t\t\t\t\t\t\t"name": "google",\n\t\t\t\t\t\t\t"authURL": "",\n\t\t\t\t\t\t\t"displayName": "existing",\n\t\t\t\t\t\t\t"extra": {}\n\t\t\t\t\t\t}\n\t\t\t\t\t]\n\t\t\t\t}\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {

				final users = app.findCollectionByNameOrId('users');


				{
final Object? v = users.oauth2.providers.length;
if (v != 2) {
					fail('Expected 2 OAuth2 providers, got $v');
				}}

				{
final Object? v = users.oauth2.providers[0].name;
if (v != 'gitlab') {
					fail('Expected provider 0 to be ${'gitlab'}, got $v');
				}}

				{
final Object? v = users.oauth2.providers[1].name;
if (v != 'google') {
					fail('Expected provider 1 to be ${'google'}, got $v');
				}}
			},
        expectedStatus: 200,
        expectedContent: <String>['"name":"google"', '"name":"apple"', '"displayName":"existing"', '"clientId":"test"', '"clientId":"a"'],
        notExpectedContent: <String>['"name":"gitlab"', 'clientSecret'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionUpdateExecute': 1, 'OnCollectionAfterUpdateSuccess': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'trying to update view collection with invalid options',
        method: 'PATCH',
        url: '/api/collections/view1',
        body: '{\n\t\t\t\t"fields":[{"type":"text","id":"12345789","name":"ignored!@#\$"}],\n\t\t\t\t"viewQuery":"invalid"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"viewQuery":{"code":"validation_invalid_view_query"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionAfterUpdateError': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelAfterUpdateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'updating view collection',
        method: 'PATCH',
        url: '/api/collections/view2',
        body: '{\n\t\t\t\t"name":"view2_update",\n\t\t\t\t"fields":[{"type":"text","id":"12345789","name":"ignored!@#\$"}],\n\t\t\t\t"viewQuery": "select 2 as id, created, updated, email from ' + collectionNameSuperusers + ' limit 1"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"name":"view2_update"', '"type":"view"', '"fields":[{', '"name":"email"', '"name":"id"', '"name":"created"', '"name":"updated"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionUpdateExecute': 1, 'OnCollectionAfterUpdateSuccess': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'updating base collection with invalid indexes',
        method: 'PATCH',
        url: '/api/collections/demo2',
        body: '{\n\t\t\t\t"indexes": [\n\t\t\t\t\t"create unique idx_test1 on demo1 (text)",\n\t\t\t\t\t"create index idx_test2 on demo2 (id, title)"\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"indexes":{"0":{"code":"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionAfterUpdateError': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelAfterUpdateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'updating base collection with index name from another collection',
        method: 'PATCH',
        url: '/api/collections/demo2',
        body: '{\n\t\t\t\t"indexes": [\n\t\t\t\t\t"create index exist_test on new (test)"\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final demo1 = app.findCollectionByNameOrId('demo1');

				demo1.addIndex('exist_test', false, 'updated', '');
				await app.save(demo1);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"indexes":{', '"0":{"code":"validation_existing_index_name"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionAfterUpdateError': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelAfterUpdateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'updating base collection with 2 indexes using the same name',
        method: 'PATCH',
        url: '/api/collections/demo2',
        body: '{\n\t\t\t\t"indexes": [\n\t\t\t\t\t"create index duplicate_idx on new (created)",\n\t\t\t\t\t"create index duplicate_idx on new (updated)"\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"indexes":{', '"1":{"code":"validation_duplicated_index_name"'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionAfterUpdateError': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelAfterUpdateError': 1, 'OnModelValidate': 1},
      ),
      ApiScenario(
        name: 'updating base collection with valid indexes (+ random table name)',
        method: 'PATCH',
        url: '/api/collections/demo2',
        body: '{\n\t\t\t\t"indexes": [\n\t\t\t\t\t"create unique index idx_test1 on demo2 (title)",\n\t\t\t\t\t"create index idx_test2 on anything (active)"\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"name":"demo2"', '"indexes":[', 'idx_test1', 'idx_test2'],
        expectedEvents: <String, int>{'*': 0, 'OnCollectionUpdateRequest': 1, 'OnCollectionUpdate': 1, 'OnCollectionUpdateExecute': 1, 'OnCollectionAfterUpdateSuccess': 1, 'OnCollectionValidate': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final indexes = app.tableIndexes('demo2');


				final expected = <String>['idx_test1', 'idx_test2'];
				if (indexes.length != expected.length) {
					fail('Expected ${expected.length} indexes, got ${indexes.length}\n$indexes');
				}
				for (final String name in indexes.keys) {
					if (!expected.contains(name)) {
						fail('Missing index $name');
					}
				}
			},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('CollectionScaffolds', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'GET',
        url: '/api/collections/meta/scaffolds',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'GET',
        url: '/api/collections/meta/scaffolds',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser',
        method: 'GET',
        url: '/api/collections/meta/scaffolds',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":""', '"name":""', '"auth":{', '"base":{', '"view":{', '"type":"auth"', '"type":"base"', '"type":"view"', '"fields":[{', '"fields":[{', '"id":"text3208210256"'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('CollectionTruncate', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'DELETE',
        url: '/api/collections/demo5/truncate',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'DELETE',
        url: '/api/collections/demo5/truncate',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser',
        method: 'DELETE',
        url: '/api/collections/demo5/truncate',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteSuccess': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteSuccess': 2},
      ),
      ApiScenario(
        name: 'authorized as superuser but collection with required cascade delete references',
        method: 'DELETE',
        url: '/api/collections/demo3/truncate',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteError': 2, 'OnModelUpdate': 2, 'OnModelUpdateExecute': 2, 'OnModelAfterUpdateError': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteError': 2, 'OnRecordUpdate': 2, 'OnRecordUpdateExecute': 2, 'OnRecordAfterUpdateError': 2},
      ),
      ApiScenario(
        name: 'authorized as superuser trying to truncate view collection',
        method: 'DELETE',
        url: '/api/collections/view2/truncate',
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

  group('CollectionOAuth2Providers', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'GET',
        url: '/api/collections/meta/oauth2-providers',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'GET',
        url: '/api/collections/meta/oauth2-providers',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser',
        method: 'GET',
        url: '/api/collections/meta/oauth2-providers',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['{"name":"oidc3","displayName":"OIDC","logo":"<svg'],
        notExpectedContent: <String>['"order":', '"pkce":', '"scopes":', '"authURL":', '"tokenURL":', '"userInfoURL":'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('CollectionTestView', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/collections/meta/dry-run-view',
        body: '{"query":"select 1 as id"}',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'POST',
        url: '/api/collections/meta/dry-run-view',
        body: '{"query":"select 1 as id"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser',
        method: 'POST',
        url: '/api/collections/meta/dry-run-view',
        body: '{"query":"select 1 as id"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"fields":[{', '"name":"id"', '"type":"text"', '"sample":[{', '"id":"1"'],
      ),
      ApiScenario(
        name: 'empty query',
        method: 'POST',
        url: '/api/collections/meta/dry-run-view',
        body: '{"query":""}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{"query":'],
      ),
      ApiScenario(
        name: 'query length beyond validator limit',
        method: 'POST',
        url: '/api/collections/meta/dry-run-view',
        body: '{"query":"' + ('a' * (5001)) + '"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{"query":'],
      ),
      ApiScenario(
        name: 'query with length equal to the validator limit',
        method: 'POST',
        url: '/api/collections/meta/dry-run-view',
        body: '{"query":"select 1 as id' + (' ' * (4986)) + '"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"fields":[{', '"name":"id"', '"type":"text"', '"sample":[', '"id":"1"'],
      ),
      ApiScenario(
        name: 'missing ids sample',
        method: 'POST',
        url: '/api/collections/meta/dry-run-view',
        body: '{"query":"(select 1 as id union select \'\' as id)"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}', 'Raw error:'],
      ),
      ApiScenario(
        name: 'duplicated ids sample',
        method: 'POST',
        url: '/api/collections/meta/dry-run-view',
        body: '{"query":"(select 1 as id union all select 1 as id)"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}', 'Raw error:'],
      ),
      ApiScenario(
        name: 'write query',
        method: 'POST',
        url: '/api/collections/meta/dry-run-view',
        body: '{"query":"CREATE TABLE t1(x INT)"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}', 'Raw error:'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
